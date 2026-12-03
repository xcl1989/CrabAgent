import XCTest

/// Captures the main surfaces for visual review. Not part of the regular
/// suite: it only navigates and saves attachments.
final class ScreenShots: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment["UITEST_LOCAL_STORE"] = UUID().uuidString
    }

    private func snap(_ name: String) {
        let dir = URL(fileURLWithPath: "/tmp/crab-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        // Also write a plain PNG so the review step can read it directly.
        try? app.screenshot().pngRepresentation.write(to: dir.appendingPathComponent("\(name).png"))
    }

    func testCaptureSurfaces() {
        app.launch()
        XCTAssertTrue(app.staticTexts["今日日程"].waitForExistence(timeout: 10))
        app.buttons["记个提醒"].tap()
        XCTAssertTrue(app.textFields["reminder-title"].waitForExistence(timeout: 5))
        snap("reminder")
        app.buttons["取消"].tap()
        app.buttons["交给助手"].tap()
        XCTAssertTrue(app.buttons["整理工作"].waitForExistence(timeout: 8))
        snap("assistant")
        app.tabBars.buttons["我的"].tap()
        XCTAssertTrue(app.staticTexts["助手记住的事"].waitForExistence(timeout: 5))
        snap("personal")
        app.tabBars.buttons["设置"].tap()
        XCTAssertTrue(app.staticTexts["日历显示"].waitForExistence(timeout: 5))
        snap("settings")
    }
}
