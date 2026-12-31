import ContextLayer
import Foundation
import Observation
import ProviderKit
import WorkStore

/// App-wide observable model. Owns stores; views observe projections and
/// call intent methods. Execution lives in `RunCoordinator`, never here.
///
/// Conversations (roadmap §2.2): `conversations` is the list,
/// `activeConversationID` selects which transcript `transcript` /
/// `documents` project. Every mutation goes through `WorkStoreProtocol`
/// so the in-memory and SQLite stores behave identically; the UI never
/// holds state the store does not.
@MainActor
@Observable
public final class AppModel {
    public let memories: MemoryStore
    public let work: any WorkStoreProtocol
    public let events: WorkEventLog
    public let providers: ProviderStore
    public let catalog: ProviderCatalog
    public let container: AppContainer
    /// Link to the desktop CrabAgent (roadmap F1). Injected so UI tests can
    /// use an in-memory store instead of the Keychain.
    public let desktop: DesktopLink
    /// Every desktop this phone is paired with (roadmap F1). The assistant's
    /// handoff tool reads this to offer a choice.
    public let desktops: DesktopManager
    /// phone conversation id → desktop session id. One phone chat maps to one
    /// desktop session so repeated handoffs append instead of piling up
    /// sessions. Persisted in UserDefaults; not part of the work store.
    public private(set) var desktopSessions: [String: String] = [:]
    /// Desktop task created by the most recent handoff in the active turn,
    /// paired with the exact desktop that accepted it so reply readback never
    /// hits the wrong Mac.
    public var pendingDesktopTask: Int?
    public var pendingDesktopID: UUID?
    /// Pending multimodal images staged in the chat composer before sending.
    public var pendingAttachments: [MessageAttachment] = []
    private let desktopSessionsKey = "com.crabagent.ios.desktop-sessions"
    private let shareStorageAvailable: Bool

    // MARK: Conversation state
    public private(set) var conversations: [Conversation] = []
    public private(set) var activeConversationID: String?
    /// Bumped after every transcript mutation so SwiftUI re-reads the
    /// derived `transcript` even when the array identity is unchanged.
    public private(set) var transcriptRevision = 0
    /// Bumped when `conversations` is reloaded (rename, archive, new).
    public private(set) var conversationsRevision = 0
    public var draft: String = ""
    public var isRunning = false
    public private(set) var isImportingShare = false
    public var lastError: String?
    public var canChat: Bool {
        _ = providerRevision
        return configuredProvider() != nil && !providerNeedsKey
    }
    public var reminderWriter: (any ReminderWriting)?
    public var calendarWriter: (any CalendarWriting)?
    public var calendarReader: (any CalendarReading)?
    public var freeSlotProvider: (any ScheduleFreeSlotProviding)?
    public var reminderReader: (any ReminderReading)?
    public var contactSearcher: (any ContactSearching)?
    public var locationProvider: (any LocationProviding)?
    private var drafts: [String: String] = [:]
    private var activationRevision = 0
    public private(set) var documents: [ImportedDocument] = []
    /// Bumped whenever `ProviderStore` changes so SwiftUI re-reads computed
    /// provider labels (the store itself is not observable).
    public var providerRevision = 0
    /// L2 approval hook. Set by the UI layer to present a dialog; while
    /// nil the coordinator refuses every write tool (safe default).
    public var approvals: (@MainActor @Sendable (PendingApproval) async -> Bool)?
    /// Transient items for the active conversation that are not persisted
    /// as transcript messages: streaming assistant bubbles, tool rows,
    /// system notices. Keyed so the view model can update in place.
    public private(set) var liveItems: [TranscriptItem] = []

    public struct TranscriptItem: Sendable, Equatable, Identifiable {
        public enum Kind: Sendable, Equatable {
            case user(String)
            case assistant(text: String, reasoning: String)
            case tool(name: String, ok: Bool)
            case system(String)
            /// A desktop handoff waiting for the user to pick a computer.
            /// Rendered inline as a card so the conversation is never blocked
            /// by a modal. `choices` are the paired desktops; tapping one
            /// resumes the pending approval.
            case handoff(summary: String, choices: [HandoffChoice], decided: Bool)
            /// An L2 tool action waiting for inline confirmation in the chat
            /// stream (no modal system alert).
            case approval(
                requestID: String,
                toolName: String,
                skillName: String?,
                summary: String,
                outcome: ApprovalOutcome
            )
        }

        public enum ApprovalOutcome: String, Sendable, Equatable {
            case pending
            case approved
            case approvedAlways
            case declined
        }

        public struct HandoffChoice: Sendable, Equatable, Identifiable {
            public let id: UUID
            public let name: String
            public let address: String
            public init(id: UUID, name: String, address: String) { self.id = id; self.name = name; self.address = address }
        }
        public let id: UUID
        public var kind: Kind
        public var attachments: [MessageAttachment]
        public var toolTraces: [ToolTrace]
        public var steps: [AssistantStep]
        public init(
            id: UUID = UUID(), kind: Kind,
            attachments: [MessageAttachment] = [], toolTraces: [ToolTrace] = [],
            steps: [AssistantStep] = []
        ) {
            self.id = id
            self.kind = kind
            self.attachments = attachments
            self.toolTraces = toolTraces
            self.steps = steps
        }
    }

    public static let transcriptPageSize = 100

    /// Persisted transcript of the active conversation (user/assistant
    /// text only; tool traffic is collapsed) followed by live items.
    public var transcript: [TranscriptItem] {
        _ = transcriptRevision
        return storedTranscript + liveItems
    }
    /// Whether older messages exist before the currently loaded page.
    public private(set) var hasOlderTranscript = false
    public private(set) var isLoadingOlderTranscript = false
    private var oldestLoadedSeq: UInt64?
    private var storedTranscript: [TranscriptItem] = []

    public var activeConversation: Conversation? {
        _ = conversationsRevision
        guard let id = activeConversationID else { return nil }
        return conversations.first { $0.id == id }
    }

    public init(
        memories: MemoryStore? = nil,
        work: (any WorkStoreProtocol)? = nil,
        providers: ProviderStore? = nil,
        catalog: ProviderCatalog = .empty,
        container: AppContainer = AppContainer(),
        desktop: DesktopLink? = nil,
        desktops: DesktopManager? = nil
    ) {
        self.memories = memories ?? MemoryStore(url: container.supportDirectory.appendingPathComponent("memories.json"))
        if let work {
            self.shareStorageAvailable = true
            self.work = work
            self.events = (work as? InMemoryWorkStore)?.events ?? (work as? SQLiteWorkStore)?.eventLog() ?? WorkEventLog()
        } else if let sqlite = try? SQLiteWorkStore(path: container.workStoreURL.path) {
            self.shareStorageAvailable = true
            self.work = sqlite
            self.events = sqlite.eventLog()
        } else {
            self.shareStorageAvailable = false
            let memory = InMemoryWorkStore()
            self.work = memory
            self.events = memory.events
        }
        self.providers = providers ?? ProviderStore(directory: container.supportDirectory)
        self.catalog = catalog
        self.container = container
        self.desktop = desktop ?? DesktopLink()
        self.desktops = desktops ?? DesktopManager()
        // A phone paired before the multi-desktop manager existed has its
        // desktop only in `DesktopLink`. Import it so the assistant's handoff
        // tool is available without re-pairing.
        if self.desktops.desktops.isEmpty, let cfg = self.desktop.config {
            let host = cfg.serverURL.host ?? "Mac"
            self.desktops.add(name: host, config: cfg)
        }
        if let data = UserDefaults.standard.data(forKey: desktopSessionsKey),
           let map = try? JSONDecoder().decode([String: String].self, from: data) {
            desktopSessions = map
        }
        // Provider changes are delivered on the main queue; bump a counter
        // so SwiftUI re-reads `providerLabel` (computed from the store).
        let store = self.providers
        store.onChange = { [weak self] in
          MainActor.assumeIsolated { self?.providerRevision &+= 1 }
        }
    }

    // MARK: - Conversations

    /// Load the list and activate the most recent conversation, creating a
    /// fresh one on first launch. Idempotent; called once at startup.
    public func bootstrapConversations() async {
        await bootstrapTodos()
        await reloadNotes()
        reloadSkills()
        await reloadConversations()
        if let first = activeConversations.first {
            await activate(first.id)
        } else {
            await newConversation()
        }
    }

    /// Reload the full list (archived included); views filter through the
    /// `activeConversations` / `archivedConversations` projections.
    public func reloadConversations() async {
        let list = (try? await work.read { $0.conversationsSorted(includeArchived: true) }) ?? []
        conversations = list
        conversationsRevision &+= 1
    }

    /// Active (non-archived) conversations, newest first.
    public var activeConversations: [Conversation] {
        _ = conversationsRevision
        return conversations.filter { !$0.archived }
    }

    public var archivedConversations: [Conversation] {
        _ = conversationsRevision
        return conversations.filter { $0.archived }
    }

    /// Switch to a conversation. Reloads its transcript and documents from
    /// the store; the view model rebuilds `history` from the same
    /// messages so a switch never leaks one conversation's context into
    /// another.
    public func activate(_ conversationID: String) async {
        guard !isRunning, !isImportingShare, conversationID != activeConversationID else { return }
        await loadActive(conversationID)
    }

    /// Re-read the active conversation's loaded transcript window and documents
    /// from the store without clearing live items or discarding previously
    /// loaded older pages.
    public func reloadActive() async {
        guard let id = activeConversationID else { return }
        let oldest = oldestLoadedSeq
        let pageSize = Self.transcriptPageSize
        let state = try? await work.read { state -> (messages: [ConversationMessage], hasMore: Bool, documents: [ImportedDocument]) in
            let docs = state.documents(conversationID: id)
            if let oldest {
                let all = state.transcript(conversationID: id)
                let slice = all.filter { $0.seq >= oldest }
                let hasMore = all.first.map { $0.seq < oldest } ?? false
                return (slice, hasMore, docs)
            }
            let page = state.transcriptPage(conversationID: id, limit: pageSize)
            return (page.messages, page.hasMore, docs)
        }
        guard id == activeConversationID else { return }
        let msgs = state?.messages ?? []
        oldestLoadedSeq = msgs.first?.seq
        hasOlderTranscript = state?.hasMore ?? false
        storedTranscript = Self.project(msgs)
        documents = state?.documents ?? []
        transcriptRevision &+= 1
    }

    /// Prepend one older page of persisted messages for the active conversation.
    /// Returns `true` if older items were loaded.
    @discardableResult
    public func loadOlderTranscript() async -> Bool {
        guard let id = activeConversationID,
              hasOlderTranscript,
              !isLoadingOlderTranscript,
              let cursor = oldestLoadedSeq else { return false }
        isLoadingOlderTranscript = true
        defer { isLoadingOlderTranscript = false }
        let pageSize = Self.transcriptPageSize
        let page = try? await work.read { state in
            state.transcriptPage(conversationID: id, beforeSeq: cursor, limit: pageSize)
        }
        guard id == activeConversationID, let page else { return false }
        if let firstSeq = page.messages.first?.seq {
            oldestLoadedSeq = firstSeq
        }
        hasOlderTranscript = page.hasMore
        let olderItems = Self.project(page.messages)
        guard !olderItems.isEmpty else {
            transcriptRevision &+= 1
            return false
        }
        let existingIDs = Set(storedTranscript.map(\.id))
        let fresh = olderItems.filter { !existingIDs.contains($0.id) }
        storedTranscript = fresh + storedTranscript
        transcriptRevision &+= 1
        return !fresh.isEmpty
    }

    private func loadActive(_ conversationID: String) async {
        activationRevision &+= 1
        let revision = activationRevision
        let pageSize = Self.transcriptPageSize
        let state = try? await work.read { state in
            (
                page: state.transcriptPage(conversationID: conversationID, limit: pageSize),
                documents: state.documents(conversationID: conversationID)
            )
        }
        guard revision == activationRevision, !isRunning else { return }
        let msgs = state?.page.messages ?? []
        oldestLoadedSeq = msgs.first?.seq
        hasOlderTranscript = state?.page.hasMore ?? false
        isLoadingOlderTranscript = false
        storedTranscript = Self.project(msgs)
        documents = state?.documents ?? []
        liveItems = []
        if let current = activeConversationID { drafts[current] = draft }
        draft = drafts[conversationID] ?? ""
        activeConversationID = conversationID
        lastError = nil
        transcriptRevision &+= 1
    }

    /// Start a fresh conversation. If an *untouched* one already exists
    /// (default title, no messages) it is reused instead of piling up empty
    /// rows — the "新对话 / 新对话" the first P2 build produced.
    @discardableResult
    public func newConversation() async -> Conversation? {
        guard !isRunning, !isImportingShare else { return nil }
        let existing = try? await work.read { state -> Conversation? in
            state.conversationsSorted().first { $0.title == "新对话" && $0.lastMessageSeq == 0 && $0.documentIDs.isEmpty }
        }
        if let existing {
            await activate(existing.id)
            return existing
        }
        let created = try? await work.commit(ConversationMutations.create(title: "", now: Date()))
        await reloadConversations()
        if let created { await activate(created.id) }
        return created
    }

    public func rename(_ conversationID: String, to title: String) async {
        _ = try? await work.commit(ConversationMutations.rename(conversationID: conversationID, title: title))
        await reloadConversations()
    }

    public func setArchived(_ conversationID: String, _ archived: Bool) async {
        guard !isRunning, !isImportingShare else { return }
        _ = try? await work.commit(ConversationMutations.setArchived(conversationID: conversationID, archived: archived))
        await reloadConversations()
        if archived && activeConversationID == conversationID {
            if let next = activeConversations.first {
                await activate(next.id)
            } else {
                await newConversation()
            }
        }
    }

    /// Delete a conversation. Imported files that no other conversation
    /// references are removed from the container. Refuses (and surfaces
    /// the reason) while a task in it is running.
    public func delete(_ conversationID: String) async {
        guard !isRunning, !isImportingShare else { return }
        do {
            let orphaned = try await work.commit(ConversationMutations.delete(conversationID: conversationID, now: Date()))
            container.removeImported(relativePaths: orphaned)
            container.imageAttachments.remove(relativePaths: orphaned)
            drafts[conversationID] = nil
        } catch WorkStoreError.activeRunExists {
            lastError = "这个对话还有任务在运行，等它结束再删除。"
            return
        } catch {
            lastError = "删除失败。"
            return
        }
        await reloadConversations()
        if activeConversationID == conversationID {
            if let next = activeConversations.first { await activate(next.id) } else { await newConversation() }
        }
    }

    // MARK: - Transcript persistence

    /// Persist messages and refresh the projected transcript. Called by
    /// the view model at turn boundaries (user message sent; assistant
    /// reply finished) so a crash mid-stream loses at most the in-flight
    /// assistant message, never the user's.
    @discardableResult
    public func persist(_ messages: [ConversationMessage]) async -> Bool {
        guard let id = messages.first?.conversationID, messages.allSatisfy({ $0.conversationID == id }) else { return false }
        do {
            _ = try await work.commit(ConversationMutations.append(conversationID: id, messages: messages, now: .now))
        } catch { return false }
        await reloadConversations()
        if activeConversationID == id { await reloadActive() }
        return true
    }

    /// Replace the live (not yet persisted) items.
    public func setLiveItems(_ items: [TranscriptItem]) {
        liveItems = items
        transcriptRevision &+= 1
    }

    public func appendSystemMessage(_ text: String) {
        liveItems.append(.init(kind: .system(text)))
        transcriptRevision &+= 1
    }

    /// Add a live (non-persisted) item, e.g. an inline handoff card.
    public func appendLiveItem(_ item: TranscriptItem) {
        liveItems.append(item)
        transcriptRevision &+= 1
    }

    /// Mark an inline handoff card as decided so it stops offering choices.
    public func resolveHandoffCard(_ id: UUID, approved: Bool) {
        guard let index = liveItems.firstIndex(where: { $0.id == id }),
              case .handoff(let summary, let choices, _) = liveItems[index].kind else { return }
        liveItems[index].kind = .handoff(summary: summary, choices: approved ? [] : choices, decided: true)
        transcriptRevision &+= 1
    }

    /// Mark an inline approval card as decided so it stops offering buttons.
    public func resolveApprovalCard(_ id: UUID, outcome: TranscriptItem.ApprovalOutcome) {
        guard let index = liveItems.firstIndex(where: { $0.id == id }),
              case .approval(let requestID, let toolName, let skillName, let summary, _) = liveItems[index].kind else {
            return
        }
        liveItems[index].kind = .approval(
            requestID: requestID,
            toolName: toolName,
            skillName: skillName,
            summary: summary,
            outcome: outcome
        )
        transcriptRevision &+= 1
    }

    /// Persisted messages → transcript rows. Uses deterministic IDs keyed by
    /// `(conversationID, seq, role)` so `reloadActive()` never recreates rows
    /// or resets expanded thinking/tool UI state.
    static func project(_ messages: [ConversationMessage]) -> [TranscriptItem] {
        messages.compactMap { m in
            let stableID = stableMessageID(conversationID: m.conversationID, seq: m.seq, role: m.role.rawValue)
            switch m.role {
            case .user:
                // Strip any legacy P2 context block. New messages are stored verbatim.
                return .init(
                    id: stableID,
                    kind: .user(ContextRenderer.stripContextBlock(m.content)),
                    attachments: m.attachments
                )
            case .assistant where !m.content.isEmpty || !m.steps.isEmpty:
                let resolvedSteps: [AssistantStep]
                if !m.steps.isEmpty {
                    resolvedSteps = m.steps
                } else {
                    var fallback: [AssistantStep] = []
                    if let r = m.reasoning, !r.isEmpty {
                        fallback.append(.reasoning(id: "legacy-reason-\(m.seq)", text: r))
                    }
                    fallback.append(contentsOf: m.toolTraces.map { .tool($0) })
                    resolvedSteps = fallback
                }
                return .init(
                    id: stableID,
                    kind: .assistant(text: m.content, reasoning: m.reasoning ?? ""),
                    toolTraces: m.toolTraces,
                    steps: resolvedSteps
                )
            case .assistant, .tool, .system:
                return nil
            }
        }
    }

    private static func stableMessageID(conversationID: String, seq: UInt64, role: String) -> UUID {
        let hex = Digest.sha256Hex("msg|\(conversationID)|\(seq)|\(role)")
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        var idx = hex.startIndex
        for _ in 0..<16 {
            let next = hex.index(idx, offsetBy: 2)
            bytes.append(UInt8(hex[idx..<next], radix: 16) ?? 0)
            idx = next
        }
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    // MARK: - Memory extraction (roadmap §2.1)

    /// Outcome of one background extraction pass, for the UI badge.
    public struct ExtractionSummary: Sendable, Equatable {
        public var newCandidates: Int
        public var modelError: Bool
        public var storageError = false
        public init(newCandidates: Int = 0, modelError: Bool = false) {
            self.newCandidates = newCandidates
            self.modelError = modelError
        }
    }

    /// Bumped after each pass so the memory panel can refresh.
    public private(set) var extractionRevision = 0
    public private(set) var memoryRevision = 0
    private var extractionRunning = false
    public private(set) var lastExtraction = ExtractionSummary()

    /// Mine every conversation with unmined messages. Uses the configured
    /// provider for the model layer; without one only the rule layer runs.
    /// Never throws — this is a side pass.
    @discardableResult
    public func runMemoryExtraction() async -> ExtractionSummary {
        guard !extractionRunning else { return lastExtraction }
        extractionRunning = true
        defer { extractionRunning = false }
        let service = MemoryExtractionService(store: work, memories: memories, transport: makeTextTransport())
        let reports = await service.runAll()
        var summary = ExtractionSummary()
        for (_, r) in reports {
            summary.newCandidates += r.inserted + r.superseded + r.conflictPending
            if r.modelError != nil { summary.modelError = true }
            if r.storageError { summary.storageError = true }
        }
        lastExtraction = summary
        extractionRevision &+= 1
        memoryRevision &+= 1
        return summary
    }

    /// Routing policy for Apple's on-device FoundationModels (`SystemLanguageModel`)
    /// across lightweight side passes (voice note structuring, document digest,
    /// auto-archive, memory extraction, briefings).
    public enum OnDeviceModelPolicy: String, CaseIterable, Identifiable, Sendable {
        /// Use cloud when configured; fall back to on-device when offline or unconfigured.
        case fallback
        /// Prefer on-device first (free, offline, zero outbound privacy); fall back to cloud on error.
        case preferOnDevice
        /// Never invoke the on-device language model.
        case disabled

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .fallback: return "离线/未配置时兜底"
            case .preferOnDevice: return "轻量整理优先端侧"
            case .disabled: return "关闭"
            }
        }

        public var subtitle: String {
            switch self {
            case .fallback: return "云端优先；没配 API Key 或断网时自动切到本机模型。"
            case .preferOnDevice: return "语音速记结构化、分享结论、归档优先走本机零费用模型，失败再回落云端。"
            case .disabled: return "所有整理任务仅使用云端模型。"
            }
        }
    }

    private static let onDevicePolicyDefaultsKey = "com.crabagent.ios.onDeviceModelPolicy"

    /// Injectable factory returning an on-device `TextCompletionTransport`
    /// (wired in the App target to Apple's `FoundationModels` on iOS 26+).
    public var onDeviceTextTransportProvider: (@Sendable () -> (any TextCompletionTransport)?)?

    /// User-selected routing policy for on-device side-pass inference.
    public var onDeviceModelPolicy: OnDeviceModelPolicy = {
        let raw = UserDefaults.standard.string(forKey: "com.crabagent.ios.onDeviceModelPolicy") ?? ""
        return OnDeviceModelPolicy(rawValue: raw) ?? .fallback
    }() {
        didSet {
            UserDefaults.standard.set(onDeviceModelPolicy.rawValue, forKey: Self.onDevicePolicyDefaultsKey)
        }
    }

    /// Cloud-only non-streaming transport (without on-device wrapping).
    public func makeCloudTextTransport() -> (any TextCompletionTransport)? {
        guard let (instance, entry) = configuredProvider(), let secret = providers.secret(for: instance) else { return nil }
        guard let baseURL = URL(string: instance.resolvedBaseURL(catalog: catalog)) else { return nil }
        let cfg = HTTPTextTransport.Config(
            baseURL: baseURL, apiKey: secret, model: instance.defaultModel,
            extraHeaders: HTTPTransport.extraHeaders(catalogType: instance.catalogType, conversationID: "extraction")
        )
        if entry.isAnthropic {
            return AnthropicTextTransport(config: cfg)
        }
        return HTTPTextTransport(config: cfg)
    }

    /// Shared by memory extraction, voice structuring, document digest, auto-archive,
    /// and briefings. Composes cloud and on-device transports per `onDeviceModelPolicy`.
    public func makeTextTransport() -> (any TextCompletionTransport)? {
        let cloud = makeCloudTextTransport()
        let onDevice = (onDeviceModelPolicy == .disabled) ? nil : onDeviceTextTransportProvider?()
        switch onDeviceModelPolicy {
        case .disabled:
            return cloud
        case .fallback:
            if let cloud, let onDevice {
                return FallbackTextTransport(primary: cloud, fallback: onDevice)
            }
            return cloud ?? onDevice
        case .preferOnDevice:
            if let onDevice, let cloud {
                return FallbackTextTransport(primary: onDevice, fallback: cloud)
            }
            return onDevice ?? cloud
        }
    }

    // MARK: - Multimodal image staging (Phase 1.3)

    /// Stage a picked/captured image into the active conversation's attachment
    /// folder so it is ready to send on the next message.
    @discardableResult
    public func stageImage(data: Data) throws -> MessageAttachment {
        guard let conversationID = activeConversationID else { throw ContainerError.noActiveConversation }
        let att = try container.imageAttachments.saveImage(data: data, conversationID: conversationID)
        pendingAttachments.append(att)
        return att
    }

    public func removeStagedAttachment(_ id: String) {
        if let idx = pendingAttachments.firstIndex(where: { $0.id == id }) {
            let removed = pendingAttachments.remove(at: idx)
            container.imageAttachments.remove(relativePaths: [removed.relativePath])
        }
    }

    public func clearStagedAttachments(deleteFiles: Bool = false) {
        if deleteFiles {
            container.imageAttachments.remove(relativePaths: pendingAttachments.map(\.relativePath))
        }
        pendingAttachments = []
    }

    // MARK: - Local usage stats (Phase 1.5)

    public func usageSummary() async -> [UsageRecord] {
        let records = (try? await work.read { Array($0.usageRecords.values) }) ?? []
        return records.sorted { ($0.dateKey, $0.updatedAt) > ($1.dateKey, $1.updatedAt) }
    }

    public func recordUsage(
        providerType: String, modelID: String,
        inputTokens: Int, outputTokens: Int, reasoningTokens: Int = 0
    ) async {
        guard inputTokens > 0 || outputTokens > 0 else { return }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        let key = df.string(from: Date())
        _ = try? await work.commit(ConversationMutations.recordUsage(
            dateKey: key, providerType: providerType, modelID: modelID,
            inputTokens: inputTokens, outputTokens: outputTokens, reasoningTokens: reasoningTokens
        ))
    }

    /// Resolve an imported document's local container URL for QuickLook preview.
    public func documentURL(for document: ImportedDocument) -> URL? {
        let parts = document.relativePath.split(separator: "/").map(String.init)
        guard parts.first == "Imports", !parts.contains("..") else { return nil }
        return container.supportDirectory.appendingPathComponent(document.relativePath)
    }

    /// Re-run OCR on an imported document and update its cached text + digest.
    public func retryOCR(for document: ImportedDocument) async -> String? {
        guard let url = documentURL(for: document) else { return nil }
        guard let text = try? await DocumentTextExtractor.extract(from: url) else { return nil }
        try? Data(text.utf8).write(to: url.appendingPathExtension("ocr"), options: .atomic)
        await container.invalidateCache(documentID: document.id)
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            _ = await digestDocument(document, force: true)
        }
        return text
    }

    // MARK: - Todos (tools roadmap §2.2 / §3.1)

    /// Bumped after any todo mutation so Today / lists re-read `openTodos`.
    public private(set) var todoRevision = 0
    private var todosCached: [Todo] = []
    private var completedTodosCached: [Todo] = []
    /// Open todos, follow-ups first. Served from a cache that every
    /// mutation below refreshes, so the view never awaits per row.
    public var openTodos: [Todo] {
        _ = todoRevision
        return todosCached
    }

    /// Recently completed todos (newest first, up to 10) for history/re-open.
    public var recentCompletedTodos: [Todo] {
        _ = todoRevision
        return completedTodosCached
    }

    /// Load todos and run the one-off follow-up migration. Idempotent.
    public func bootstrapTodos() async {
        _ = try? await work.commit(TodoMutations.migrateFollowUps(now: .now))
        await reloadTodos()
    }

    public func reloadTodos() async {
        let snapshot = (try? await work.read { (state: WorkState) -> ([Todo], [Todo]) in
            let open = state.openTodos()
            let done = state.todos.values
                .filter { $0.done }
                .sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
            return (open, Array(done.prefix(10)))
        }) ?? ([], [])
        todosCached = snapshot.0
        completedTodosCached = snapshot.1
        todoRevision &+= 1
    }

    @discardableResult
    public func addTodo(_ todo: Todo) async -> Todo? {
        guard let created = try? await work.commit(TodoMutations.create(todo)) else { return nil }
        await reloadTodos()
        return created
    }

    @discardableResult
    public func completeTodo(_ id: String, _ done: Bool) async -> Bool {
        guard (try? await work.commit(TodoMutations.complete(id: id, done: done, now: .now))) != nil else { return false }
        await reloadTodos()
        return true
    }

    @discardableResult
    public func updateTodo(
        id: String,
        title: String? = nil,
        notes: String? = nil,
        dueAt: Date? = nil,
        clearDue: Bool = false
    ) async -> Bool {
        guard (try? await work.commit(TodoMutations.update(id: id, title: title, notes: notes, dueAt: dueAt, clearDue: clearDue))) != nil else { return false }
        await reloadTodos()
        return true
    }

    @discardableResult
    public func deleteTodo(_ id: String) async -> Bool {
        guard (try? await work.commit(TodoMutations.delete(id: id))) != nil else { return false }
        await reloadTodos()
        return true
    }

    /// Mark a conversation as a follow-up the way the chat header's flag
    /// used to — now a linked todo. Clearing removes the open linked todo.
    @discardableResult
    public func setFollowUp(_ conversationID: String, marked: Bool) async -> Bool {
        if marked {
            let existing = try? await work.read { (state: WorkState) in state.hasOpenFollowUp(conversationID: conversationID) }
            if existing != true {
                let title = activeConversation?.title ?? "跟进"
                guard (try? await work.commit(TodoMutations.create(
                    Todo(title: title, conversationID: conversationID, source: .followUp)
                ))) != nil else { return false }
            }
        } else {
            let ids = (try? await work.read { (state: WorkState) in
                state.todos.values.filter { $0.conversationID == conversationID && !$0.done }.map(\.id)
            }) ?? []
            for id in ids { _ = try? await work.commit(TodoMutations.complete(id: id, done: true, now: .now)) }
        }
        await reloadTodos()
        return true
    }

    public func isFollowUp(_ conversationID: String) -> Bool {
        _ = todoRevision
        return todosCached.contains { $0.conversationID == conversationID }
    }

    /// Structure a transcript with the configured model (tools roadmap §2.2).
    public func structureVoiceNote(
        _ transcript: String,
        mode: VoiceNoteStructure.Mode = .quickNote
    ) async -> VoiceNoteService.Outcome {
        await VoiceNoteService(transport: makeTextTransport()).structure(transcript: transcript, mode: mode)
    }

    // MARK: - Notes & Digestion Flywheel (Phase 3.1 / 3.2)

    public private(set) var notesRevision = 0
    private var notesCached: [Note] = []
    public var notes: [Note] {
        _ = notesRevision
        return notesCached
    }

    public func reloadNotes() async {
        notesCached = (try? await work.read { $0.notesSorted() }) ?? []
        notesRevision &+= 1
    }

    @discardableResult
    public func addNote(_ note: Note) async -> Note? {
        guard let saved = try? await work.commit(NoteMutations.create(note)) else { return nil }
        await reloadNotes()
        return saved
    }

    @discardableResult
    public func updateNote(id: String, title: String? = nil, body: String? = nil, tags: [String]? = nil) async -> Note? {
        guard let updated = try? await work.commit(NoteMutations.update(id: id, title: title, body: body, tags: tags)) else { return nil }
        await reloadNotes()
        return updated
    }

    @discardableResult
    public func deleteNote(_ id: String) async -> Bool {
        guard (try? await work.commit(NoteMutations.delete(id: id))) == true else { return false }
        await reloadNotes()
        return true
    }

    // MARK: - Skills (local SKILL.md + desktop sync)

    public var skillStore: SkillStore {
        SkillStore(root: container.supportDirectory)
    }

    /// Complete skill packages (`scripts/`, `references/`) so their own
    /// scripts can run on this device. Populated by `syncSkillPackages`.
    public var skillPackages: SkillPackageStore {
        SkillPackageStore(root: container.supportDirectory.appendingPathComponent("SkillPackages", isDirectory: true))
    }

    /// Interpreter injected by the app target; nil when the build has none.
    public var scriptRunner: (any ScriptRunner)?

    /// Runnable entry points across installed skill packages, for the tool
    /// description and the skills page.
    public func runnableScripts(enabledOnly: Bool = true) -> [SkillScript] {
        let disabled = enabledOnly ? skillStore.disabledSkillNames() : []
        return skillPackages.installedSkills()
            .filter { !disabled.contains($0) }
            .flatMap { skillPackages.entryPoints(skill: $0) }
    }

    /// Runs a single installed skill script directly (used by the skills detail
    /// inspector's "test run" sheet).
    public func runSkillScript(_ script: SkillScript, arguments: [String]) async throws -> ScriptRunResult {
        guard let runner = scriptRunner else { throw ScriptRunnerError.runtimeUnavailable }
        guard let url = skillPackages.scriptURL(skill: script.skillName, relativePath: script.relativePath),
              FileManager.default.fileExists(atPath: url.path) else {
            throw ScriptRunnerError.launchFailed("脚本文件不存在，请先同步技能包")
        }
        return try await runner.run(
            scriptPath: url.path,
            arguments: arguments,
            workingDirectory: skillPackages.directory(for: script.skillName).path,
            environment: [:],
            timeout: 120
        )
    }

    /// Downloads whole skill packages from the desktop so their scripts can
    /// run here. Failures are reported per skill rather than aborting the sync,
    /// because a Markdown-only skill is still useful without its scripts.
    public func syncSkillPackages(
        names: [String]? = nil,
        from explicitLink: DesktopLink? = nil
    ) async -> (installed: [String], failed: [(String, String)]) {
        guard let link = explicitLink ?? desktops.activeLink ?? (desktop.isPaired ? desktop : nil) else {
            return ([], [])
        }
        var installed: [String] = []
        var failed: [(String, String)] = []
        let store = skillPackages
        do {
            try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        } catch {
            return ([], [(names?.first ?? "*", error.localizedDescription)])
        }
        for summary in (try? await link.listSkills()) ?? [] {
            if let names, !names.contains(summary.name) { continue }
            guard let normalized = SkillStore.normalizeName(summary.name) else {
                failed.append((summary.name, "技能名称无效"))
                continue
            }
            do {
                let archive = try await link.skillBundle(name: summary.name)
                try store.install(skill: normalized, archive: archive)
                installed.append(normalized)
            } catch {
                failed.append((summary.name, error.localizedDescription))
            }
        }
        skillsRevision &+= 1
        return (installed, failed)
    }

    public private(set) var skillsRevision = 0
    private var skillsCached: [Skill] = []
    private var disabledSkillsCached: Set<String> = []
    public var skills: [Skill] {
        _ = skillsRevision
        return skillsCached
    }

    public var disabledSkills: Set<String> {
        _ = skillsRevision
        return disabledSkillsCached
    }

    public var enabledSkills: [Skill] {
        let disabled = disabledSkills
        return skills.filter { !disabled.contains($0.name) }
    }

    public func isSkillEnabled(_ name: String) -> Bool {
        !disabledSkills.contains(name)
    }

    public func setSkillEnabled(_ enabled: Bool, name: String) throws {
        try skillStore.setEnabled(enabled, name: name)
        reloadSkills()
    }

    public func reloadSkills() {
        skillsCached = skillStore.listAll()
        disabledSkillsCached = skillStore.disabledSkillNames()
        skillsRevision &+= 1
    }

    @discardableResult
    public func saveSkill(
        name: String,
        description: String,
        content: String,
        source: Skill.Source = .local
    ) throws -> Skill {
        let saved = try skillStore.save(name: name, description: description, content: content, source: source)
        reloadSkills()
        return saved
    }

    @discardableResult
    public func duplicateSkill(from sourceName: String, to newName: String) throws -> Skill {
        guard let original = skillStore.load(name: sourceName) else {
            throw SkillStore.Failure.invalidName(sourceName)
        }
        let saved = try skillStore.save(
            name: newName,
            description: original.description,
            content: original.content,
            source: .local
        )
        reloadSkills()
        return saved
    }

    @discardableResult
    public func importSkill(markdown: String) throws -> Skill {
        let saved = try skillStore.importMarkdown(markdown, source: .local)
        reloadSkills()
        return saved
    }

    public func deleteSkill(name: String) throws {
        try skillStore.delete(name: name)
        try? skillPackages.remove(skill: name)
        reloadSkills()
    }

    public struct SkillSyncReport: Equatable, Sendable {
        public let synced: Int
        public let skippedLocal: Int
        public let names: [String]
        public let packagesSynced: Int
        public let runnableScriptCount: Int
        public let bundleError: String?
        public init(
            synced: Int,
            skippedLocal: Int,
            names: [String],
            packagesSynced: Int = 0,
            runnableScriptCount: Int = 0,
            bundleError: String? = nil
        ) {
            self.synced = synced
            self.skippedLocal = skippedLocal
            self.names = names
            self.packagesSynced = packagesSynced
            self.runnableScriptCount = runnableScriptCount
            self.bundleError = bundleError
        }
    }

    /// Fetches the current skill catalog from the active paired desktop for
    /// selective sync UI.
    public func listDesktopSkills(from explicitLink: DesktopLink? = nil) async throws -> [DesktopSkillSummary] {
        let link = explicitLink ?? desktops.activeLink ?? desktop
        return try await link.listSkills()
    }

    /// Pulls skills from the active paired desktop (`GET /api/settings/skills` + detail)
    /// and saves them into the local `SkillStore` as `.desktop`-sourced `SKILL.md`.
    /// When `names` is provided, only those skills are synced.
    /// When a desktop skill ships auxiliary files (such as `scripts/`), also
    /// best-effort downloads its tar bundle into `skillPackages` so `run_skill_script`
    /// can execute its entry points on-device. Existing `.local` skills with the
    /// same name are preserved unless `overwriteLocal` is true.
    public func syncSkillsFromDesktop(
        from explicitLink: DesktopLink? = nil,
        overwriteLocal: Bool = false,
        names: Set<String>? = nil
    ) async throws -> SkillSyncReport {
        let link = explicitLink ?? desktops.activeLink ?? desktop
        let summaries = try await link.listSkills()
        var syncedNames: [String] = []
        var skippedLocal = 0
        var packagesSynced = 0
        var firstBundleError: String?
        let packageStore = skillPackages
        for summary in summaries {
            guard let normalized = SkillStore.normalizeName(summary.name) else { continue }
            if let names, !names.contains(summary.name) && !names.contains(normalized) {
                continue
            }
            if !overwriteLocal, let existing = skillStore.load(name: normalized), existing.source == .local {
                skippedLocal += 1
                continue
            }
            let detail = try await link.skillDetail(name: summary.name)
            guard !detail.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let saved = try skillStore.save(
                name: detail.name,
                description: detail.description,
                content: detail.content,
                source: .desktop
            )
            syncedNames.append(saved.name)

            let hasAux = !(detail.auxiliaryFiles ?? summary.auxiliaryFiles ?? []).isEmpty
            if hasAux {
                do {
                    try FileManager.default.createDirectory(at: packageStore.root, withIntermediateDirectories: true)
                    let archive = try await link.skillBundle(name: summary.name)
                    try packageStore.install(skill: saved.name, archive: archive)
                    packagesSynced += 1
                } catch let err as DesktopLinkError {
                    if firstBundleError == nil { firstBundleError = err.message }
                } catch {
                    if firstBundleError == nil { firstBundleError = error.localizedDescription }
                }
            }
        }
        reloadSkills()
        let scriptCount = runnableScripts(enabledOnly: false).count
        return SkillSyncReport(
            synced: syncedNames.count,
            skippedLocal: skippedLocal,
            names: syncedNames,
            packagesSynced: packagesSynced,
            runnableScriptCount: scriptCount,
            bundleError: firstBundleError
        )
    }

    /// Re-syncs a single skill by name from the active paired desktop.
    public func syncSingleSkillFromDesktop(
        name: String,
        overwriteLocal: Bool = true,
        from explicitLink: DesktopLink? = nil
    ) async throws -> SkillSyncReport {
        try await syncSkillsFromDesktop(from: explicitLink, overwriteLocal: overwriteLocal, names: [name])
    }

    public func markCaptureOffered(_ conversationID: String) async {
        _ = try? await work.commit(ConversationMutations.markCaptureOffered(conversationID: conversationID))
        await reloadConversations()
    }

    /// Generate cross-source "Today Insight" morning briefing (cached per day).
    public func generateMorningBriefing(
        scheduleLines: [String],
        locationLabel: String? = nil,
        force: Bool = false
    ) async -> MorningBriefing? {
        let key = "com.crabagent.ios.morning-briefing." + MorningBriefingService.dayKey(.now)
        if !force, let data = UserDefaults.standard.data(forKey: key),
           let cached = try? JSONDecoder().decode(MorningBriefing.self, from: data) {
            return cached
        }
        let allMemories = await memories.all()
        let input = MorningBriefingService.Input(
            scheduleLines: scheduleLines,
            openTodos: openTodos,
            recentConversations: activeConversations,
            recentNotes: notes,
            memories: allMemories,
            locationLabel: locationLabel
        )
        guard let briefing = await MorningBriefingService(transport: makeTextTransport()).generate(input: input) else {
            return nil
        }
        if let data = try? JSONEncoder().encode(briefing) {
            UserDefaults.standard.set(data, forKey: key)
        }
        return briefing
    }

    /// Generate this week's Markdown review and optionally save as an artifact.
    public func generateWeeklyReview() async -> WeeklyReviewService.Outcome {
        guard let state = try? await work.read({ $0 }) else { return .failed("无法读取本地数据") }
        return await WeeklyReviewService(transport: makeTextTransport()).generate(from: state)
    }

    /// Drop the trailing assistant message in the active conversation so the
    /// caller can regenerate a fresh reply for the last user turn without
    /// duplicating the user message.
    @discardableResult
    public func removeLastAssistantMessage() async -> Bool {
        guard let conversationID = activeConversationID else { return false }
        let removed = (try? await work.commit(ConversationMutations.removeLastAssistant(conversationID: conversationID))) ?? false
        if removed { await reloadActive() }
        return removed
    }

    @discardableResult
    public func saveWeeklyReviewArtifact(filename: String, markdown: String) async -> Artifact? {
        guard let convID = activeConversationID ?? activeConversations.first?.id else { return nil }
        let taskID = "\(convID):weekly-\(UUID().uuidString.lowercased())"
        let store = ArtifactStore(root: container.supportDirectory)
        guard let artifact = try? store.write(
            conversationID: convID, taskID: taskID, executionID: "weekly",
            filename: filename, format: "md", content: markdown
        ) else {
            return nil
        }
        _ = try? await work.commit(ConversationMutations.recordArtifact(
            artifact, taskTitle: "周报：\(filename)", conversationID: convID, now: .now
        ))
        conversationsRevision &+= 1
        return artifact
    }

    /// Persist a structured JSON artifact (e.g., from "拍一拍整理" receipt capture)
    /// into the local ArtifactStore so it shows up in "我的 → 成果" and can be shared.
    @discardableResult
    public func saveArtifactJSON(filename: String, jsonContent: String) async -> Artifact? {
        let convID = activeConversationID ?? activeConversations.first?.id ?? "captures"
        let taskID = "\(convID):capture-\(UUID().uuidString.lowercased())"
        let store = ArtifactStore(root: container.supportDirectory)
        guard let artifact = try? store.write(
            conversationID: convID, taskID: taskID, executionID: "capture",
            filename: filename, format: "json", content: jsonContent
        ) else {
            return nil
        }
        _ = try? await work.commit(ConversationMutations.recordArtifact(
            artifact, taskTitle: "票据：\(filename)", conversationID: convID, now: .now
        ))
        conversationsRevision &+= 1
        return artifact
    }

    // MARK: - Auto-archive & digest (tools roadmap §2.1 / §2.3)

    /// Bumped after an archive pass so lists re-read `summary` / `tags`.
    public private(set) var archiveRevision = 0
    private var archiveRunning = false
    /// Document ids whose digest is being generated, so the UI can show a
    /// placeholder instead of "no summary".
    public private(set) var digestingDocuments: Set<String> = []

    /// Summarise every conversation with unsummarised messages. Fire-and-
    /// forget side pass; never throws.
    @discardableResult
    public func runAutoArchive() async -> ConversationArchiver.Report {
        guard !archiveRunning else { return ConversationArchiver.Report() }
        archiveRunning = true
        defer { archiveRunning = false }
        let archiver = ConversationArchiver(store: work, transport: makeTextTransport())
        let report = await archiver.runAll()
        if report.archived > 0 {
            await reloadConversations()
            archiveRevision &+= 1
        }
        return report
    }

    /// "Share → conclusion": generate and persist the digest for one
    /// imported document. Idempotent — a document that already has a
    /// summary is left alone unless `force`. `transport` is injectable so
    /// tests can script the reply without a provider.
    @discardableResult
    public func digestDocument(
        _ document: ImportedDocument, force: Bool = false,
        transport injected: (any TextCompletionTransport)? = nil
    ) async -> DocumentDigest.Output? {
        // Re-read the record: the caller may hold a stale copy from before
        // a digest landed (e.g. a second share drain in the same turn).
        let current = try? await work.read { (state: WorkState) in state.importedDocuments[document.id] }
        guard let current else { return nil }
        if !force, current.autoSummary != nil { return nil }
        guard !digestingDocuments.contains(document.id) else { return nil }
        guard let text = try? await container.text(of: current), !text.isEmpty else { return nil }
        let transport = injected ?? makeTextTransport()
        digestingDocuments.insert(document.id)
        defer { digestingDocuments.remove(document.id) }
        let outcome = await DocumentDigestService(transport: transport).generate(displayName: current.displayName, text: text)
        guard case .generated(let output) = outcome else { return nil }
        _ = try? await work.commit(ConversationMutations.setDocumentSummary(documentID: current.id, summary: output.text))
        await reloadConversations()
        if activeConversationID == current.conversationID { await reloadActive() }
        archiveRevision &+= 1
        return output
    }

    /// Digest every imported document that has no summary yet (e.g. the
    /// user configured a model after importing).
    public func digestPendingDocuments() async {
        let pending = (try? await work.read { state in
            state.importedDocuments.values.filter { $0.autoSummary == nil }
        }) ?? []
        for document in pending { await digestDocument(document) }
    }

    // MARK: - Global search (tools roadmap §2.3)

    /// Pure read across conversations, todos, notes, skills, documents, artifacts and memories.
    /// Uses SQLite FTS5 when backed by `SQLiteWorkStore`, falling back to
    /// in-memory `GlobalSearch` for tests.
    public func search(_ query: String) async -> [GlobalSearch.Hit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let memories = await self.memories.all()
        let allSkills = skillStore.listAll()
        if let sqlite = work as? SQLiteWorkStore,
           let ftsRows = try? await sqlite.searchFTS(trimmed, limit: 30) {
            var hits: [GlobalSearch.Hit] = ftsRows.compactMap { row in
                guard let kind = GlobalSearch.Kind(rawValue: row.kind) else { return nil }
                return GlobalSearch.Hit(
                    id: row.entityID, kind: kind, conversationID: row.conversationID,
                    title: row.title, snippet: row.snippet, date: row.date, tags: row.tags
                )
            }
            // Append matching memories, skills, and todos (not indexed in FTS5).
            var extraState = WorkState()
            if let allTodos = try? await work.read({ $0.todos }) {
                extraState.todos = allTodos
            }
            let extraHits = GlobalSearch().search(
                trimmed, in: extraState, memories: memories, skills: allSkills, limit: 20
            )
            hits.append(contentsOf: extraHits)
            return Array(hits.sorted { $0.date > $1.date }.prefix(30))
        }
        guard let state = try? await work.read({ $0 }) else { return [] }
        return GlobalSearch().search(trimmed, in: state, memories: memories, skills: allSkills)
    }

    public func storageStats() async -> WorkStorageStats? {
        guard let sqlite = work as? SQLiteWorkStore else { return nil }
        return try? await sqlite.storageStats()
    }

    public func rebuildSearchIndex() async -> Bool {
        guard let sqlite = work as? SQLiteWorkStore else { return true }
        return (try? await sqlite.rebuildFTS()) != nil
    }

    // MARK: - Memory projections

    public struct MemorySection: Sendable, Identifiable {
        public let id: String
        public let title: String
        public let items: [Memory]
        public init(id: String, title: String, items: [Memory]) {
            self.id = id
            self.title = title
            self.items = items
        }
    }

    public func residentCount() async -> Int {
        let all = await memories.all()
        return ContextSelector().select(query: "", from: all, now: .now).resident.count
    }

    public func memorySections(includeUnsent: Bool) async -> [MemorySection] {
        var all = await memories.all().filter { !$0.archived }
        if !includeUnsent { all = all.filter { $0.allowsModelSend } }
        let titles: [MemoryLayer: String] = [.profile: "画像", .state: "正在进行", .episode: "最近的事", .preference: "偏好"]
        var result: [MemorySection] = []
        let inbox = all.filter { $0.confidence == .pending }
        if !inbox.isEmpty { result.append(.init(id: "pending", title: "待确认", items: inbox)) }
        for layer in MemoryLayer.allCases {
            let items = all.filter { $0.layer == layer && $0.confidence != .pending }
            if !items.isEmpty { result.append(.init(id: layer.rawValue, title: titles[layer] ?? "", items: items)) }
        }
        return result
    }

    /// User-authored fact ("告诉助手一件事"). Always asserted; sensitive
    /// text is kept but starts with sending off.
    @discardableResult
    public func addProfileEntry(_ draft: ProfileEditor.Draft) async -> Result<Memory, ProfileEditor.Rejection> {
        if let rejection = ProfileEditor.validate(draft) { return .failure(rejection) }
        let existing = await memories.all()
        let outcome = ProfileEditor.memory(from: draft, existing: existing)
        guard await memories.apply(outcome) else { return .failure(.empty) }
        memoryRevision &+= 1
        switch outcome {
        case .inserted(let m): return .success(m)
        case .superseded(_, let new): return .success(new)
        case .conflictPending(let m): return .success(m)
        case .rejected: return .failure(.empty)
        }
    }

    @discardableResult
    public func editMemory(_ id: UUID, content: String) async -> Bool {
        guard await memories.edit(id: id, content: content) else { return false }
        memoryRevision &+= 1
        return true
    }

    @discardableResult
    public func setMemorySendable(_ id: UUID, _ allowed: Bool) async -> Bool {
        guard await memories.setAllowsModelSend(id: id, allowed) else { return false }
        memoryRevision &+= 1
        return true
    }

    @discardableResult
    public func setMemorySyncScope(_ id: UUID, _ scope: MemorySyncScope) async -> Bool {
        guard await memories.setSyncScope(id: id, scope) else { return false }
        memoryRevision &+= 1
        return true
    }

    /// Incrementally sync opted-in memories with the active paired Mac over Tailscale.
    public func syncMemoriesWithDesktop() async throws -> MemorySyncService.Report {
        guard let link = desktops.activeLink else { throw DesktopLinkError.notPaired }
        let cursorKey = "com.crabagent.ios.memory-sync-since." + (desktops.activeID?.uuidString ?? "default")
        let since = UserDefaults.standard.string(forKey: cursorKey)
        let report = try await MemorySyncService().sync(memories: memories, since: since) { req in
            try await link.syncMemories(req)
        }
        if !report.serverTime.isEmpty {
            UserDefaults.standard.set(report.serverTime, forKey: cursorKey)
        }
        memoryRevision &+= 1
        return report
    }

    /// Readable summary for the profile header: what the assistant currently
    /// believes about the user, confirmed entries only.
    public struct ProfileSummary: Sendable, Equatable {
        public var profile: [Memory]
        public var preferences: [Memory]
        public var ongoing: [Memory]
        public var pinnedLine: String?
    }

    public func profileSummary() async -> ProfileSummary {
        let all = await memories.all().filter { !$0.archived && $0.confidence == .asserted }
        let profile = all.filter { $0.layer == .profile }.sorted { ($0.pinned ? 0 : 1, -$0.revision) < ($1.pinned ? 0 : 1, -$1.revision) }
        let prefs = all.filter { $0.layer == .preference }.sorted { $0.validFrom > $1.validFrom }
        let ongoing = all.filter { $0.layer == .state && $0.isRecallable(now: .now) }.sorted { $0.validFrom > $1.validFrom }
        let pinned = profile.first { $0.pinned }
        return .init(profile: profile, preferences: prefs, ongoing: ongoing,
                     pinnedLine: pinned.map { "关于我：" + $0.content })
    }

    public func resolveMemory(_ id: UUID, keep: Bool) async -> Bool {
        let saved = if keep { await memories.confirm(id: id, now: .now) } else { await memories.delete(id: id) }
        if saved { memoryRevision &+= 1 }
        return saved
    }

    // MARK: - Documents

    /// Import into the active conversation. The record is persisted so the
    /// document list survives a restart.
    public func importDocument(from url: URL) async throws -> ImportedDocument {
        guard let conversationID = activeConversationID else { throw ContainerError.noActiveConversation }
        let doc = try await container.importDocument(from: url, conversationID: conversationID)
        do { _ = try await work.commit(ConversationMutations.attachDocument(doc)) }
        catch { container.removeImported(relativePaths: [doc.relativePath]); throw error }
        await reloadConversations()
        if activeConversationID == conversationID { await reloadActive() }
        return doc
    }

    /// "Read this link": turn a fetched page into a text document bound to
    /// the active conversation, so the digest and the document tools treat
    /// it exactly like a shared file. Returns nil when there is no active
    /// conversation or the write fails.
    @discardableResult
    public func importWebPage(_ page: WebPage) async throws -> ImportedDocument {
        guard let conversationID = activeConversationID else { throw ContainerError.noActiveConversation }
        let doc = try await container.importWebPage(page, conversationID: conversationID)
        do { _ = try await work.commit(ConversationMutations.attachDocument(doc)) }
        catch { container.removeImported(relativePaths: [doc.relativePath]); throw error }
        await reloadConversations()
        if activeConversationID == conversationID { await reloadActive() }
        return doc
    }

    /// A staged share becomes one atomically bound, independent conversation.
    /// Its inbox ID survives a crash between database commit and inbox removal.
    @discardableResult
    public func importShare(id: UUID, from url: URL, displayName: String) async throws -> ImportedDocument? {
        guard !isRunning, !isImportingShare else { throw ContainerError.busy }
        guard shareStorageAvailable else { throw ContainerError.storageUnavailable }
        isImportingShare = true
        defer { isImportingShare = false }
        let conversationID = "share-" + id.uuidString.lowercased()
        if try await work.read({ $0.conversations[conversationID] != nil }) { return nil }
        let doc = try await container.importDocument(
            from: url, conversationID: conversationID, id: id.uuidString.lowercased(), displayName: displayName
        )
        do {
            let title = "分享：" + displayName
            let now = Date.now
            _ = try await work.commit(WorkMutation(type: "conversation.share_imported") { state in
                _ = try ConversationMutations.create(id: conversationID, title: title, now: now).apply(&state)
                return try ConversationMutations.attachDocument(doc).apply(&state)
            })
        } catch {
            container.removeImported(relativePaths: [doc.relativePath])
            throw error
        }
        await reloadConversations()
        await loadActive(conversationID)
        return doc
    }

    /// Multi-item share import (e.g. several screenshots or documents shared
    /// together): creates one conversation and binds every file atomically.
    @discardableResult
    public func importShareBatch(
        id: UUID,
        title: String,
        items: [(url: URL, displayName: String)]
    ) async throws -> [ImportedDocument] {
        guard !items.isEmpty else { return [] }
        if items.count == 1, let only = items.first {
            if let doc = try await importShare(id: id, from: only.url, displayName: only.displayName) {
                return [doc]
            }
            return []
        }
        guard !isRunning, !isImportingShare else { throw ContainerError.busy }
        guard shareStorageAvailable else { throw ContainerError.storageUnavailable }
        isImportingShare = true
        defer { isImportingShare = false }
        let conversationID = "share-" + id.uuidString.lowercased()
        if try await work.read({ $0.conversations[conversationID] != nil }) { return [] }

        var imported: [ImportedDocument] = []
        do {
            for (idx, item) in items.enumerated() {
                let docID = "\(id.uuidString.lowercased())-\(idx)"
                let doc = try await container.importDocument(
                    from: item.url, conversationID: conversationID, id: docID, displayName: item.displayName
                )
                imported.append(doc)
            }
            let convTitle = "分享：" + title
            let now = Date.now
            let docsToCommit = imported
            _ = try await work.commit(WorkMutation(type: "conversation.share_batch_imported") { state in
                _ = try ConversationMutations.create(id: conversationID, title: convTitle, now: now).apply(&state)
                for doc in docsToCommit {
                    _ = try ConversationMutations.attachDocument(doc).apply(&state)
                }
                return docsToCommit.count
            })
        } catch {
            container.removeImported(relativePaths: imported.map(\.relativePath))
            throw error
        }
        await reloadConversations()
        await loadActive(conversationID)
        return imported
    }

    /// Shared web link import: fetches the webpage (falling back to desktop
    /// fetch if reachable, or a plain URL note if offline) into one dedicated
    /// conversation so "Share → conclusion" runs automatically.
    @discardableResult
    public func importSharedURL(id: UUID, url: URL, fallbackTitle: String? = nil) async throws -> ImportedDocument? {
        guard !isRunning, !isImportingShare else { throw ContainerError.busy }
        guard shareStorageAvailable else { throw ContainerError.storageUnavailable }
        isImportingShare = true
        defer { isImportingShare = false }
        let conversationID = "share-" + id.uuidString.lowercased()
        if try await work.read({ $0.conversations[conversationID] != nil }) { return nil }

        let page: WebPage
        if let fetched = try? await WebPageFetcher().fetch(url) {
            page = fetched
        } else if let link = desktops.activeLink, case .reachable = link.reachability,
                  let desktopFetched = try? await link.webFetch(url: url) {
            page = desktopFetched
        } else {
            let label = fallbackTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            let safeTitle = (label?.isEmpty == false) ? label! : (url.host ?? "分享链接")
            page = WebPage(title: safeTitle, text: "未能直接抓取网页正文，原始链接：\(url.absoluteString)", url: url.absoluteString)
        }

        let doc = try await container.importWebPage(page, conversationID: conversationID)
        do {
            let title = "分享：" + (page.title.isEmpty ? (url.host ?? "网页") : String(page.title.prefix(40)))
            let now = Date.now
            _ = try await work.commit(WorkMutation(type: "conversation.share_url_imported") { state in
                _ = try ConversationMutations.create(id: conversationID, title: title, now: now).apply(&state)
                return try ConversationMutations.attachDocument(doc).apply(&state)
            })
        } catch {
            container.removeImported(relativePaths: [doc.relativePath])
            throw error
        }
        await reloadConversations()
        await loadActive(conversationID)
        return doc
    }

    /// Remember which desktop session a phone conversation uses.
    public func bindDesktopSession(conversationID: String, sessionID: String) {
        desktopSessions[conversationID] = sessionID
        if let data = try? JSONEncoder().encode(desktopSessions) {
            UserDefaults.standard.set(data, forKey: desktopSessionsKey)
        }
    }

    public func desktopSession(for conversationID: String) -> String? {
        desktopSessions[conversationID]
    }

    // MARK: - Provider helpers

    /// Revision-tracked list of all configured providers for SwiftUI views.
    public var allProviders: [ProviderInstance] {
        _ = providerRevision
        return providers.all
    }

    /// Revision-tracked default provider for SwiftUI views.
    public var defaultProvider: ProviderInstance? {
        _ = providerRevision
        return providers.defaultInstance
    }

    public func configuredProvider() -> (instance: ProviderInstance, entry: ProviderCatalog.Entry)? {
        guard let instance = providers.defaultInstance, let entry = catalog.entry(instance.catalogType) else { return nil }
        return (instance, entry)
    }

    public var providerLabel: String {
        // Touch the revision so SwiftUI re-evaluates this when the store changes.
        _ = providerRevision
        guard let (instance, entry) = configuredProvider() else { return "未配置模型" }
        let credential = providers.hasSecret(instance) ? "" : " · 需要填 Key"
        let channel = entry.billing == .subscription ? "订阅" : "按量"
        return "\(entry.displayName) · \(instance.defaultModel) · \(channel)\(credential)"
    }

    /// Provider display name from the catalog ("OpenCode Go"); falls back
    /// to the instance name, then to a placeholder.
    public var providerName: String {
        _ = providerRevision
        guard let (instance, entry) = configuredProvider() else { return "未配置模型" }
        return entry.displayName.isEmpty ? instance.displayName : entry.displayName
    }

    /// Model id only — what the request will actually be sent to.
    public var providerShortLabel: String {
        _ = providerRevision
        guard let (instance, _) = configuredProvider() else { return "去设置里选一个" }
        return instance.defaultModel
    }

    /// Whether the configured provider has a usable secret. Shown as a
    /// warning tint on the nav-bar label, not as extra text.
    public var providerNeedsKey: Bool {
        _ = providerRevision
        guard let (instance, _) = configuredProvider() else { return false }
        return !providers.hasSecret(instance)
    }
}

/// Files on disk. Keeps absolute paths out of the model's view. Text
/// extraction results are cached behind an actor so async callers never
/// touch a lock directly.
public final class AppContainer: @unchecked Sendable, DocumentSource {
    public let supportDirectory: URL
    public let importsDirectory: URL
    public let artifactsDirectory: URL
    public let workStoreURL: URL
    public let imageAttachments: ImageAttachmentStore
    private let cache = TextCache()

    private actor TextCache {
        var texts: [String: String] = [:]
        func get(_ id: String) -> String? { texts[id] }
        func set(_ id: String, _ text: String) { texts[id] = text }
        func remove(_ id: String) { texts[id] = nil }
    }

    /// iOS: protect at rest whenever the device is locked. macOS: the
    /// `.completeFileProtection` class is unavailable, so plain atomic.
    private static var writeOptions: Data.WritingOptions {
        #if os(iOS)
        [.atomic, .completeFileProtection]
        #else
        [.atomic]
        #endif
    }

    public init(root: URL? = nil) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CrabAgent", isDirectory: true)
        supportDirectory = base
        importsDirectory = base.appendingPathComponent("Imports", isDirectory: true)
        artifactsDirectory = base.appendingPathComponent("Artifacts", isDirectory: true)
        workStoreURL = base.appendingPathComponent("work.sqlite")
        imageAttachments = ImageAttachmentStore(root: base)
        for dir in [base, importsDirectory, artifactsDirectory] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    /// Copies the picked file into the container (releasing security-scoped
    /// access right after), extracts text, returns the record.
    public func importDocument(from url: URL, conversationID: String) async throws -> ImportedDocument {
        try await importDocument(from: url, conversationID: conversationID, id: UUID().uuidString.lowercased(), displayName: nil)
    }

    fileprivate func importDocument(
        from url: URL, conversationID: String, id: String, displayName: String?
    ) async throws -> ImportedDocument {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let limit = 20 * 1024 * 1024
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw ContainerError.tooLarge }
        let ext = url.pathExtension.isEmpty ? "txt" : url.pathExtension.lowercased()
        let dest = importsDirectory.appendingPathComponent("\(id).\(ext)")
        try data.write(to: dest, options: Self.writeOptions)
        let text: String
        do {
            text = try await DocumentTextExtractor.extract(from: dest)
            if ext == "image" || ext == "pdf" {
                try Data(text.utf8).write(to: dest.appendingPathExtension("ocr"), options: Self.writeOptions)
            }
        } catch {
            try? FileManager.default.removeItem(at: dest)
            throw error
        }
        await cache.set(id, text)
        return ImportedDocument(
            id: id, conversationID: conversationID, displayName: displayName ?? url.lastPathComponent,
            relativePath: "Imports/\(id).\(ext)", textDigest: Digest.sha256Hex(text), byteCount: data.count, importedAt: Date()
        )
    }

    /// Write a fetched page as `Imports/<id>.txt`. The URL is kept on the
    /// first line so the model and the user can see where it came from.
    fileprivate func importWebPage(_ page: WebPage, conversationID: String) async throws -> ImportedDocument {
        let id = UUID().uuidString.lowercased()
        let dest = importsDirectory.appendingPathComponent("\(id).txt")
        let body = "来源：\(page.url)\n\n\(page.text)"
        try Data(body.utf8).write(to: dest, options: Self.writeOptions)
        await cache.set(id, body)
        let safeTitle = page.title.replacingOccurrences(of: "/", with: "／").replacingOccurrences(of: ":", with: "：")
        return ImportedDocument(
            id: id, conversationID: conversationID,
            displayName: (safeTitle.isEmpty ? "网页" : String(safeTitle.prefix(60))) + ".txt",
            relativePath: "Imports/\(id).txt", textDigest: Digest.sha256Hex(body),
            byteCount: body.utf8.count, importedAt: Date()
        )
    }

    /// Delete imported copies by container-relative path. Only paths under
    /// `Imports/` are honoured so a corrupted record can never make this
    /// delete arbitrary files.
    public func removeImported(relativePaths: [String]) {
        for relative in relativePaths {
            let parts = relative.split(separator: "/").map(String.init)
            guard parts.first == "Imports", !parts.contains("..") else { continue }
            let url = supportDirectory.appendingPathComponent(relative)
            let id = url.deletingPathExtension().lastPathComponent
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.appendingPathExtension("ocr"))
            _Concurrency.Task { await cache.remove(id) }
        }
    }

    public func invalidateCache(documentID: String) async {
        await cache.remove(documentID)
    }

    public func text(of document: ImportedDocument) async throws -> String {
        if let cached = await cache.get(document.id) { return cached }
        let url = supportDirectory.appendingPathComponent(document.relativePath)
        let text: String
        if let stored = try? String(contentsOf: url.appendingPathExtension("ocr"), encoding: .utf8) {
            text = stored
        } else {
            text = try await DocumentTextExtractor.extract(from: url)
        }
        await cache.set(document.id, text)
        return text
    }
}

public enum ContainerError: Error, Equatable {
    case tooLarge
    case unsupportedType(String)
    case extractionFailed
    case noActiveConversation
    case busy
    case storageUnavailable
}
