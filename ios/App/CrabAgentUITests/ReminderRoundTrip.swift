import XCTest

/// Real-system round trip: create a reminder from "今天", then confirm it
/// exists in the iOS Reminders app. Requires calendar+reminders grants:
///   xcrun simctl privacy <udid> grant reminders com.crabagent.ios
final class ReminderRoundTrip: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["UITEST_LOCAL_STORE"] = UUID().uuidString
    }

    func testReminderFromTodayAppearsInSystemReminders() {
        let title = " CrabAgent 回归 \(Int(Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 100000)))"
        app.launch()
        let add = app.buttons["记个提醒"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let field = app.textFields["reminder-title"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(String(title.trimmingCharacters(in: .whitespaces)))
        // Keep the default time (one hour from now).
        let save = app.buttons["save-reminder"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.staticTexts["reminder-saved"].waitForExistence(timeout: 10), "the today page should confirm the save")
        app.terminate()

        let reminders = XCUIApplication(bundleIdentifier: "com.apple.reminders")
        reminders.launch()
        // Dismiss whatever first-launch onboarding the Reminders app shows
        // (welcome pages, contacts prompt, iCloud sync, notification pitch).
        // Each tap advances one sheet; stop once nothing dismissible remains.
        for _ in 0..<6 {
            var tapped = false
            for label in ["不允许", "以后", "继续"] {
                let button = reminders.buttons[label].firstMatch
                if button.waitForExistence(timeout: 2), button.isHittable {
                    button.tap()
                    tapped = true
                    break
                }
            }
            if !tapped { break }
        }
        let needle = String(title.trimmingCharacters(in: .whitespaces))
        // Reminder rows are custom components; match any descendant by label.
        let found = reminders.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", needle)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 20), "the reminder must exist in the system Reminders app")
        let dir = URL(fileURLWithPath: "/tmp/crab-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? reminders.screenshot().pngRepresentation.write(to: dir.appendingPathComponent("reminders-app.png"))
    }
}
