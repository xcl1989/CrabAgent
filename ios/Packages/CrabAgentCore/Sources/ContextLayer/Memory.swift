import Foundation

/// Personal context layer. Mirrors `docs/personal-context-layer-design.md`.
///
/// This is deliberately *not* the project memory (`agent_memory`): it holds
/// facts about a person, not about a codebase. The two never share a table
/// or a recall pass; a personal entry may point at a workspace path but
/// never copies project data.

public enum MemoryLayer: String, Codable, Sendable, CaseIterable {
    /// Who the user is. Stable, small, user-pinned subset is resident.
    case profile
    /// What is currently going on. Time-boxed, expires.
    case state
    /// What happened. Immutable once written, time-stamped, searchable.
    case episode
    /// How to treat the user. Communication prefs are resident.
    case preference

    public var defaultValidityDays: Int? {
        switch self {
        case .profile, .preference: return nil
        case .state: return 30
        case .episode: return 90
        }
    }
}

/// Three-state confidence. `pending` never participates in recall; `inferred`
/// does but the reply must hedge.
public enum Confidence: String, Codable, Sendable {
    case asserted
    case inferred
    case pending
}

public enum MemorySource: String, Codable, Sendable {
    case conversation
    case calendarBasic = "calendar_basic"
    case calendarDetailed = "calendar_detailed"
    case reminder
    case location
    case file
    case userEdit = "user_edit"
}

public enum Sensitivity: String, Codable, Sendable {
    case normal
    case sensitive
    case `private`
}

public struct Memory: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var layer: MemoryLayer
    /// Stable key within a layer; a new value under the same key supersedes.
    public var key: String
    public var content: String
    public var confidence: Confidence
    public var source: MemorySource
    /// Pointer to the originating message/event/file; never nil in practice.
    public var sourceRef: String
    public var validFrom: Date
    public var validUntil: Date?
    public var lastConfirmedAt: Date?
    public var sensitivity: Sensitivity
    /// Whether this entry may be sent to a model at all. Independent of
    /// sensitivity: a user may allow a sensitive entry or block a benign one.
    public var allowsModelSend: Bool
    /// User-pinned into the resident set (profile only, ≤ 6).
    public var pinned: Bool
    public var revision: Int
    public var supersedes: UUID?
    public var archived: Bool

    public init(
        id: UUID = UUID(), layer: MemoryLayer, key: String, content: String,
        confidence: Confidence = .asserted, source: MemorySource,
        sourceRef: String, now: Date = Date(),
        sensitivity: Sensitivity = .normal, allowsModelSend: Bool? = nil,
        pinned: Bool = false, supersedes: UUID? = nil
    ) {
        self.id = id
        self.layer = layer
        self.key = key
        self.content = content
        self.confidence = confidence
        self.source = source
        self.sourceRef = sourceRef
        self.validFrom = now
        if let days = layer.defaultValidityDays {
            self.validUntil = now.addingTimeInterval(TimeInterval(days) * 86_400)
        } else {
            self.validUntil = nil
        }
        self.lastConfirmedAt = (confidence == .asserted) ? now : nil
        self.sensitivity = sensitivity
        // Detailed-calendar entries are sensitive by default and do not go to
        // a model until the user opts in; an explicit argument always wins.
        self.allowsModelSend = allowsModelSend ?? !(source == .calendarDetailed && sensitivity == .sensitive)
        self.pinned = pinned
        self.revision = 1
        self.supersedes = supersedes
        self.archived = false
    }

    /// Archived or out-of-window entries are not eligible for automatic recall.
    public func isRecallable(now: Date) -> Bool {
        if archived || confidence == .pending { return false }
        if validFrom > now { return false }
        if let until = validUntil, until <= now { return false }
        return true
    }

    public func isArchivedWindow(now: Date) -> Bool {
        guard let until = validUntil else { return archived }
        return archived || until <= now
    }
}
