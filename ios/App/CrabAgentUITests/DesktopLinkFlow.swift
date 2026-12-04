import XCTest

/// Real desktop serve on the host + the iOS app in the simulator.
///
/// Skips automatically unless DESKTOP_URL and DESKTOP_CODE are provided via the
/// environment (see scripts/verify_mobile_link_ios.sh). The code is a fresh
/// pairing code minted by the script, so the test never reuses one. The script
/// also seeds a pending approval request so the phone has something to decide.
final class DesktopLinkFlow: XCTestCase {
    /// Attach a screenshot on failure so the xcresult bundle shows what the
    /// phone actually rendered (export with `xcresulttool export attachments`).
    override func record(_ issue: XCTIssue) {
        XCTAttachment(screenshot: XCUIScreen.main.screenshot()).lifetime = .keepAlways
        super.record(issue)
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard ProcessInfo.processInfo.environment["DESKTOP_URL"] != nil,
              ProcessInfo.processInfo.environment["DESKTOP_CODE"] != nil else {
            throw XCTSkip("DESKTOP_URL / DESKTOP_CODE not set")
        }
    }

    @MainActor
    func testPairDecideHandOffAndRelaunch() throws {
        let url = ProcessInfo.processInfo.environment["DESKTOP_URL"]!
        let code = ProcessInfo.processInfo.environment["DESKTOP_CODE"]!
        let app = XCUIApplication()
        app.launchEnvironment["UITEST_LOCAL_STORE"] = UUID().uuidString
        app.launch()

        // --- Pair via manual entry (the simulator has no camera) ----------
        app.tabBars.buttons["桌面"].tap()
        let pair = app.buttons["扫码连接"]
        XCTAssertTrue(pair.waitForExistence(timeout: 8))
        pair.tap()
        let codeField = app.textFields["配对码"]
        XCTAssertTrue(codeField.waitForExistence(timeout: 5))
        codeField.tap()
        codeField.typeText(code)
        let serverField = app.textFields.matching(NSPredicate(format: "placeholderValue CONTAINS '桌面地址'")).firstMatch
        XCTAssertTrue(serverField.waitForExistence(timeout: 3))
        serverField.tap()
        serverField.typeText(url)
        app.buttons["连接"].firstMatch.tap()

        // --- Paired: the Mac is online and the seeded request is listed ---
        XCTAssertTrue(app.staticTexts["Mac 在线"].waitForExistence(timeout: 15))
        let seeded = app.buttons["desktop-request-req_ui_seed"]
        XCTAssertTrue(seeded.waitForExistence(timeout: 15), "the approval seeded by the script should be visible")

        // --- Decide: a low-risk approval needs a single explicit tap -------
        seeded.tap()
        let approve = app.buttons["批准"]
        XCTAssertTrue(approve.waitForExistence(timeout: 5))
        approve.tap()
        // After the decision the request disappears from the inbox.
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: seeded)
        waitForExpectations(timeout: 15)

        // --- Handoff now originates in the chat: the assistant decides and
        //     asks which desktop. There is no "转交给 Mac" button any more.
        XCTAssertFalse(app.buttons["转交给 Mac"].exists, "handoff moved into the conversation")
        let desktopRow = app.staticTexts["macbook-pro.tailc18c52.ts.net"]
        XCTAssertTrue(desktopRow.waitForExistence(timeout: 5), "the paired desktop is listed under 已连接的电脑")

        // --- Pairing survives a relaunch ----------------------------------------
        app.terminate()
        app.launch()
        app.tabBars.buttons["桌面"].tap()
        XCTAssertTrue(app.staticTexts["Mac 在线"].waitForExistence(timeout: 15))

        // --- Unpair from settings; the tab returns to the empty state --------
        app.tabBars.buttons["设置"].tap()
        // A `NavigationLink` inside `Form` is a row near the bottom; scroll to it.
        let link = app.staticTexts["手机联动"].firstMatch
        if !link.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(link.waitForExistence(timeout: 5), "settings row missing; visible=\(app.staticTexts.allElementsBoundByIndex.prefix(15).map(\.label))")
        link.tap()
        let unpair = app.buttons["desktop-unpair"]
        XCTAssertTrue(unpair.waitForExistence(timeout: 5))
        unpair.tap()
        app.tabBars.buttons["桌面"].tap()
        XCTAssertTrue(app.buttons["扫码连接"].waitForExistence(timeout: 8))
    }
}
