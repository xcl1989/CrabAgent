import ContextLayer
import Foundation
import ProviderKit
import WorkStore

/// Local context-window budget estimator, rolling summariser, and multimodal
/// history decay (upgrade design Phase 1.3 & 1.4).
///
/// Guarantees a long mobile conversation never slams into a 413 context-length
/// failure:
/// 1. Only the most recent `maxImageUserTurns` user turns carry raw base64
///    images; older turns decay to a lightweight text placeholder.
/// 2. When estimated tokens exceed `compressionRatio` of `contextLimit`,
///    older messages beyond `keepRecentMessages` are compressed into a rolling
///    `<earlier-conversation-summary>` (or safely trimmed if offline/failing).
public enum ContextBudget: Sendable {
    public static let defaultContextLimit = 600_000
    public static let compressionRatio = 0.75
    public static let keepRecentMessages = 6
    public static let maxImageUserTurns = 2
    public static let tokensPerImage = 1024

    public struct PreparedHistory: Sendable, Equatable {
        public let messages: [RunCoordinator.Message]
        public let updatedSummary: (text: String, upToSeq: UInt64)?
        public let trimmedCount: Int
        public let estimatedTokens: Int

        public static func == (lhs: PreparedHistory, rhs: PreparedHistory) -> Bool {
            lhs.messages == rhs.messages
                && lhs.updatedSummary?.text == rhs.updatedSummary?.text
                && lhs.updatedSummary?.upToSeq == rhs.updatedSummary?.upToSeq
                && lhs.trimmedCount == rhs.trimmedCount
                && lhs.estimatedTokens == rhs.estimatedTokens
        }
    }

    /// Conservative heuristic token estimator (no heavy tokenizer dependency).
    public static func estimateTokens(text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var cjk = 0
        var other = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3000...0x303F).contains(v) {
                cjk += 1
            } else {
                other += 1
            }
        }
        return Int((Double(cjk) * 1.5 + Double(other) * 0.35).rounded(.up))
    }

    public static func estimateTokens(message: RunCoordinator.Message) -> Int {
        var total = 8 + estimateTokens(text: message.content)
        if let parts = message.parts {
            for part in parts {
                if case .imageBase64 = part { total += tokensPerImage }
            }
        }
        return total
    }

    public static func estimateTokens(systemPrompt: String, messages: [RunCoordinator.Message]) -> Int {
        let base = estimateTokens(text: systemPrompt) + 256
        return base + messages.reduce(0) { $0 + estimateTokens(message: $1) }
    }

    /// Build `RunCoordinator.Message` history from stored transcript with
    /// 2-turn multimodal image decay and context-window protection.
    /// Set `forceCompact = true` when reactively retrying after a provider
    /// returns `contextLength` (e.g. smaller-window models under the default budget).
    public static func prepare(
        storedMessages: [ConversationMessage],
        existingSummary: String?,
        compressedUpToSeq: UInt64,
        systemPrompt: String,
        contextLimit: Int = defaultContextLimit,
        forceCompact: Bool = false,
        imageLoader: @Sendable (MessageAttachment) -> String?,
        transport: (any TextCompletionTransport)?
    ) async -> PreparedHistory {
        let relevant = storedMessages.filter {
            ($0.role == .user) || ($0.role == .assistant && !$0.content.isEmpty)
        }

        // Identify the latest `maxImageUserTurns` user messages that actually have image attachments.
        let imageUserSeqs = Set(
            relevant
                .filter { $0.role == .user && !$0.attachments.isEmpty }
                .suffix(maxImageUserTurns)
                .map(\.seq)
        )

        func buildMessage(_ m: ConversationMessage) -> RunCoordinator.Message {
            switch m.role {
            case .user:
                let clean = ContextRenderer.stripContextBlock(m.content)
                if m.attachments.isEmpty {
                    return .user(clean)
                }
                if imageUserSeqs.contains(m.seq) {
                    var parts: [RunCoordinator.ContentPart] = []
                    if !clean.isEmpty { parts.append(.text(clean)) }
                    var loaded = 0
                    for att in m.attachments {
                        if let b64 = imageLoader(att) {
                            parts.append(.imageBase64(mimeType: att.mimeType, base64: b64))
                            loaded += 1
                        }
                    }
                    if loaded > 0 {
                        return RunCoordinator.Message(role: .user, content: clean, parts: parts)
                    }
                }
                let placeholder = "[已附 \(m.attachments.count) 张图片，历史图像数据已省略]"
                let text = clean.isEmpty ? placeholder : "\(placeholder)\n\(clean)"
                return .user(text)
            case .assistant:
                return .assistant(m.content)
            case .tool, .system:
                return .assistant("")
            }
        }

        // Apply any existing rolling summary first.
        var activeRows = relevant
        var summary = existingSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
        var cursor = compressedUpToSeq
        if let s = summary, !s.isEmpty, cursor > 0 {
            let newer = relevant.filter { $0.seq > cursor }
            if !newer.isEmpty { activeRows = newer }
        }

        var built = activeRows.map(buildMessage)
        if let s = summary, !s.isEmpty, cursor > 0 {
            built.insert(.user("<earlier-conversation-summary>\n\(s)\n</earlier-conversation-summary>"), at: 0)
        }

        let threshold = Int(Double(max(4096, contextLimit)) * compressionRatio)
        var estimated = estimateTokens(systemPrompt: systemPrompt, messages: built)
        let recentWindow = forceCompact ? min(keepRecentMessages, max(2, activeRows.count / 2)) : keepRecentMessages
        let needsCompression = forceCompact ? (activeRows.count > 2) : (estimated > threshold && activeRows.count > recentWindow)
        guard needsCompression else {
            return PreparedHistory(messages: built, updatedSummary: nil, trimmedCount: 0, estimatedTokens: estimated)
        }

        // Split older rows from recent window to compress.
        let splitIndex = max(1, activeRows.count - recentWindow)
        let olderRows = Array(activeRows[..<splitIndex])
        let recentRows = Array(activeRows[splitIndex...])
        let newCutoffSeq = olderRows.last?.seq ?? cursor

        var updatedSummary: (String, UInt64)?
        if let transport {
            var digestLines: [String] = []
            if let s = summary, !s.isEmpty { digestLines.append("已有摘要：\n\(s)") }
            digestLines.append("新增对话：")
            for row in olderRows {
                let speaker = row.role == .user ? "用户" : "助手"
                digestLines.append("\(speaker)：\(String(row.content.prefix(600)))")
            }
            let prompt = digestLines.joined(separator: "\n")
            let req = TextCompletionRequest(
                systemPrompt: "请将以下历史对话压缩为简洁的中文要点摘要（≤ 300 字），保留事实、结论、人名、数字和未完成事项，不要编造。",
                userPrompt: prompt,
                maxTokens: 450
            )
            if let result = try? await transport.complete(req) {
                let cleaned = result.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    summary = cleaned
                    cursor = newCutoffSeq
                    updatedSummary = (cleaned, newCutoffSeq)
                }
            }
        }

        var finalMessages = recentRows.map(buildMessage)
        if let s = summary, !s.isEmpty {
            finalMessages.insert(.user("<earlier-conversation-summary>\n\(s)\n</earlier-conversation-summary>"), at: 0)
        }

        // Fallback FIFO trim if still above hard limit (e.g. transport unavailable or huge single turns).
        // Preserve the rolling summary at index 0 if present so long-range memory is never discarded first.
        var trimmed = updatedSummary == nil ? olderRows.count : 0
        let hasSummaryHeader = summary?.isEmpty == false
        let trimIndex = hasSummaryHeader ? 1 : 0
        let minCount = hasSummaryHeader ? 3 : 2
        let hardLimit = Int(Double(max(4096, contextLimit)) * 0.92)
        while finalMessages.count > minCount,
              estimateTokens(systemPrompt: systemPrompt, messages: finalMessages) > hardLimit {
            finalMessages.remove(at: trimIndex)
            trimmed += 1
        }
        estimated = estimateTokens(systemPrompt: systemPrompt, messages: finalMessages)
        return PreparedHistory(
            messages: finalMessages,
            updatedSummary: updatedSummary,
            trimmedCount: trimmed,
            estimatedTokens: estimated
        )
    }
}
