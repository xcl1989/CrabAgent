import XCTest

final class CrabAgentUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["UITEST_LOCAL_STORE"] = testNameKey
    }

    private var testNameKey: String { UUID().uuidString }

    func testTodayIsUsefulWithoutModel() {
        app.launch()
        XCTAssertTrue(app.staticTexts["今日日程"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["记个提醒"].exists)
        XCTAssertTrue(app.staticTexts["继续处理"].exists)
        app.buttons["记个提醒"].tap()
        let title = app.textFields["reminder-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["save-reminder"].isEnabled)
        app.buttons["取消"].tap()
        XCTAssertTrue(app.buttons["交给助手"].waitForExistence(timeout: 5))
    }

    func testAssistantDraftDoesNotAutoSend() {
        app.launch()
        app.buttons["交给助手"].tap()
        let suggestion = app.buttons["整理工作"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5))
        suggestion.tap()
        let field = app.descendants(matching: .any)["chat-composer"].firstMatch
        XCTAssertTrue(field.exists)
        XCTAssertTrue((field.value as? String)?.contains("整理成待办") == true)
        XCTAssertFalse(app.buttons["发送"].isEnabled)
    }

    @MainActor
    func testShareInboxOpensNewConversationWithoutSending() {
        app.launchEnvironment["UITEST_SEED_SHARE"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["文件已就绪"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["移除文档 分享验收.txt"].exists)
        XCTAssertFalse(app.buttons["发送"].isEnabled)
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "UITEST_SEED_SHARE")
        app.launch()
        XCTAssertTrue(app.staticTexts["今日日程"].waitForExistence(timeout: 8))
        app.tabBars.buttons["助手"].tap()
        XCTAssertTrue(app.buttons["移除文档 分享验收.txt"].waitForExistence(timeout: 5))
    }

    /// Global search (tools roadmap §2.3): a seeded follow-up is found from
    /// Today's search button; a blank query shows hints; tapping a hit opens
    /// the conversation.
    func testSearchFindsFollowUpAndOpensIt() {
        app.launchEnvironment["UITEST_SEED_FOLLOWUP"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["今日日程"].waitForExistence(timeout: 8))
        let search = app.buttons["today-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("交付")
        let hit = app.buttons["search-hit-conversation"].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 5), "the seeded follow-up should be found by its title")
        hit.tap()
        XCTAssertTrue(app.staticTexts["核对下周交付"].waitForExistence(timeout: 5))
    }

    func testSearchFromProfileIsEmptyWithoutData() {
        app.launch()
        app.tabBars.buttons["我的"].tap()
        let entry = app.buttons["profile-search"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        XCTAssertTrue(app.staticTexts["在这里找"].waitForExistence(timeout: 5))
        app.buttons["取消"].tap()
        XCTAssertTrue(app.staticTexts["助手眼中的我"].waitForExistence(timeout: 5))
    }

    /// "Read this link": pasting a URL into the composer surfaces the
    /// button; clearing the URL hides it again. The fetch itself needs the
    /// network and is covered by unit tests, not here.
    func testPastedLinkOffersReadPage() {
        app.launch()
        app.buttons["交给助手"].tap()
        let field = app.descendants(matching: .any)["chat-composer"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("https://mp.weixin.qq.com/s/abc")
        XCTAssertTrue(app.buttons["read-web-page"].waitForExistence(timeout: 5))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 34))
        XCTAssertFalse(app.buttons["read-web-page"].waitForExistence(timeout: 2))
    }

    /// The legacy `Conversation.followUp` flag is migrated into a linked
    /// todo at launch; Today shows it as a todo row with a 完成待办 button.
    /// Completing it hides the row but keeps the conversation reachable
    /// under 最近处理.
    /// The voice sheet opens from Today and exposes the hold-to-talk
    /// button without needing a model. Recording itself needs hardware.
    func testVoiceNoteSheetOpens() {
        app.launch()
        XCTAssertTrue(app.buttons["语音速记"].waitForExistence(timeout: 8))
        app.buttons["语音速记"].tap()
        XCTAssertTrue(app.buttons["voice-toggle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["按住下面的按钮开始说话"].exists)
        app.buttons["关闭"].tap()
        XCTAssertTrue(app.staticTexts["今日日程"].waitForExistence(timeout: 5))
    }

    func testFollowUpCanBeCompletedAndPersistsAfterRelaunch() {
        app.launchEnvironment["UITEST_SEED_FOLLOWUP"] = "1"
        app.launch()
        let complete = app.buttons["完成待办：核对下周交付"]
        XCTAssertTrue(complete.waitForExistence(timeout: 8), "migrated follow-up renders as a todo")
        complete.tap()
        XCTAssertTrue(app.staticTexts["核对下周交付"].waitForExistence(timeout: 5), "the conversation stays under 最近处理")
        XCTAssertFalse(complete.exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["核对下周交付"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["完成待办：核对下周交付"].exists, "completed todos do not come back")
    }
}
