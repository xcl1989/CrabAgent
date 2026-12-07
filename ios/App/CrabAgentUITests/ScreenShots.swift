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
        app.launchEnvironment["UITEST_SEED_FOLLOWUP"] = "1"
        app.launchEnvironment["UITEST_SEED_SHARE"] = "1"
        app.launch()
        // A pending share is drained first and lands on the assistant tab.
        if app.staticTexts["文件已就绪"].waitForExistence(timeout: 8) { snap("digest-card") }
        app.tabBars.buttons["今天"].tap()
        XCTAssertTrue(app.staticTexts["今日日程"].waitForExistence(timeout: 10))
        _ = app.buttons["完成跟进：核对下周交付"].waitForExistence(timeout: 5)
        snap("today-with-work")
        app.buttons["语音速记"].tap()
        _ = app.buttons["voice-toggle"].waitForExistence(timeout: 5)
        snap("voice-note")
        app.buttons["关闭"].tap()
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
        XCTAssertTrue(app.staticTexts["模型设置"].waitForExistence(timeout: 5))
        snap("settings")
        // Search: hints, then a real query.
        app.tabBars.buttons["今天"].tap()
        app.buttons["today-search"].tap()
        XCTAssertTrue(app.staticTexts["在这里找"].waitForExistence(timeout: 5))
        snap("search-empty")
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText("交付")
        _ = app.buttons["search-hit-conversation"].firstMatch.waitForExistence(timeout: 5)
        snap("search-results")
        // Conversation list with a follow-up row. Relaunch rather than fight
        // the keyboard-over-toolbar dismissal.
        app.terminate()
        app.launch()
        if app.staticTexts["文件已就绪"].waitForExistence(timeout: 5) { _ = app.buttons["对话列表"] }
        app.tabBars.buttons["助手"].tap()
        let list = app.buttons["对话列表"]
        XCTAssertTrue(list.waitForExistence(timeout: 8))
        list.tap()
        XCTAssertTrue(app.staticTexts["对话"].waitForExistence(timeout: 5))
        snap("conversation-list")
    }
}
