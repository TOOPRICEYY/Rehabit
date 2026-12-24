import XCTest

/// Round three: how hard a session was, the history calendar, and a routine
/// item's target and tempo, on demo data.
final class CalendarEffortTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 240
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "cal-" + name
        a.lifetime = .keepAlways
        add(a)
    }

    private func launch(dark: Bool = false, extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-demo-workout"] + extra
        app.launch()
        app.tabBars.buttons["Train"].tap()
        return app
    }

    private func any(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func containing(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func scrollTo(_ app: XCUIApplication, _ element: XCUIElement) {
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp() }
    }

    /// Finishes the demo's workout in progress, keeping its sets.
    private func finishDemoWorkout(_ app: XCUIApplication) {
        app.buttons["Resume workout"].firstMatch.tap()
        let finish = app.navigationBars.buttons["Finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        finish.tap()
        let keep = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Keep them'")).firstMatch
        if keep.waitForExistence(timeout: 15) { keep.tap() }
    }

    /// Closes the pain questions shown after a workout, answering one if asked.
    private func closeCheckIns(_ app: XCUIApplication, answer pain: String? = nil) {
        let checks = app.navigationBars["How does it feel?"]
        XCTAssertTrue(checks.waitForExistence(timeout: 20))
        if let pain {
            any(app, "Pain \(pain)").tap()
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save'")).firstMatch.tap()
        }
        if checks.buttons["Done"].exists { checks.buttons["Done"].tap() }
        XCTAssertTrue(app.buttons["Start workout"].waitForExistence(timeout: 5))
    }

    private func openFinished(_ app: XCUIApplication, _ title: String) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        scrollTo(app, row)
        row.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
    }

    // MARK: Effort

    func testEffortAskedSavedAndEdited() {
        let app = launch()
        finishDemoWorkout(app)
        // One Session done sheet: pain first, then how hard it was, in whole numbers.
        let done = app.buttons["session-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 20))
        let seven = any(app, "Effort 7")
        for _ in 0..<4 where !(seven.exists && seven.isHittable) { app.swipeUp() }
        shot("01-effort-prompt")
        seven.tap()
        shot("02-effort-chosen")
        done.tap()

        openFinished(app, "Lower B")
        XCTAssertTrue(app.staticTexts["Effort 7 of 10"].waitForExistence(timeout: 3))
        shot("03-finished-effort")
        app.navigationBars.buttons["Edit"].tap()
        any(app, "Effort 8").tap()
        XCTAssertTrue(app.staticTexts["How hard it was: 8 of 10"].waitForExistence(timeout: 3))
        shot("04-finished-edit-effort")
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Effort 8 of 10"].waitForExistence(timeout: 3))
    }

    func testEffortSkippedInDark() {
        let app = launch(dark: true)
        finishDemoWorkout(app)
        let done = app.buttons["session-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 20))
        shot("05-effort-prompt-dark")
        done.tap()                               // nothing chosen: no effort saved
        openFinished(app, "Lower B")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Effort'")).firstMatch.exists)
        shot("06-finished-no-effort-dark")
    }

    func testEffortNotAskedWhenTurnedOff() {
        let app = launch()
        app.buttons["Settings"].firstMatch.tap()
        let toggle = app.switches["Ask how hard each session was"]
        scrollTo(app, toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        shot("07-setting-off")
        // Settings is a sheet: close it before going back to the tabs.
        app.buttons["Done"].firstMatch.tap()
        app.tabBars.buttons["Train"].tap()
        finishDemoWorkout(app)
        // The Session done sheet, without the effort question.
        XCTAssertTrue(app.navigationBars["Session done"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["How hard was it?"].exists)
        XCTAssertFalse(app.staticTexts["effort-question"].exists)
        shot("08-session-done-no-effort")
    }

    // MARK: Calendar

    /// Train in Month mode.
    private func openMonth(_ app: XCUIApplication) {
        let picker = app.segmentedControls["train-mode"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.buttons["Month"].tap()
        XCTAssertTrue(app.staticTexts["calendar-month"].waitForExistence(timeout: 5))
    }

    func testCalendarShowsDaysAndOpensAWorkout() {
        let app = launch()
        // Today gets a second session, with a pain question answered in Session done.
        finishDemoWorkout(app)
        XCTAssertTrue(app.navigationBars["Session done"].waitForExistence(timeout: 20))
        let three = any(app, "Pain 3")
        var answered = false
        if three.waitForExistence(timeout: 3) {
            three.tap()
            let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save'")).firstMatch
            if save.exists { save.tap() }
            answered = true
        }
        app.buttons["session-done"].tap()
        XCTAssertTrue(app.buttons["live-accessory"].waitForNonExistence(timeout: 5))

        openMonth(app)
        shot("10-calendar-month")

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let today = app.buttons["calendar-day-\(formatter.string(from: Date()))"]
        XCTAssertTrue(today.exists)
        let label = today.label
        XCTAssertTrue(label.contains("2 sessions"), label)
        if answered { XCTAssertTrue(label.contains("pain 3"), label) }
        // Today is chosen already: its sessions are listed under the grid.
        XCTAssertTrue(today.isSelected)
        // The session's row, not the routine's card of the same name.
        let lowerB = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lower B' AND label CONTAINS ' sets'")).firstMatch
        scrollTo(app, lowerB)
        XCTAssertTrue(lowerB.waitForExistence(timeout: 3))
        shot("11-calendar-day")
        lowerB.tap()
        XCTAssertTrue(app.navigationBars["Lower B"].waitForExistence(timeout: 5))
        shot("12-calendar-workout")
        app.navigationBars.buttons.firstMatch.tap()

        app.swipeDown(); app.swipeDown()
        app.buttons["Previous month"].tap()
        shot("13-calendar-previous")
        XCTAssertTrue(app.buttons["Next month"].isEnabled)
        app.buttons["Next month"].tap()
        XCTAssertFalse(app.buttons["Next month"].isEnabled)
    }

    func testCalendarLargeTextDark() {
        let app = launch(dark: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        // At accessibility sizes the List/Month switch sits in the list, not the bar.
        XCTAssertTrue(app.segmentedControls["train-mode"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars.segmentedControls["train-mode"].exists)
        openMonth(app)
        shot("14-calendar-large-dark")
    }

    // MARK: Routine target and tempo

    func testRoutineTargetAndTempo() {
        let app = launch()
        // The routine's card on Train opens it.
        let routine = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lower B'")).firstMatch
        XCTAssertTrue(routine.waitForExistence(timeout: 5))
        routine.tap()
        let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Goblet Squat'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()

        let target = app.textFields["routine-target"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
        target.typeText("8")
        let tempo = app.textFields["routine-tempo"]
        tempo.tap()
        tempo.typeText("3-1")
        XCTAssertTrue(app.staticTexts["routine-tempo-invalid"].waitForExistence(timeout: 3))
        shot("20-tempo-invalid")
        tempo.typeText("x0")
        // "3-1x0" is not four phases; finish writing it as one.
        tempo.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "31x0")
        let tension = app.staticTexts["routine-tension"]
        XCTAssertTrue(tension.waitForExistence(timeout: 3))
        XCTAssertEqual(tension.label, "Saved as 3-1-X-0. Time under tension 32 s a set (4 s a rep).")
        tempo.typeText("\n")
        shot("21-tempo-valid")
        XCTAssertEqual(tempo.value as? String, "3-1-X-0")

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(containing(app, "8 reps · tempo 3-1-X-0").waitForExistence(timeout: 3))
        shot("22-routine-summary")
        app.navigationBars.buttons["Save"].tap()
        routine.tap()
        XCTAssertTrue(containing(app, "tempo 3-1-X-0").waitForExistence(timeout: 3))
    }
}
