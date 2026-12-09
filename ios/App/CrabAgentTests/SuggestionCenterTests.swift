import XCTest
import AgentCore
import UserNotifications
@testable import CrabAgent

/// Fake notification center: records what would be scheduled, lets the
/// test script the authorization answer, and never touches SpringBoard.
private final class FakeNotifications: NotificationScheduling, @unchecked Sendable {
    var status: UNAuthorizationStatus
    var grantAnswer: Bool
    private(set) var added: [UNNotificationRequest] = []
    private(set) var removed: [String] = []
    init(status: UNAuthorizationStatus = .notDetermined, grantAnswer: Bool = true) {
        self.status = status; self.grantAnswer = grantAnswer
    }
    func authorizationStatus() async -> UNAuthorizationStatus { status }
    func requestAuthorization() async -> Bool { if grantAnswer { status = .authorized }; return grantAnswer }
    func add(_ request: UNNotificationRequest) async throws { added.append(request) }
    func pendingIDs() async -> [String] { added.map(\.identifier).filter { !removed.contains($0) } }
    func remove(ids: [String]) async { removed.append(contentsOf: ids) }
}

@MainActor
final class SuggestionCenterTests: XCTestCase {
    private var defaults: UserDefaults!
    private var fake: FakeNotifications!
    private var center: SuggestionCenter!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "suggestion-tests-\(UUID())")
        fake = FakeNotifications()
        center = SuggestionCenter(defaults: defaults, center: fake)
    }

    private func event(_ id: String, minutesFromNow: Double) -> SuggestionEngine.Input.Event {
        .init(id: id, title: "评审 \(id)", start: .now.addingTimeInterval(minutesFromNow * 60),
              end: .now.addingTimeInterval(minutesFromNow * 60 + 3600), location: "3 楼", isAllDay: false)
    }

    func testDeniedAuthorizationShowsSuggestionButSchedulesNothing() async {
        fake.status = .denied
        await center.refreshAuthorization()
        await center.refresh(events: [event("a", minutesFromNow: 40)], followUps: [], pendingMemories: 0)
        XCTAssertEqual(center.current.map(\.id), ["event:a"], "the Today banner still appears")
        XCTAssertTrue(fake.added.isEmpty, "no notification without permission")
    }

    func testGrantedSchedulesOnceWithStableIDAndLeadContent() async throws {
        fake.status = .authorized
        await center.refreshAuthorization()
        await center.refresh(events: [event("a", minutesFromNow: 40)], followUps: [], pendingMemories: 0)
        XCTAssertEqual(fake.added.count, 1)
        let request = try XCTUnwrap(fake.added.first)
        XCTAssertTrue(request.identifier.hasPrefix("crab.event.a."), request.identifier)
        XCTAssertEqual(request.content.title, "评审 a")
        XCTAssertTrue(request.content.body.contains("3 楼") && request.content.body.contains("30 分钟"), request.content.body)
        // Fire ≈ 10 minutes from now (40 − 30 lead), within a second's slop.
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        let interval = trigger.nextTriggerDate()!.timeIntervalSinceNow
        XCTAssertEqual(interval, 600, accuracy: 5)
        // Second refresh with the same data must not double-schedule.
        await center.refresh(events: [event("a", minutesFromNow: 40)], followUps: [], pendingMemories: 0)
        XCTAssertEqual(fake.added.count, 1, "same (event, lead) is scheduled once")
    }

    func testDisablingKindRemovesPendingNotifications() async {
        fake.status = .authorized
        await center.refreshAuthorization()
        await center.refresh(events: [event("a", minutesFromNow: 40)], followUps: [], pendingMemories: 0)
        XCTAssertEqual(fake.added.count, 1)
        let id = fake.added[0].identifier
        center.setEnabled(.event, false)
        XCTAssertTrue(center.scheduledIDs.isEmpty)
        // Removal is dispatched; give the task a turn.
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(fake.removed, [id])
        let pending = await fake.pendingIDs()
        XCTAssertEqual(pending, [])
    }

    func testFollowUpAndInboxNeverNotify() async {
        fake.status = .authorized
        await center.refreshAuthorization()
        await center.refresh(events: [], followUps: [
            .init(conversationID: "c", title: "跟进客户", lastActive: .now.addingTimeInterval(-2 * 86_400)),
        ], pendingMemories: 5)
        XCTAssertEqual(center.current.count, 2, "both appear on Today")
        XCTAssertTrue(fake.added.isEmpty, "but neither becomes a notification")
    }

    func testPreferencesPersistAcrossInstances() async {
        center.setEnabled(.followUp, false)
        center.setLeadMinutes(10)
        let reopened = SuggestionCenter(defaults: defaults, center: FakeNotifications())
        XCTAssertFalse(reopened.preferences.isEnabled(.followUp))
        XCTAssertEqual(reopened.preferences.eventLeadMinutes, 10)
        XCTAssertTrue(reopened.preferences.isEnabled(.event), "untouched kinds default to on")
    }

    func testEnablingViaRequestPathUpdatesAuthorizationAndRevision() async {
        let before = center.revision
        let granted = await center.requestNotificationAccess()
        XCTAssertTrue(granted)
        XCTAssertEqual(center.authorization, .authorized)
        XCTAssertGreaterThan(center.revision, before, "owner recomputes after the permission answer")
    }

    func testRefreshRemovesStaleEventNotificationsWhenEventsDisappearOrDowngrade() async {
        fake.status = .authorized
        await center.refreshAuthorization()
        await center.refresh(events: [event("a", minutesFromNow: 40)], followUps: [], pendingMemories: 0)
        XCTAssertEqual(fake.added.count, 1)
        let scheduledID = fake.added[0].identifier
        XCTAssertEqual(center.scheduledIDs, [scheduledID])

        // Simulate calendar privacy downgrade to basic/off or event deletion.
        await center.refresh(events: [], followUps: [], pendingMemories: 0)
        XCTAssertTrue(center.scheduledIDs.isEmpty)
        XCTAssertEqual(fake.removed, [scheduledID])
        let pending = await fake.pendingIDs()
        XCTAssertEqual(pending, [])
    }
}
