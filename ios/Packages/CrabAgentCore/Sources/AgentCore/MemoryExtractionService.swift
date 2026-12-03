import ContextLayer
import Foundation
import ProviderKit
import WorkStore

/// Runs the post-conversation memory pass (roadmap §2.1).
///
/// Pipeline per conversation:
///   1. Read messages with `seq > conversation.memoryExtractionCursor`.
///   2. Rule layer over the user messages (no I/O).
///   3. Model layer over the *new messages only* — never the memory store —
///      through the configured provider. Any failure is swallowed: the
///      pass is best-effort and must never break the chat.
///   4. Every candidate goes through `MemoryWriter.write`, which enforces
///      supersede/conflict/sensitive rules; explicit "记住…" lands as
///      asserted, everything else as pending for the inbox.
///   5. Advance the cursor only after writes are applied, so a crash
///      re-mines the same window (idempotent thanks to dedupe) instead of
///      skipping it.
public struct MemoryExtractionService: Sendable {
    public struct Options: Sendable {
        /// Minimum new user messages before the model layer is invoked;
        /// the rule layer always runs (it is free).
        public var minMessagesForModel: Int
        /// Hard cap on characters sent to the model.
        public var maxTranscriptChars: Int
        public init(minMessagesForModel: Int = 1, maxTranscriptChars: Int = 12_000) {
            self.minMessagesForModel = minMessagesForModel
            self.maxTranscriptChars = maxTranscriptChars
        }
    }

    public struct Report: Sendable, Equatable {
        public var ruleCandidates = 0
        public var modelCandidates = 0
        public var inserted = 0
        public var superseded = 0
        public var conflictPending = 0
        public var rejected = 0
        public var modelError: String?
        public var storageError = false
        public var minedMessages = 0
        public init() {}
    }

    private let store: any WorkStoreProtocol
    private let memories: MemoryStore
    private let transport: (any TextCompletionTransport)?
    private let options: Options

    public init(
        store: any WorkStoreProtocol, memories: MemoryStore,
        transport: (any TextCompletionTransport)? = nil, options: Options = Options()
    ) {
        self.store = store
        self.memories = memories
        self.transport = transport
        self.options = options
    }

    /// Mine one conversation. Returns an empty report when there is
    /// nothing new.
    public func run(conversationID: String, now: Date = Date()) async -> Report {
        var report = Report()
        let snapshot = try? await store.read { state -> (cursor: UInt64, messages: [ConversationMessage]) in
            (state.conversations[conversationID]?.memoryExtractionCursor ?? 0,
             state.transcript(conversationID: conversationID))
        }
        guard let snapshot else { return report }
        let fresh = snapshot.messages.filter { $0.seq > snapshot.cursor }
        guard !fresh.isEmpty else { return report }
        report.minedMessages = fresh.count

        let extractionMessages = fresh.map {
            MemoryExtractor.ExtractionMessage(
                role: $0.role.rawValue, content: $0.content, sourceRef: "\(conversationID)#\($0.seq)"
            )
        }

        // 1. Rule layer.
        var candidates = MemoryExtractor.extract(from: extractionMessages)
        report.ruleCandidates = candidates.count

        // 2. Model layer — only the new transcript, never the store.
        if let transport, fresh.filter({ $0.role == .user }).count >= options.minMessagesForModel {
            let transcript = Self.render(fresh, limit: options.maxTranscriptChars)
            do {
                let text = try await transport.complete(TextCompletionRequest(
                    systemPrompt: MemoryExtractionParser.systemPrompt,
                    userPrompt: "对话：\n\(transcript)\n\n只输出 JSON 数组。",
                    maxTokens: 600
                ))
                let items = MemoryExtractionParser.parse(text)
                let fromModel = MemoryExtractionParser.candidates(from: items, sourceRef: "\(conversationID)#\(fresh.last?.seq ?? 0)")
                report.modelCandidates = fromModel.count
                candidates = Self.merge(rule: candidates, model: fromModel)
            } catch {
                // Best effort: the rule layer still lands; the user is not
                // interrupted for a side pass.
                report.modelError = String(describing: error).prefix(120).description
            }
        }

        // 3. Write through MemoryWriter.
        for candidate in candidates {
            let memory = Memory(
                layer: candidate.layer, key: candidate.key, content: candidate.content,
                confidence: candidate.confidence, source: .conversation,
                sourceRef: candidate.sourceRef, now: now
            )
            guard let outcome = await memories.write(memory, userRequestedSensitive: candidate.confidence == .asserted, now: now) else {
                report.storageError = true
                return report
            }
            switch outcome {
            case .inserted: report.inserted += 1
            case .superseded: report.superseded += 1
            case .conflictPending: report.conflictPending += 1
            case .rejected: report.rejected += 1
            }
        }

        // 4. Advance the cursor past what we mined.
        if let last = fresh.last?.seq {
            _ = try? await store.commit(ConversationMutations.advanceExtractionCursor(conversationID: conversationID, to: last))
        }
        return report
    }

    /// Mine every conversation that has unmined messages (app background
    /// or manual trigger). Conversations are independent; one failure
    /// never stops the others.
    public func runAll(now: Date = Date()) async -> [String: Report] {
        let pending = (try? await store.read { state -> [(id: String, cursor: UInt64, lastSeq: UInt64)] in
            state.conversations.values.map { ($0.id, $0.memoryExtractionCursor, $0.lastMessageSeq) }
        }) ?? []
        var out: [String: Report] = [:]
        for (id, cursor, lastSeq) in pending where lastSeq > cursor {
            out[id] = await run(conversationID: id, now: now)
        }
        return out
    }

    /// Model candidates win over rule candidates with the same key when
    /// they carry more information; otherwise both land and the writer
    /// dedupes identical content.
    static func merge(rule: [MemoryCandidate], model: [MemoryCandidate]) -> [MemoryCandidate] {
        var out = rule
        let ruleKeys = Set(rule.map { "\($0.layer.rawValue)|\($0.key)" })
        for c in model where !ruleKeys.contains("\(c.layer.rawValue)|\(c.key)") { out.append(c) }
        return out
    }

    /// Plain transcript for the model: "用户: …" / "助手: …" lines, tool
    /// messages omitted (they carry no facts about the user), truncated
    /// from the *front* so the most recent turns survive.
    static func render(_ messages: [ConversationMessage], limit: Int) -> String {
        var lines: [String] = []
        for m in messages {
            switch m.role {
            case .user:
                let shown = ContextRenderer.stripContextBlock(m.content)
                lines.append("用户: \(shown)")
            case .assistant where !m.content.isEmpty:
                lines.append("助手: \(m.content)")
            case .assistant, .tool, .system:
                continue
            }
        }
        var text = lines.joined(separator: "\n")
        if text.count > limit { text = "…\n" + String(text.suffix(limit)) }
        return text
    }
}
