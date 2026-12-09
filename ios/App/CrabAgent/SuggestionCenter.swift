import AgentCore
import Foundation
import Observation
import UserNotifications

/// App-layer half of proactive suggestions (roadmap §3.2).
///
/// Owns the preferences and the *notification* channel. The decision logic
/// lives in `SuggestionEngine` (pure, tested); this class only:
///   - feeds it real data (upcoming events, follow-ups, inbox count),
///   - schedules `UNCalendarNotificationTrigger`s for event suggestions,
///   - exposes what will show up on Today.
///
/// Policy: notifications are only for calendar events the user already
/// opted into seeing, fire from a system trigger (no background polling,
/// no keep-alive), and are removed when the user turns the kind off or
/// switches the calendar to basic (titles then no longer exist to show).
/// What `SuggestionCenter` needs from UserNotifications. Real app uses the
/// system center; tests inject a fake so scheduling can be verified without
/// the simulator's SpringBoard permission sheet.
protocol NotificationScheduling: Sendable {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async -> Bool
    func add(_ request: UNNotificationRequest) async throws
    func pendingIDs() async -> [String]
    func remove(ids: [String]) async
}

extension UNUserNotificationCenter: NotificationScheduling {
    func authorizationStatus() async -> UNAuthorizationStatus { await notificationSettings().authorizationStatus }
    func requestAuthorization() async -> Bool {
        (try? await requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }
    func pendingIDs() async -> [String] { (try? await pendingNotificationRequests().map(\.identifier)) ?? [] }
    func remove(ids: [String]) async { removePendingNotificationRequests(withIdentifiers: ids) }
}

@MainActor
@Observable
final class SuggestionCenter {
    private(set) var preferences: SuggestionPreferences
    private(set) var current: [Suggestion] = []
    private(set) var scheduledIDs: Set<String> = []
    /// Bumped whenever preferences or authorization change so the owner can
    /// recompute immediately instead of waiting for the next foreground.
    private(set) var revision = 0
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    /// Installed by the app so a tapped notification opens the briefing.
    /// Receives the suggestion id as stored in `userInfo["suggestionID"]`.
    var onOpenSuggestion: ((String) -> Void)?
    /// Buffered cold-start notification tap received before `onOpenSuggestion`
    /// was installed by `RootView`.
    private(set) var pendingTapSuggestionID: String?
    /// Kept so a tap can be resolved back to the full suggestion (the
    /// notification only carries the id).
    private(set) var lastComputed: [Suggestion] = []
    private let defaults: UserDefaults
    private let center: any NotificationScheduling

    init(defaults: UserDefaults = .standard, center: any NotificationScheduling = UNUserNotificationCenter.current()) {
        self.defaults = defaults
        self.center = center
        var prefs = SuggestionPreferences()
        for kind in Suggestion.Kind.allCases {
            if let v = defaults.object(forKey: Self.key(kind)) as? Bool { prefs.set(kind, v) }
        }
        if defaults.object(forKey: Self.leadKey) == nil {
            prefs.eventLeadMinutes = 30
        } else {
            prefs.eventLeadMinutes = max(0, defaults.integer(forKey: Self.leadKey))
        }
        self.preferences = prefs
    }

    private static func key(_ kind: Suggestion.Kind) -> String { "suggestion.\(kind.rawValue)" }
    private static let leadKey = "suggestion.eventLeadMinutes"

    func setEnabled(_ kind: Suggestion.Kind, _ on: Bool) {
        preferences.set(kind, on)
        defaults.set(on, forKey: Self.key(kind))
        if !on { removeNotifications(for: kind) }
        revision &+= 1
    }

    func setLeadMinutes(_ minutes: Int) {
        preferences.eventLeadMinutes = max(0, minutes)
        defaults.set(preferences.eventLeadMinutes, forKey: Self.leadKey)
        removeNotifications(for: .event)
        revision &+= 1
    }

    func refreshAuthorization() async {
        authorization = await center.authorizationStatus()
    }

    /// Called by the notification delegate for both `didReceive` (foreground
    /// tap) and the launch-time `willPresent` path. Buffers the id if the UI
    /// has not yet attached `onOpenSuggestion`.
    func handleTap(suggestionID: String) {
        if let onOpenSuggestion {
            onOpenSuggestion(suggestionID)
        } else {
            pendingTapSuggestionID = suggestionID
        }
    }

    func consumePendingTap() -> String? {
        defer { pendingTapSuggestionID = nil }
        return pendingTapSuggestionID
    }

    func suggestion(forID id: String) -> Suggestion? {
        lastComputed.first { $0.id == id } ?? current.first { $0.id == id }
    }

    /// Ask the system for permission. Only called from an explicit user
    /// action (enabling event notifications), never on launch.
    func requestNotificationAccess() async -> Bool {
        let granted = await center.requestAuthorization()
        await refreshAuthorization()
        revision &+= 1
        return granted
    }

    /// Recompute from live data and reconcile scheduled notifications.
    func refresh(
        now: Date = .now,
        events: [SuggestionEngine.Input.Event],
        followUps: [SuggestionEngine.Input.FollowUp],
        pendingMemories: Int
    ) async {
        let input = SuggestionEngine.Input(now: now, events: events, followUps: followUps,
                                           pendingMemories: pendingMemories, preferences: preferences)
        current = SuggestionEngine.compute(input)
        lastComputed = current

        // Only reconcile notifications when the user allowed them; without
        // permission we still show the Today banner but schedule nothing.
        guard authorization == .authorized || authorization == .provisional else {
            if !scheduledIDs.isEmpty { await removeAllScheduled() }
            return
        }
        let allWanted = SuggestionEngine.notifications(from: current, preferences: preferences,
                                                       now: now, alreadyScheduled: [])
        let validIDs = Set(allWanted.map(\.notificationID))
        let staleIDs = scheduledIDs.subtracting(validIDs)
        if !staleIDs.isEmpty {
            await center.remove(ids: Array(staleIDs))
            scheduledIDs.subtract(staleIDs)
        }
        let toSchedule = allWanted.filter { !scheduledIDs.contains($0.notificationID) }
        for item in toSchedule {
            let content = UNMutableNotificationContent()
            if case .event(_, let title, _, let location) = item.suggestion {
                content.title = title
                content.body = [location.nilIfEmpty, "还有 \(preferences.eventLeadMinutes) 分钟开始"].compactMap { $0 }.joined(separator: " · ")
                content.sound = .default
                content.userInfo = ["suggestionID": item.suggestion.id]
                content.categoryIdentifier = "crab.briefing"
                let trigger = UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: item.fireDate), repeats: false)
                let request = UNNotificationRequest(identifier: item.notificationID, content: content, trigger: trigger)
                try? await center.add(request)
                scheduledIDs.insert(item.notificationID)
            }
        }
    }

    private func removeNotifications(for kind: Suggestion.Kind) {
        let ids = scheduledIDs.filter { $0.hasPrefix("crab.\(kind.rawValue).") }
        guard !ids.isEmpty else { return }
        Task { await center.remove(ids: Array(ids)) }
        scheduledIDs.subtract(ids)
    }

    private func removeAllScheduled() async {
        await center.remove(ids: Array(scheduledIDs))
        scheduledIDs = []
    }


    #if DEBUG
    /// Visible only under UI tests; lets XCUITest read pending state.
    var debugStatus: String { "scheduled=\(scheduledIDs.count) ids=\(scheduledIDs.sorted().prefix(2).joined(separator: ","))" }
    #endif

    /// Reconcile with what the system actually has pending (after relaunch).
    func syncScheduledIDs() async {
        let ids = Set(await center.pendingIDs()).filter { $0.hasPrefix("crab.") }
        scheduledIDs = ids
    }
}

private extension String? {
    var nilIfEmpty: String? {
        guard let self, !self.isEmpty else { return nil }
        return self
    }
}
