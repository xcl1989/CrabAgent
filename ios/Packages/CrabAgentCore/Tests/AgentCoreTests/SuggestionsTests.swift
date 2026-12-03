import Foundation
import Testing

@testable import AgentCore

private func at(_ offset: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: 1_800_000_000 + offset) }

private func event(_ id: String, _ startOffset: TimeInterval, _ title: String = "评审", allDay: Bool = false, location: String? = nil) -> SuggestionEngine.Input.Event {
    .init(id: id, title: title, start: at(startOffset), end: at(startOffset + 3600), location: location, isAllDay: allDay)
}

@Test("events inside the window come first, all-day and past events are dropped")
func eventSuggestions() {
    let input = SuggestionEngine.Input(now: at(0), events: [
        event("past", -7200), event("allDay", 600, allDay: true),
        event("soon", 1800, "产品评审", location: "3 楼"), event("later", 7200),
    ])
    let out = SuggestionEngine.compute(input)
    #expect(out.map(\.id) == ["event:soon", "event:later"])
    if case .event(_, let title, let start, let location) = out[0] {
        #expect(title == "产品评审"); #expect(start == at(1800)); #expect(location == "3 楼")
    } else { Issue.record("expected event") }
}

@Test("follow-ups only after the quiet window; inbox only at threshold")
func followUpAndInboxRules() {
    let input = SuggestionEngine.Input(now: at(0), followUps: [
        .init(conversationID: "fresh", title: "刚聊过", lastActive: at(-3600)),
        .init(conversationID: "stale", title: "三天前", lastActive: at(-3 * 86_400)),
    ], pendingMemories: 2)
    #expect(SuggestionEngine.compute(input).map(\.id) == ["followUp:stale"])
    var more = input; more.pendingMemories = 3
    #expect(SuggestionEngine.compute(more).last?.id == "memoryInbox:3")
}

@Test("each kind can be switched off independently")
func perKindSwitches() {
    var prefs = SuggestionPreferences()
    prefs.set(.event, false); prefs.set(.memoryInbox, false)
    let input = SuggestionEngine.Input(now: at(0), events: [event("e", 1800)],
                                       followUps: [.init(conversationID: "c", title: "t", lastActive: at(-2 * 86_400))],
                                       pendingMemories: 9, preferences: prefs)
    #expect(SuggestionEngine.compute(input).map(\.id) == ["followUp:c"])
}

@Test("only event suggestions notify, once per (event, lead), within the horizon")
func notificationScheduling() throws {
    let now = at(0)
    var prefs = SuggestionPreferences(); prefs.eventLeadMinutes = 30
    let suggestions = SuggestionEngine.compute(.init(now: now, events: [event("a", 2400), event("b", 600), event("far", 30 * 3600)],
                                                     followUps: [.init(conversationID: "c", title: "t", lastActive: at(-2 * 86_400))],
                                                     pendingMemories: 5, preferences: prefs))
    let n1 = SuggestionEngine.notifications(from: suggestions, preferences: prefs, now: now, alreadyScheduled: [])
    #expect(n1.map(\.suggestion.id) == ["event:a"], "b starts sooner than the lead, far is beyond 24h, followUp/inbox never notify")
    // a starts at +40 min; lead 30 → fires at +10 min. b starts at +10 min, i.e.
    // inside the lead, so it has no future fire date. far is beyond 24 h.
    let a = try #require(n1.first)
    #expect(a.notificationID == "crab.event.a.30")
    #expect(a.fireDate == at(600))
    let n2 = SuggestionEngine.notifications(from: suggestions, preferences: prefs, now: now, alreadyScheduled: [a.notificationID])
    #expect(n2.isEmpty, "already scheduled is skipped")
    prefs.eventLeadMinutes = 15
    let n3 = SuggestionEngine.notifications(from: suggestions, preferences: prefs, now: now, alreadyScheduled: [a.notificationID])
    // b (+10 min) is already inside the 15-min lead, so only a re-schedules.
    #expect(n3.map(\.notificationID) == ["crab.event.a.15"], "changing the lead schedules a new notification for the same event")
}
