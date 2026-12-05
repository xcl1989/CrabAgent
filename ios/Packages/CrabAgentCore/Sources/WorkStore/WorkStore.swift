import Foundation

/// Errors surfaced by the store. All are recoverable by the caller; none
/// carry user content so they are safe to log.
public enum WorkStoreError: Error, Equatable, Sendable {
    case taskNotFound(String)
    case runNotFound(String)
    case invocationNotFound(String)
    case requestNotFound(String)
    case requestExpired(String)
    case requestAlreadyDecided(String)
    case requestRejected
    case digestMismatch
    case activeRunExists(String)
    case staleGeneration(expected: Int, got: Int)
    case invalidTransition(String)
    case notClaimable(InvocationStatus)
    case artifactQuarantined(String)
    case conversationNotFound(String)
}

/// A decision to apply atomically. Implementations must persist the whole
/// mutation in one transaction, together with its work event.
public struct WorkMutation<T: Sendable>: Sendable {
    public let type: String
    public let apply: @Sendable (inout WorkState) throws -> T

    public init(type: String, apply: @escaping @Sendable (inout WorkState) throws -> T) {
        self.type = type
        self.apply = apply
    }
}

/// Projection used by the domain logic. `InMemoryWorkStore` keeps one
/// instance; `SQLiteWorkStore` persists it as a single JSON document per
/// commit so both implementations share one set of semantics.
public struct WorkState: Sendable, Codable {
    public var tasks: [String: Task] = [:]
    public var runs: [String: Run] = [:]
    public var invocations: [String: ToolInvocation] = [:]
    public var requests: [String: TaskRequest] = [:]
    public var artifacts: [String: Artifact] = [:]
    public var checks: [String: Check] = [:]
    public var artifactVersions: [String: Int] = [:]
    public var eventSeq: UInt64 = 0
    public var consumedApprovals: Set<String> = []
    public var resumedFrom: [String: String] = [:]
    // Conversations (roadmap §2.2). Keyed by conversation id; messages are
    // kept per conversation in seq order. Both decode as empty on databases
    // written before P2 (Swift's synthesized Codable falls back to an empty
    // container for missing Array/Dictionary fields).
    public var conversations: [String: Conversation] = [:]
    public var messages: [String: [ConversationMessage]] = [:]
    /// Monotonic per-conversation message sequence; one above the highest
    /// stored seq so a restart never reuses a number.
    public var messageSeq: [String: UInt64] = [:]
    /// Imported-document records by id. The conversation's `documentIDs`
    /// says which are bound where; this table holds the metadata.
    public var importedDocuments: [String: ImportedDocument] = [:]
    /// Personal to-dos (tools roadmap §3.1). Keyed by id.
    public var todos: [String: Todo] = [:]
    /// Personal notes (upgrade design Phase 3.1). Keyed by id.
    public var notes: [String: Note] = [:]
    /// Local token usage aggregated by (date, provider, model).
    public var usageRecords: [String: UsageRecord] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case tasks, runs, invocations, requests, artifacts, checks, artifactVersions
        case eventSeq, consumedApprovals, resumedFrom
        case conversations, messages, messageSeq, importedDocuments, todos, notes, usageRecords
    }

    /// Tolerant decoding: a database written before conversations existed
    /// (P1) has no `conversations` / `messages` / `messageSeq` keys. Swift's
    /// synthesized decoder throws `keyNotFound` for those, which would make
    /// every existing installation unreadable on upgrade — so decode each
    /// later-added field with `decodeIfPresent` and fall back to empty.
    /// Fields present since v1 stay strict so a genuinely corrupt payload
    /// still fails loudly instead of silently resetting the user's tasks.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tasks = try c.decode([String: Task].self, forKey: .tasks)
        runs = try c.decode([String: Run].self, forKey: .runs)
        invocations = try c.decode([String: ToolInvocation].self, forKey: .invocations)
        requests = try c.decode([String: TaskRequest].self, forKey: .requests)
        artifacts = try c.decode([String: Artifact].self, forKey: .artifacts)
        checks = try c.decode([String: Check].self, forKey: .checks)
        artifactVersions = try c.decode([String: Int].self, forKey: .artifactVersions)
        eventSeq = try c.decode(UInt64.self, forKey: .eventSeq)
        consumedApprovals = try c.decode(Set<String>.self, forKey: .consumedApprovals)
        resumedFrom = try c.decode([String: String].self, forKey: .resumedFrom)
        conversations = try c.decodeIfPresent([String: Conversation].self, forKey: .conversations) ?? [:]
        messages = try c.decodeIfPresent([String: [ConversationMessage]].self, forKey: .messages) ?? [:]
        messageSeq = try c.decodeIfPresent([String: UInt64].self, forKey: .messageSeq) ?? [:]
        importedDocuments = try c.decodeIfPresent([String: ImportedDocument].self, forKey: .importedDocuments) ?? [:]
        todos = try c.decodeIfPresent([String: Todo].self, forKey: .todos) ?? [:]
        notes = try c.decodeIfPresent([String: Note].self, forKey: .notes) ?? [:]
        usageRecords = try c.decodeIfPresent([String: UsageRecord].self, forKey: .usageRecords) ?? [:]
    }
}

/// Persistence boundary. Only `commit` writes; everything else is a read.
/// The protocol carries no file I/O so it can be tested with an in-memory
/// implementation and swapped for GRDB later without touching domain code.
public protocol WorkStoreProtocol: Sendable {
    func read<T: Sendable>(_ body: @escaping @Sendable (WorkState) throws -> T) async throws -> T
    func commit<T: Sendable>(_ mutation: WorkMutation<T>) async throws -> T
}

/// Actor-based in-memory store. Single-writer by construction; used for unit
/// tests and as the reference semantics for the SQLite implementation.
public actor InMemoryWorkStore: WorkStoreProtocol {
    public private(set) var state = WorkState()
    /// `nonisolated` so callers can subscribe without hopping to the actor;
    /// the log is itself an actor and safe to share.
    public nonisolated let events = WorkEventLog()

    public init() {}

    public func read<T: Sendable>(_ body: @Sendable (WorkState) throws -> T) async throws -> T {
        try body(state)
    }

    public func commit<T: Sendable>(_ mutation: WorkMutation<T>) async throws -> T {
        var next = state
        let result = try mutation.apply(&next)
        next.eventSeq &+= 1
        state = next
        await events.append(WorkEvent(seq: state.eventSeq, type: mutation.type))
        return result
    }
}

public struct WorkEvent: Codable, Sendable, Equatable {
    public let seq: UInt64
    public let type: String
    public let at: Date

    public init(seq: UInt64, type: String, at: Date = Date()) {
        self.seq = seq
        self.type = type
        self.at = at
    }
}

/// Monotonic event log exposed to the UI timeline. It replays history on
/// subscribe so a view that mounts late sees the same sequence.
public actor WorkEventLog {
    private var history: [WorkEvent] = []
    private var continuations: [UUID: AsyncStream<WorkEvent>.Continuation] = [:]

    public init() {}

    public func append(_ event: WorkEvent) {
        history.append(event)
        for c in continuations.values { c.yield(event) }
    }

    public func subscribe() -> AsyncStream<WorkEvent> {
        AsyncStream { continuation in
            let id = UUID()
            for event in history { continuation.yield(event) }
            continuations[id] = continuation
        }
    }

    public func unsubscribe(_ id: UUID) {
        continuations[id] = nil
    }

    private func remove(_ id: UUID) {
        continuations[id] = nil
    }
}
