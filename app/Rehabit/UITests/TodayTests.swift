import XCTest

/// The Today screen: the week, what to start, what is due, and what is outside usual.
final class TodayTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 200
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "today-" + name
        a.lifetime = .keepAlways
        add(a)
    }

    func testTodayShowsTheWeekAndResumes() {
        XCUIDevice.shared.appearance = .light
        let app = XCUIApplication()
        app.launchArguments = ["-demo-workout", "-demo-activity"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["week-strip"].exists)
        shot("01-light")
        // The workout in progress sits above the tab bar and opens the live screen.
        let resume = app.buttons["Resume workout"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 3))
        resume.tap()
        XCTAssertTrue(app.staticTexts["Goblet Squat (Dumbbell)"].waitForExistence(timeout: 5))
        shot("02-live")
    }

    func testTodayEmptyStartsAWorkout() {
        XCUIDevice.shared.appearance = .dark
        let app = XCUIApplication()
        app.launchArguments = ["-demo-empty"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Start your first workout"].waitForExistence(timeout: 5))
        shot("03-empty-dark")
        app.buttons["Start"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.buttons["Finish"].waitForExistence(timeout: 5))
        XCUIDevice.shared.appearance = .light
    }

    func testTodayLargeText() {
        XCUIDevice.shared.appearance = .light
        let app = XCUIApplication()
        app.launchArguments = ["-demo-workout", "-demo-activity", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        shot("04-large")
        app.swipeUp()
        shot("05-large-scrolled")
    }
}
