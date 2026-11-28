import XCTest

/// One look at each tab and the live workout in dark mode.
final class DarkPassTests: XCTestCase {
    override func setUp() { continueAfterFailure = true; executionTimeAllowance = 240 }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "dark-" + name
        a.lifetime = .keepAlways
        add(a)
    }

    func testDarkTabs() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo-workout", "-demo-activity", "-demo-dark"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 10))
        shot("1-today")
        for tab in ["Train", "Rehab", "Body"] {
            app.tabBars.buttons[tab].tap()
            sleep(2)
            shot("2-" + tab.lowercased())
        }
        app.tabBars.buttons["Rehab"].tap()
        let quad = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Left quad strain'")).firstMatch
        if quad.waitForExistence(timeout: 5) { quad.tap(); sleep(2); shot("3-injury") }
        app.buttons["Resume workout"].firstMatch.tap()
        sleep(2)
        shot("4-live")
    }
}
