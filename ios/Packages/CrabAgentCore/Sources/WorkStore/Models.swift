import Foundation

/// Task business status. Mirrors `core/task/status.py` on desktop; the two
/// lists must stay aligned (see contracts/ README).
public enum TaskStatus: String, Codable, Sendable, CaseIterable {
    case pending
    case inProgress = "in_progress"
    case waitingUser = "waiting_user"
    case done
    case partial
    case failed
    case cancelled

    public var isOpen: Bool { Self.openRaw.contains(rawValue) }
    public var isActive: Bool { Self.activeRaw.contains(rawValue) }
    public var isUserActionable: Bool { Self.userActionableRaw.contains(rawValue) }
    public var isClosed: Bool { Self.closedRaw.contains(rawValue) }

    public static let openRaw: Set<String> = ["pending", "in_progress", "waiting_user", "partial", "failed"]
    public static let activeRaw: Set<String> = ["in_progress", "waiting_user"]
    public static let userActionableRaw: Set<String> = ["waiting_user", "partial", "failed"]
    public static let closedRaw: Set<String> = ["done", "cancelled"]
}

/// Execution status of a single run. Kept separate from TaskStatus: a run
/// being interrupted is not a task business state.
public enum RunStatus: String, Codable, Sendable {
    case running
    case completed
    case failed
    case cancelled
    case interrupted
}

/// Recovery checkpoints. Every transition is persisted in the same SQLite
/// transaction as the domain state it guards (design §6).
public enum Checkpoint: String, Codable, Sendable {
    case beforeModel = "before_model"
    case afterModel = "after_model"
    case beforeTool = "before_tool"
    case afterTool = "after_tool"
    case finished
}

public enum InvocationStatus: String, Codable, Sendable {
    case prepared
    case running
    case succeeded
    case failed
    /// Outcome unknown (crash between side effect and commit). Never auto-retried.
    case unknown
}

public enum RequestKind: String, Codable, Sendable {
    case approval
    case choice
    case input
}

public struct TaskRequest: Codable, Sendable, Equatable {
    public let id: String
    public let taskID: String
    public let runID: String?
    public let kind: RequestKind
    /// Canonical digest of the action being approved. Any parameter change
    /// invalidates the request (design §5).
    public let actionDigest: String
    public let summary: String
    public let expiresAt: Date
    public var decidedAt: Date?
    public var decision: Bool?

    public init(
        id: String, taskID: String, runID: String?, kind: RequestKind,
        actionDigest: String, summary: String, expiresAt: Date,
        decidedAt: Date? = nil, decision: Bool? = nil
    ) {
        self.id = id
        self.taskID = taskID
        self.runID = runID
        self.kind = kind
        self.actionDigest = actionDigest
        self.summary = summary
        self.expiresAt = expiresAt
        self.decidedAt = decidedAt
        self.decision = decision
    }

    public func isPending(now: Date) -> Bool {
        decision == nil && expiresAt > now
    }
}

public struct Task: Codable, Sendable, Equatable {
    public let id: String
    public var title: String
    public var status: TaskStatus
    public var activeRunID: String?
    public var resultSummary: String
    public var hasUsableResult: Bool
    public var updatedAt: Date
    /// Conversation this task was started in (nil for tasks created before
    /// P2 or by callers without a conversation). Used only for ownership
    /// checks such as "cannot delete a conversation with a running task".
    public var conversationID: String?

    public init(
        id: String, title: String, status: TaskStatus = .pending,
        activeRunID: String? = nil, resultSummary: String = "",
        hasUsableResult: Bool = false, updatedAt: Date, conversationID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.activeRunID = activeRunID
        self.resultSummary = resultSummary
        self.hasUsableResult = hasUsableResult
        self.updatedAt = updatedAt
        self.conversationID = conversationID
    }
}

public struct Run: Codable, Sendable, Equatable {
    public let id: String
    public let taskID: String?
    public var status: RunStatus
    public var phase: String
    /// Monotonic per task. Late events from an older generation are dropped.
    public var generation: Int
    public var checkpoint: Checkpoint
    public var providerSnapshot: ProviderSnapshot?
    public var previousRunID: String?
    public var errorCategory: String?

    public init(
        id: String, taskID: String?, status: RunStatus, phase: String = "",
        generation: Int, checkpoint: Checkpoint = .beforeModel,
        providerSnapshot: ProviderSnapshot? = nil, previousRunID: String? = nil,
        errorCategory: String? = nil
    ) {
        self.id = id
        self.taskID = taskID
        self.status = status
        self.phase = phase
        self.generation = generation
        self.checkpoint = checkpoint
        self.providerSnapshot = providerSnapshot
        self.previousRunID = previousRunID
        self.errorCategory = errorCategory
    }
}

/// Immutable snapshot of what a run was configured with when it started.
/// Editing a provider never rewrites a running run (design §2).
public struct ProviderSnapshot: Codable, Sendable, Equatable {
    public let instanceID: String
    public let revision: Int
    public let modelID: String
    public let authChannel: String
    public let billingChannel: String

    public init(instanceID: String, revision: Int, modelID: String, authChannel: String, billingChannel: String) {
        self.instanceID = instanceID
        self.revision = revision
        self.modelID = modelID
        self.authChannel = authChannel
        self.billingChannel = billingChannel
    }
}

public struct ToolInvocation: Codable, Sendable, Equatable {
    /// Stable across retries and resumed runs: `(run lineage, turn, call)`.
    public let executionID: String
    public let runID: String
    public let turnID: String
    public let callID: String
    public let name: String
    public let argumentsJSON: String
    public let argumentsDigest: String
    public var status: InvocationStatus
    public let approvalID: String?
    public var receiptJSON: String?

    public init(
        executionID: String, runID: String, turnID: String, callID: String,
        name: String, argumentsJSON: String, argumentsDigest: String,
        status: InvocationStatus = .prepared, approvalID: String? = nil,
        receiptJSON: String? = nil
    ) {
        self.executionID = executionID
        self.runID = runID
        self.turnID = turnID
        self.callID = callID
        self.name = name
        self.argumentsJSON = argumentsJSON
        self.argumentsDigest = argumentsDigest
        self.status = status
        self.approvalID = approvalID
        self.receiptJSON = receiptJSON
    }
}

public struct Artifact: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let taskID: String
    public let executionID: String
    /// App-container-relative. Absolute paths never reach the model.
    public let relativePath: String
    public let contentDigest: String
    public let format: String
    public let version: Int
    public let byteCount: Int

    public init(
        id: String, taskID: String, executionID: String, relativePath: String,
        contentDigest: String, format: String, version: Int, byteCount: Int
    ) {
        self.id = id
        self.taskID = taskID
        self.executionID = executionID
        self.relativePath = relativePath
        self.contentDigest = contentDigest
        self.format = format
        self.version = version
        self.byteCount = byteCount
    }
}

public enum CheckState: String, Codable, Sendable {
    case pending
    case passed
    case failed
}

public struct Check: Codable, Sendable, Equatable {
    public let id: String
    public let taskID: String
    public let artifactVersion: Int
    public let required: Bool
    public var state: CheckState
    public let evidence: String

    public init(id: String, taskID: String, artifactVersion: Int, required: Bool, state: CheckState, evidence: String) {
        self.id = id
        self.taskID = taskID
        self.artifactVersion = artifactVersion
        self.required = required
        self.state = state
        self.evidence = evidence
    }
}

// MARK: - Todos

/// A personal to-do (tools roadmap §2.2 / §3.1). Lighter than a desktop
/// `Task`: no runs, no approvals — just something the user wants done.
/// A todo linked to a conversation is what the UI calls a "跟进".
public struct Todo: Codable, Sendable, Equatable, Identifiable {
    public enum Priority: String, Codable, Sendable, CaseIterable {
        case low, normal, high
    }

    public enum Source: String, Codable, Sendable {
        /// Typed by the user on Today / in the list.
        case manual
        /// Extracted from a voice note.
        case voice
        /// Extracted from a chat turn ("顺手记一笔").
        case chat
        /// Migrated from `Conversation.followUp`.
        case followUp
    }

    public let id: String
    public var title: String
    public var notes: String
    public var dueAt: Date?
    public var priority: Priority
    public var done: Bool
    public var conversationID: String?
    public var source: Source
    public let createdAt: Date
    public var completedAt: Date?

    public init(
        id: String = "todo-\(UUID().uuidString.lowercased())", title: String, notes: String = "",
        dueAt: Date? = nil, priority: Priority = .normal, done: Bool = false,
        conversationID: String? = nil, source: Source = .manual,
        createdAt: Date = Date(), completedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.dueAt = dueAt
        self.priority = priority
        self.done = done
        self.conversationID = conversationID
        self.source = source
        self.createdAt = createdAt
        self.completedAt = completedAt
    }

    public var isOpen: Bool { !done }
    public var isFollowUp: Bool { !done && conversationID != nil }
}

// MARK: - Notes (Phase 3.1)

/// First-class personal note produced from voice notes, chat capture, web
/// articles, photos, or manual entry. Replaces the temporary `importWebPage`
/// workaround in `VoiceNoteSheet`.
public struct Note: Codable, Sendable, Equatable, Identifiable {
    public enum Source: String, Codable, Sendable {
        case voice, chat, web, photo, manual
    }

    public let id: String
    public var title: String
    public var body: String
    public var tags: [String]
    public var people: [String]
    public var openQuestions: [String]
    public var source: Source
    public var conversationID: String?
    public var sourceURL: String?
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = "note-\(UUID().uuidString.lowercased())",
        title: String, body: String, tags: [String] = [], people: [String] = [],
        openQuestions: [String] = [], source: Source = .manual,
        conversationID: String? = nil, sourceURL: String? = nil,
        createdAt: Date = Date(), updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.tags = tags
        self.people = people
        self.openQuestions = openQuestions
        self.source = source
        self.conversationID = conversationID
        self.sourceURL = sourceURL
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - Conversations
//
// A conversation is a first-class entity (roadmap §2.2): it owns a
// transcript, a set of imported documents and the artifacts produced in
// it. Tasks/runs reference a conversation through `taskID` only; the
// conversation itself carries no execution state so deleting one never
// strands a running task (the UI refuses to delete a conversation with an
// active run).

/// A document the user explicitly imported into a conversation. Lives in
/// the app container under `Imports/`; the model only ever sees `id`,
/// never a path (design §4.2). Persisted so the document list survives a
/// restart; the file itself is managed by the platform container.
public struct ImportedDocument: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let conversationID: String
    public let displayName: String
    /// App-container-relative.
    public let relativePath: String
    public let textDigest: String
    public let byteCount: Int
    public let importedAt: Date
    /// "Share → conclusion" (tools roadmap §2.1): a few lines the model
    /// produced when the document was imported, so the user opens the app
    /// to an answer instead of a file name. Optional so documents imported
    /// before this field existed decode without migration.
    public var autoSummary: String?

    public init(
        id: String, conversationID: String, displayName: String, relativePath: String,
        textDigest: String, byteCount: Int, importedAt: Date, autoSummary: String? = nil
    ) {
        self.id = id
        self.conversationID = conversationID
        self.displayName = displayName
        self.relativePath = relativePath
        self.textDigest = textDigest
        self.byteCount = byteCount
        self.importedAt = importedAt
        self.autoSummary = autoSummary
    }

    private enum CodingKeys: String, CodingKey {
        case id, conversationID, displayName, relativePath, textDigest, byteCount, importedAt, autoSummary
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        conversationID = try c.decode(String.self, forKey: .conversationID)
        displayName = try c.decode(String.self, forKey: .displayName)
        relativePath = try c.decode(String.self, forKey: .relativePath)
        textDigest = try c.decode(String.self, forKey: .textDigest)
        byteCount = try c.decode(Int.self, forKey: .byteCount)
        importedAt = try c.decode(Date.self, forKey: .importedAt)
        autoSummary = try c.decodeIfPresent(String.self, forKey: .autoSummary)
    }
}

public struct Conversation: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var title: String
    /// Message sequence number of the last message; drives ordering.
    public var lastMessageSeq: UInt64
    public var lastActiveAt: Date
    public var archived: Bool
    /// Document ids imported into this conversation (not the files).
    public var documentIDs: [String]
    public var memoryExtractionCursor: UInt64
    /// Optional so conversation rows from P2 decode without migration.
    public var followUp: Bool? = nil
    public var createdAt: Date
    /// Auto-archive (tools roadmap §2.3): one-line summary and ≤ 5 tags the
    /// model produced from the transcript. Used by the list and by global
    /// search; never sent back as chat history.
    public var summary: String?
    public var tags: [String]
    /// Messages with `seq > archiveCursor` have not been summarised yet.
    /// Separate from `memoryExtractionCursor` on purpose: the two passes
    /// send different prompts and must not advance each other.
    public var archiveCursor: UInt64
    /// Context compression (upgrade design Phase 1.4): summary of older turns
    /// up through `compressedUpToSeq` when a conversation approaches the
    /// model's context budget.
    public var compressedSummary: String?
    public var compressedUpToSeq: UInt64
    /// Whether the post-conversation "顺手记一笔" capture banner was offered/dismissed.
    public var captureOffered: Bool

    public init(
        id: String = "conv-\(UUID().uuidString.lowercased())", title: String,
        lastMessageSeq: UInt64 = 0, lastActiveAt: Date, archived: Bool = false,
        documentIDs: [String] = [], memoryExtractionCursor: UInt64 = 0, createdAt: Date,
        summary: String? = nil, tags: [String] = [], archiveCursor: UInt64 = 0,
        compressedSummary: String? = nil, compressedUpToSeq: UInt64 = 0,
        captureOffered: Bool = false
    ) {
        self.id = id
        self.title = title
        self.lastMessageSeq = lastMessageSeq
        self.lastActiveAt = lastActiveAt
        self.archived = archived
        self.documentIDs = documentIDs
        self.memoryExtractionCursor = memoryExtractionCursor
        self.createdAt = createdAt
        self.summary = summary
        self.tags = tags
        self.archiveCursor = archiveCursor
        self.compressedSummary = compressedSummary
        self.compressedUpToSeq = compressedUpToSeq
        self.captureOffered = captureOffered
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, lastMessageSeq, lastActiveAt, archived, documentIDs
        case memoryExtractionCursor, followUp, createdAt, summary, tags, archiveCursor
        case compressedSummary, compressedUpToSeq, captureOffered
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        lastMessageSeq = try c.decode(UInt64.self, forKey: .lastMessageSeq)
        lastActiveAt = try c.decode(Date.self, forKey: .lastActiveAt)
        archived = try c.decode(Bool.self, forKey: .archived)
        documentIDs = try c.decode([String].self, forKey: .documentIDs)
        memoryExtractionCursor = try c.decode(UInt64.self, forKey: .memoryExtractionCursor)
        followUp = try c.decodeIfPresent(Bool.self, forKey: .followUp)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        archiveCursor = try c.decodeIfPresent(UInt64.self, forKey: .archiveCursor) ?? 0
        compressedSummary = try c.decodeIfPresent(String.self, forKey: .compressedSummary)
        compressedUpToSeq = try c.decodeIfPresent(UInt64.self, forKey: .compressedUpToSeq) ?? 0
        captureOffered = try c.decodeIfPresent(Bool.self, forKey: .captureOffered) ?? false
    }
}

/// Safe summary of one tool execution attached to an assistant turn for
/// visual rendering in the transcript. Never carries container paths.
public struct ToolTrace: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let summary: String
    public let ok: Bool
    public let outputPreview: String
    public let durationMs: Int?
    /// Transient flag set while a tool is actively executing in a live stream.
    public var running: Bool

    public init(
        id: String, name: String, summary: String, ok: Bool,
        outputPreview: String = "", durationMs: Int? = nil, running: Bool = false
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.ok = ok
        self.outputPreview = outputPreview
        self.durationMs = durationMs
        self.running = running
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, summary, ok, outputPreview, durationMs
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        summary = try c.decode(String.self, forKey: .summary)
        ok = try c.decode(Bool.self, forKey: .ok)
        outputPreview = try c.decodeIfPresent(String.self, forKey: .outputPreview) ?? ""
        durationMs = try c.decodeIfPresent(Int.self, forKey: .durationMs)
        running = false
    }
}

/// One chronological step inside an assistant turn (thinking block, intermediate
/// assistant remark emitted before a tool call, or a tool invocation).
public enum AssistantStep: Codable, Sendable, Equatable, Identifiable {
    case reasoning(id: String, text: String)
    case tool(ToolTrace)
    case note(id: String, text: String)

    public var id: String {
        switch self {
        case .reasoning(let id, _): return id
        case .tool(let trace): return trace.id
        case .note(let id, _): return id
        }
    }
}

/// Multimodal attachment stored inside the app container under `Attachments/`.
public struct MessageAttachment: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable { case image }

    public let id: String
    public let kind: Kind
    public let relativePath: String
    public let mimeType: String
    public let width: Int
    public let height: Int
    public let byteCount: Int

    public init(
        id: String = "att-\(UUID().uuidString.lowercased())", kind: Kind = .image,
        relativePath: String, mimeType: String = "image/jpeg",
        width: Int, height: Int, byteCount: Int
    ) {
        self.id = id
        self.kind = kind
        self.relativePath = relativePath
        self.mimeType = mimeType
        self.width = width
        self.height = height
        self.byteCount = byteCount
    }
}

/// Aggregated local token usage per (day, provider, model).
public struct UsageRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(dateKey)|\(providerType)|\(modelID)" }
    public let dateKey: String
    public let providerType: String
    public let modelID: String
    public var inputTokens: Int
    public var outputTokens: Int
    public var reasoningTokens: Int
    public var requestCount: Int
    public var updatedAt: Date

    public init(
        dateKey: String, providerType: String, modelID: String,
        inputTokens: Int, outputTokens: Int, reasoningTokens: Int = 0,
        requestCount: Int = 1, updatedAt: Date = Date()
    ) {
        self.dateKey = dateKey
        self.providerType = providerType
        self.modelID = modelID
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.reasoningTokens = reasoningTokens
        self.requestCount = requestCount
        self.updatedAt = updatedAt
    }

    public var totalTokens: Int { inputTokens + outputTokens }
}

/// Persisted transcript entry. Storage-shaped on purpose: the agent loop
/// rebuilds `RunCoordinator.Message` from these, and the stored form never
/// carries anything the loop does not need on resume. `seq` is per
/// conversation and monotonic.
public struct ConversationMessage: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(conversationID)#\(seq)" }
    public let conversationID: String
    public let seq: UInt64
    public let role: Role
    public let content: String
    /// Tool-call ids the assistant message carried, so the following tool
    /// messages can be matched back on replay.
    public let toolCallIDs: [String]
    public let toolCallID: String?
    public let toolName: String?
    public let createdAt: Date
    /// Optional reasoning trace captured for assistant replies (Phase 1.2).
    public var reasoning: String?
    /// Visual summaries of tool executions performed during this assistant turn.
    public var toolTraces: [ToolTrace]
    /// Ordered timeline of reasoning blocks, intermediate notes, and tool calls.
    public var steps: [AssistantStep]
    /// Multimodal attachments sent on this user turn (Phase 1.3).
    public var attachments: [MessageAttachment]

    public enum Role: String, Codable, Sendable {
        case user, assistant, tool, system
    }

    public init(
        conversationID: String, seq: UInt64, role: Role, content: String,
        toolCallIDs: [String] = [], toolCallID: String? = nil, toolName: String? = nil,
        createdAt: Date = Date(), reasoning: String? = nil,
        toolTraces: [ToolTrace] = [], steps: [AssistantStep] = [], attachments: [MessageAttachment] = []
    ) {
        self.conversationID = conversationID
        self.seq = seq
        self.role = role
        self.content = content
        self.toolCallIDs = toolCallIDs
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.createdAt = createdAt
        self.reasoning = reasoning
        self.toolTraces = toolTraces
        self.steps = steps
        self.attachments = attachments
    }

    private enum CodingKeys: String, CodingKey {
        case conversationID, seq, role, content, toolCallIDs, toolCallID, toolName, createdAt
        case reasoning, toolTraces, steps, attachments
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        conversationID = try c.decode(String.self, forKey: .conversationID)
        seq = try c.decode(UInt64.self, forKey: .seq)
        role = try c.decode(Role.self, forKey: .role)
        content = try c.decode(String.self, forKey: .content)
        toolCallIDs = try c.decodeIfPresent([String].self, forKey: .toolCallIDs) ?? []
        toolCallID = try c.decodeIfPresent(String.self, forKey: .toolCallID)
        toolName = try c.decodeIfPresent(String.self, forKey: .toolName)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        reasoning = try c.decodeIfPresent(String.self, forKey: .reasoning)
        toolTraces = try c.decodeIfPresent([ToolTrace].self, forKey: .toolTraces) ?? []
        steps = try c.decodeIfPresent([AssistantStep].self, forKey: .steps) ?? []
        attachments = try c.decodeIfPresent([MessageAttachment].self, forKey: .attachments) ?? []
    }
}
