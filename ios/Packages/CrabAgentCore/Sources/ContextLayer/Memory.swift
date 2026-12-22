import Foundation

/// Personal context layer. Mirrors `docs/memory/personal-context-layer-design.md`.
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

/// Device-layering policy for Tailscale memory sync (upgrade design Phase 4.2).
/// Default is `.deviceOnly`; sensitive or unsent entries can never opt in.
public enum MemorySyncScope: String, Codable, Sendable {
    case deviceOnly = "device_only"
    case sharedWithDesktop = "shared_with_desktop"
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
    /// Cross-device sync metadata (Phase 4.2, tolerant decoding for older stores).
    public var syncScope: MemorySyncScope
    public var remoteMemoryID: Int?
    public var lastSyncedAt: Date?

    public init(
        id: UUID = UUID(), layer: MemoryLayer, key: String, content: String,
        confidence: Confidence = .asserted, source: MemorySource,
        sourceRef: String, now: Date = Date(),
        sensitivity: Sensitivity = .normal, allowsModelSend: Bool? = nil,
        pinned: Bool = false, supersedes: UUID? = nil,
        syncScope: MemorySyncScope = .deviceOnly, remoteMemoryID: Int? = nil, lastSyncedAt: Date? = nil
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
        self.syncScope = syncScope
        self.remoteMemoryID = remoteMemoryID
        self.lastSyncedAt = lastSyncedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, layer, key, content, confidence, source, sourceRef, validFrom, validUntil
        case lastConfirmedAt, sensitivity, allowsModelSend, pinned, revision, supersedes, archived
        case syncScope, remoteMemoryID, lastSyncedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        layer = try c.decode(MemoryLayer.self, forKey: .layer)
        key = try c.decode(String.self, forKey: .key)
        content = try c.decode(String.self, forKey: .content)
        confidence = try c.decode(Confidence.self, forKey: .confidence)
        source = try c.decode(MemorySource.self, forKey: .source)
        sourceRef = try c.decode(String.self, forKey: .sourceRef)
        validFrom = try c.decode(Date.self, forKey: .validFrom)
        validUntil = try c.decodeIfPresent(Date.self, forKey: .validUntil)
        lastConfirmedAt = try c.decodeIfPresent(Date.self, forKey: .lastConfirmedAt)
        sensitivity = try c.decode(Sensitivity.self, forKey: .sensitivity)
        allowsModelSend = try c.decode(Bool.self, forKey: .allowsModelSend)
        pinned = try c.decode(Bool.self, forKey: .pinned)
        revision = try c.decode(Int.self, forKey: .revision)
        supersedes = try c.decodeIfPresent(UUID.self, forKey: .supersedes)
        archived = try c.decode(Bool.self, forKey: .archived)
        syncScope = try c.decodeIfPresent(MemorySyncScope.self, forKey: .syncScope) ?? .deviceOnly
        remoteMemoryID = try c.decodeIfPresent(Int.self, forKey: .remoteMemoryID)
        lastSyncedAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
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
