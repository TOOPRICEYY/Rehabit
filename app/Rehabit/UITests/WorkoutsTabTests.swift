import XCTest

/// The Train tab: deleting from the history with a confirmation and Undo, the
/// week's numbers, List and Month, and swiping between months, on demo data.
/// (The overlap card and the recovery card moved to Today.)
final class WorkoutsTabTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
        executionTimeAllowance = 230
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "workouts-" + name
        a.lifetime = .keepAlways
        add(a)
    }

    private func launch(_ extra: [String] = [], dark: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-demo-workout"] + extra
        app.launch()
        app.tabBars.buttons["Train"].tap()
        return app
    }

    private func element(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Scrolls the list until the element can be tapped.
    private func reveal(_ app: XCUIApplication, _ item: XCUIElement, swipes: Int = 6) {
        var left = swipes
        while (!item.exists || !item.isHittable) && left > 0 {
            app.swipeUp()
            left -= 1
        }
    }

    func testDeleteAndUndo() {
        let app = launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Push day'")).firstMatch
        reveal(app, row)
        XCTAssertTrue(row.isHittable)
        row.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        shot("01-swipe")
        delete.tap()
        XCTAssertTrue(app.staticTexts["Delete Push day?"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["It is kept in Recently deleted for 30 days."].exists)
        shot("02-confirm")
        app.alerts.buttons["Delete"].tap()

        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Deleted Push day"].exists)
        XCTAssertFalse(row.exists)
        shot("03-undo-banner")
        undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        XCTAssertFalse(undo.exists)
        shot("04-restored")

        // Deleted again and left alone, the banner goes after a few seconds.
        reveal(app, row)
        row.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: undo)
        wait(for: [gone], timeout: 10)
        shot("05-banner-gone")
    }

    func testWeekStatsAndRows() {
        let app = launch(["-demo-activity"])
        let stats = app.descendants(matching: .any)["train-week-stats"]
        reveal(app, stats)
        XCTAssertTrue(stats.waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, containing: "working sets").exists)
        XCTAssertTrue(element(app, containing: "volume").exists)
        // No effort given yet this week, so no session load.
        XCTAssertFalse(element(app, containing: "session load").exists)
        let lowerA = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lower A'")).firstMatch
        reveal(app, lowerA)
        XCTAssertTrue(lowerA.label.contains("exercises,"), lowerA.label)
        XCTAssertTrue(lowerA.label.contains("sets"), lowerA.label)
        shot("20-list")
        // An activity has nothing to repeat.
        let run = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Morning Run'")).firstMatch
        reveal(app, run)
        run.swipeRight()
        XCTAssertFalse(app.buttons["Repeat"].waitForExistence(timeout: 2))
    }

    func testListMonthAndSwipe() {
        let app = launch()
        let picker = app.segmentedControls["train-mode"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.buttons["Month"].tap()
        let month = app.staticTexts["calendar-month"]
        XCTAssertTrue(month.waitForExistence(timeout: 3))
        let thisMonth = month.label
        XCTAssertFalse(app.buttons["Next month"].isEnabled, "no months to come")

        // Today is chosen to begin with: its sessions show under the grid.
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let today = app.buttons["calendar-day-\(formatter.string(from: Date()))"]
        XCTAssertTrue(today.exists)
        XCTAssertTrue(today.isSelected, "today is chosen by default")
        XCTAssertTrue(app.staticTexts["Today"].exists || app.staticTexts["TODAY"].exists)
        let tomorrow = app.buttons["calendar-day-\(formatter.string(from: Date().addingTimeInterval(86_400)))"]
        if tomorrow.exists {
            tomorrow.tap()
            XCTAssertFalse(tomorrow.isSelected, "days to come cannot be chosen")
            XCTAssertTrue(today.isSelected)
        }
        shot("30-month")

        // The legend is behind the (i).
        app.buttons["calendar-legend"].tap()
        XCTAssertTrue(app.staticTexts["Highest pain answered"].waitForExistence(timeout: 3))
        shot("31-legend")
        app.tap()
        sleep(1)
        if app.staticTexts["Highest pain answered"].exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        }

        // Swipe right for the month before, left to come back.
        let grid = app.descendants(matching: .any)["calendar-grid"]
        XCTAssertTrue(grid.exists)
        grid.swipeRight()
        XCTAssertTrue(month.waitForExistence(timeout: 3))
        let deadline = Date().addingTimeInterval(3)
        while month.label == thisMonth && Date() < deadline { usleep(200_000) }
        XCTAssertNotEqual(month.label, thisMonth, "swiping right shows the month before")
        XCTAssertTrue(app.buttons["Next month"].isEnabled)
        shot("32-previous-month")
        grid.swipeLeft()
        let back = Date().addingTimeInterval(3)
        while month.label != thisMonth && Date() < back { usleep(200_000) }
        XCTAssertEqual(month.label, thisMonth)
        // No further: this is the latest month.
        grid.swipeLeft()
        sleep(1)
        XCTAssertEqual(month.label, thisMonth)

        picker.buttons["List"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["train-week-stats"].waitForExistence(timeout: 3))
    }

    func testSearchOpensExerciseHistory() {
        let app = launch()
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 3) { app.swipeDown() }
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("calf")
        let calf = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Single-Leg Calf Raise'")).firstMatch
        XCTAssertTrue(calf.waitForExistence(timeout: 3))
        shot("40-search")
        calf.tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Single-Leg Calf Raise'")).firstMatch
            .waitForExistence(timeout: 5))
    }

    func testLargeTextDark() {
        let app = launch(["-demo-activity", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
                         dark: true)
        sleep(1)
        shot("50-ax3-dark-list")
        app.swipeUp()
        shot("51-ax3-dark-list-more")
        app.swipeDown(); app.swipeDown()
        app.segmentedControls["train-mode"].buttons["Month"].tap()
        sleep(1)
        shot("52-ax3-dark-month")
        app.swipeUp()
        shot("53-ax3-dark-month-day")
    }
}
