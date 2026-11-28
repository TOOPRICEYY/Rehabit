import XCTest

/// Records prepared on the Mac: the card on Settings › Mac sync, the review
/// sheet and "Add all", with made-up injuries. (Today shows the same card;
/// these tests do not depend on where else it appears.)
final class InboxTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
        executionTimeAllowance = 120
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "inbox-" + name
        a.lifetime = .keepAlways
        add(a)
    }

    private func openMacSync(_ app: XCUIApplication) {
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let mac = app.buttons["connection-mac"]
        var tries = 0
        while !(mac.exists && mac.isHittable) && tries < 8 { app.swipeUp(); tries += 1 }
        let words = mac.label + " " + String(describing: mac.value ?? "")
        XCTAssertTrue(words.contains("to review"), "row says \(words)")
        mac.tap()
        XCTAssertTrue(app.navigationBars["Mac sync"].waitForExistence(timeout: 3))
    }

    private func card(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'injuries are waiting'")).firstMatch
    }

    func testReviewAndAddAll() {
        XCUIDevice.shared.appearance = .light
        let app = XCUIApplication()
        app.launchArguments = ["-demo-workout", "-demo-inbox"]
        app.launch()
        openMacSync(app)
        XCTAssertTrue(card(app).waitForExistence(timeout: 5))
        shot("01-card")
        card(app).tap()
        XCTAssertTrue(app.buttons["Add all"].waitForExistence(timeout: 5))
        sleep(1)
        shot("02-review")
        app.buttons["Add all"].tap()
        sleep(1)
        XCTAssertFalse(card(app).exists)
        app.navigationBars.buttons["Settings"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        app.tabBars.buttons["Rehab"].tap()
        XCTAssertTrue(app.staticTexts["Right hamstring strain"].waitForExistence(timeout: 5))
        shot("03-added")
    }

    func testNotNowKeepsTheCard() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo-workout", "-demo-inbox"]
        app.launch()
        openMacSync(app)
        XCTAssertTrue(card(app).waitForExistence(timeout: 5))
        card(app).tap()
        app.buttons["Not now"].tap()
        sleep(1)
        XCTAssertTrue(card(app).exists)
        app.navigationBars.buttons["Settings"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        app.tabBars.buttons["Rehab"].tap()
        sleep(1)
        XCTAssertFalse(app.staticTexts["Right hamstring strain"].exists)
    }
}
