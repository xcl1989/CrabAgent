import Foundation

/// Proactive suggestions (roadmap §3.2) are computed **only** from facts the
/// device already knows. Nothing here guesses what the user wants: every
/// suggestion points at something concrete and has an explicit action.
///
/// Delivery split, so the assistant never becomes noise:
///   - `.event` suggestions may become *local notifications* (the system
///     fires them; the app does not need to be running) because a calendar
///     alert is time-critical and the user opted into the calendar.
///   - `.followUp` / `.memoryInbox` only appear as a banner on Today. They
///     are never pushed as notifications.
public enum Suggestion: Equatable, Sendable, Identifiable {
    case event(id: String, title: String, start: Date, location: String?)
    case followUp(conversationID: String, title: String, lastActive: Date)
    case memoryInbox(count: Int)

    public var id: String {
        switch self {
        case .event(let id, _, _, _): return "event:\(id)"
        case .followUp(let id, _, _): return "followUp:\(id)"
        case .memoryInbox(let count): return "memoryInbox:\(count)"
        }
    }

    public var kind: Kind {
        switch self {
        case .event: return .event
        case .followUp: return .followUp
        case .memoryInbox: return .memoryInbox
        }
    }

    public enum Kind: String, CaseIterable, Sendable, Identifiable {
        case event, followUp, memoryInbox
        public var id: Self { self }

        public var title: String {
            switch self {
            case .event: "日程开始前提醒"
            case .followUp: "跟进的事项"
            case .memoryInbox: "待确认的记忆"
            }
        }

        /// Whether this kind is allowed to become a system notification.
        public var notifies: Bool { self == .event }
    }

    /// True when the suggestion should fire at `date` (for scheduling).
    public func fireDate(leadMinutes: Int, now: Date) -> Date? {
        guard case .event(_, _, let start, _) = self else { return nil }
        let fire = start.addingTimeInterval(-TimeInterval(leadMinutes) * 60)
        return fire > now ? fire : nil
    }
}

/// User-facing switches, persisted by the app layer.
public struct SuggestionPreferences: Equatable, Sendable {
    public var enabled: [Suggestion.Kind: Bool]
    /// Minutes before an event starts that a notification fires.
    public var eventLeadMinutes: Int

    public init(enabled: [Suggestion.Kind: Bool] = [:], eventLeadMinutes: Int = 30) {
        self.enabled = enabled
        self.eventLeadMinutes = eventLeadMinutes
    }

    public func isEnabled(_ kind: Suggestion.Kind) -> Bool { enabled[kind] ?? true }

    public mutating func set(_ kind: Suggestion.Kind, _ on: Bool) { enabled[kind] = on }
}

public enum SuggestionEngine {
    public struct Input: Sendable {
        public var now: Date
        /// Events within the lookahead window (already filtered to non-cancelled).
        public var events: [Event]
        public var followUps: [FollowUp]
        public var pendingMemories: Int
        public var preferences: SuggestionPreferences

        public init(now: Date, events: [Event] = [], followUps: [FollowUp] = [], pendingMemories: Int = 0, preferences: SuggestionPreferences = .init()) {
            self.now = now; self.events = events; self.followUps = followUps
            self.pendingMemories = pendingMemories; self.preferences = preferences
        }

        public struct Event: Sendable, Equatable {
            public let id: String
            public let title: String
            public let start: Date
            public let end: Date
            public let location: String?
            public let isAllDay: Bool
            public init(id: String, title: String, start: Date, end: Date, location: String?, isAllDay: Bool) {
                self.id = id; self.title = title; self.start = start; self.end = end
                self.location = location; self.isAllDay = isAllDay
            }
        }

        public struct FollowUp: Sendable, Equatable {
            public let conversationID: String
            public let title: String
            public let lastActive: Date
            public init(conversationID: String, title: String, lastActive: Date) {
                self.conversationID = conversationID; self.title = title; self.lastActive = lastActive
            }
        }
    }

    public static let followUpQuietHours: Double = 24
    public static let memoryInboxThreshold = 3

    /// Pure: same input → same output. Ordered by urgency (soonest first).
    public static func compute(_ input: Input) -> [Suggestion] {
        var out: [Suggestion] = []
        if input.preferences.isEnabled(.event) {
            for e in input.events where !e.isAllDay && e.end > input.now {
                out.append(.event(id: e.id, title: e.title, start: e.start, location: e.location))
            }
        }
        if input.preferences.isEnabled(.followUp) {
            let cutoff = input.now.addingTimeInterval(-followUpQuietHours * 3600)
            for f in input.followUps where f.lastActive < cutoff {
                out.append(.followUp(conversationID: f.conversationID, title: f.title, lastActive: f.lastActive))
            }
        }
        if input.preferences.isEnabled(.memoryInbox), input.pendingMemories >= memoryInboxThreshold {
            out.append(.memoryInbox(count: input.pendingMemories))
        }
        return out.sorted { a, b in
            switch (a, b) {
            case (.event(_, _, let s1, _), .event(_, _, let s2, _)): return s1 < s2
            case (.event, _): return true
            case (_, .event): return false
            case (.followUp(_, _, let d1), .followUp(_, _, let d2)): return d1 < d2
            case (.followUp, _): return true
            case (_, .followUp): return false
            default: return false
            }
        }
    }

    /// The events that should produce a notification right now: within the
    /// lead window, not yet started, and not already fired (caller passes
    /// the set of notification ids it already scheduled).
    public static func notifications(
        from suggestions: [Suggestion], preferences: SuggestionPreferences,
        now: Date, alreadyScheduled: Set<String>, maxAhead: TimeInterval = 24 * 3600
    ) -> [(suggestion: Suggestion, fireDate: Date, notificationID: String)] {
        var out: [(Suggestion, Date, String)] = []
        for s in suggestions {
            guard preferences.isEnabled(s.kind), s.kind.notifies,
                  let fire = s.fireDate(leadMinutes: preferences.eventLeadMinutes, now: now),
                  fire.timeIntervalSince(now) <= maxAhead else { continue }
            let id = Self.notificationID(s, leadMinutes: preferences.eventLeadMinutes)
            guard !alreadyScheduled.contains(id) else { continue }
            out.append((s, fire, id))
        }
        return out
    }

    /// Stable per (event, lead): changing the lead re-schedules; the same
    /// lead never double-fires.
    public static func notificationID(_ s: Suggestion, leadMinutes: Int) -> String {
        switch s {
        case .event(let id, _, _, _): return "crab.event.\(id).\(leadMinutes)"
        default: return "crab.\(s.kind.rawValue).\(s.id)"
        }
    }
}
