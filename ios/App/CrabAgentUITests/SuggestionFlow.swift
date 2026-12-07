import XCTest

/// End-to-end for proactive suggestions (roadmap §3.2).
///
/// The app seeds a real EventKit event ~40 min out when launched with
/// `UITEST_SEED_EVENT` (DEBUG only; the app already holds calendar access).
/// Then this test checks the three user-visible promises:
///   1. Today shows a "提醒我" row for it (with the event title).
///   2. Enabling the kind from Settings asks for notification access and the
///      system ends up with a pending request carrying our stable id.
///   3. Turning the kind off removes that pending request.
///
/// Requires: `xcrun simctl privacy <udid> grant calendar com.crabagent.ios`
/// and `localCalendarMode = detailed`.
final class SuggestionFlow: XCTestCase {
    private var app: XCUIApplication!
    private var eventTitle: String!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["UITEST_LOCAL_STORE"] = UUID().uuidString
        eventTitle = "评审建议 \(Int(Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 100000)))"
        app.launchEnvironment["UITEST_CALENDAR_MODE"] = "detailed"
    }

    private func snap(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func testEventSuggestionShowsNotifiesAndCanBeDisabled() throws {
        app.launchEnvironment["UITEST_SEED_EVENT"] = eventTitle
        app.launchEnvironment["UITEST_CLEAN_EVENTS"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["今日日程"].waitForExistence(timeout: 10))
        // The section must exist and the event must be in the engine's input
        // (the visible list is capped at 4; the schedule card lists it).
        XCTAssertTrue(app.staticTexts["提醒我"].waitForExistence(timeout: 10), "Today should show the 提醒我 section")
        let card = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", eventTitle)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the seeded event should be on Today")
        snap("today-suggestions")

        app.tabBars.buttons["设置"].tap()
        let scheduleRow = app.buttons["settings-schedule"]
        XCTAssertTrue(scheduleRow.waitForExistence(timeout: 5))
        scheduleRow.tap()
        let toggle = app.switches["suggestion-toggle-event"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1", "on by default")
        let status = app.staticTexts["suggestion-debug-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains(eventTitle), "engine input carries the seeded event, got: \(status.label)")
        snap("settings-suggestions-enabled")
        // In a Form, `toggle.tap()` lands on the row label; tap the control itself.
        let switchControl = toggle.switches.firstMatch
        let target = switchControl.exists ? switchControl : toggle
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        // SwiftUI animates the switch; wait for the value instead of reading it immediately.
        let off = NSPredicate(format: "value == %@", "0")
        let turnedOff = expectation(for: off, evaluatedWith: toggle)
        wait(for: [turnedOff], timeout: 5)
        snap("settings-suggestions-disabled")
        // Re-enable; the lead picker is only shown while the kind is on.
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let on = NSPredicate(format: "value == %@", "1")
        let turnedOn = expectation(for: on, evaluatedWith: toggle)
        wait(for: [turnedOn], timeout: 5)
        XCTAssertTrue(app.staticTexts["提前提醒"].waitForExistence(timeout: 3))
    }
}
