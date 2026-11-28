import XCTest

/// The Rehab tab and the injury page after the redesign: a due check-in
/// answered from its card, and the injury page's pain chart and plan card,
/// also at a large accessibility size in dark mode.
final class RehabPageTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
        executionTimeAllowance = 240
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "rehab-" + name
        a.lifetime = .keepAlways
        add(a)
    }

    private func launch(dark: Bool = false, size: String? = nil) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-demo-workout"] + (size.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
        app.launch()
        return app
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) { app.scrollClear(element) }

    func testAnswerDueCheckInOnRehab() {
        let app = launch()
        app.tabBars.buttons["Rehab"].tap()
        let card = element(app, "checkin-card")
        XCTAssertTrue(card.waitForExistence(timeout: 5), "the session's follow-up is due on the Rehab tab")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Right after'")).firstMatch.exists
                      || app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Lower'")).firstMatch.exists,
                      "the card names the moment, not \"First reading\"")
        XCTAssertFalse(app.staticTexts["First reading"].exists)
        XCTAssertFalse(app.buttons["Unchanged"].exists, "no bottom bar")
        XCTAssertFalse(element(app, "all-same-as-last").exists, "one card: no All same as last")
        shot("01-due-card")
        XCTAssertFalse(app.buttons["checkin-save"].exists, "nothing to save before a number is chosen")
        app.buttons["Pain 2.5"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Pain 2.5"].firstMatch.isSelected)
        let save = app.buttons["checkin-save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 2))
        shot("02-chosen")
        save.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5), "the card saves itself and goes")
        // The answer is on the injury's card and its page.
        let quad = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Left quad strain'")).firstMatch
        XCTAssertTrue(quad.waitForExistence(timeout: 3))
        XCTAssertTrue(quad.label.contains("last pain 2.5"), quad.label)
        shot("03-answered")
    }

    func testInjuryPageShowsChartAndPlan() {
        let app = launch()
        app.tabBars.buttons["Rehab"].tap()
        let quad = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Left quad strain'")).firstMatch
        XCTAssertTrue(quad.waitForExistence(timeout: 5))
        XCTAssertTrue(quad.label.contains("Left side") && quad.label.contains("day "), quad.label)
        quad.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Day ' AND label CONTAINS 'since'")).firstMatch
            .waitForExistence(timeout: 3), "the header says how long since it began")
        XCTAssertTrue(app.buttons["Log pain"].exists, "Log pain is in the header")
        XCTAssertFalse(app.staticTexts["Baseline today"].exists)
        // A reading logged here is drawn on the chart.
        app.buttons["Log pain"].tap()
        XCTAssertTrue(app.navigationBars["Log pain"].waitForExistence(timeout: 3))
        app.buttons["Pain 3"].firstMatch.tap()
        app.navigationBars["Log pain"].buttons["Save"].tap()
        let chart = element(app, "pain-trend-chart")
        XCTAssertTrue(chart.waitForExistence(timeout: 5), "the pain trend chart shows")
        shot("10-injury-top")

        let addPlan = app.buttons["Add a plan"]
        reveal(addPlan, in: app)
        XCTAssertTrue(app.staticTexts["No plan yet"].exists)
        addPlan.tap()
        XCTAssertTrue(app.navigationBars["Plan"].waitForExistence(timeout: 3))
        app.buttons["Pain 3"].firstMatch.tap()
        // The plan's rehab session: a routine and how often.
        let session = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Rehab session'")).firstMatch
        for _ in 0..<6 where !(session.exists && session.isHittable) { app.swipeUp() }
        session.tap()
        let lowerB = app.buttons["Lower B"].firstMatch
        XCTAssertTrue(lowerB.waitForExistence(timeout: 3))
        lowerB.tap()
        XCTAssertTrue(app.staticTexts["Times a week"].waitForExistence(timeout: 3))
        app.navigationBars.buttons["Save"].tap()
        let sessions = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Lower B ·'")).firstMatch
        reveal(sessions, in: app)
        XCTAssertTrue(sessions.exists, "the plan card shows the rehab session and how often it was done")
        let token = app.staticTexts["Pain ≤ 3 during"]
        reveal(token, in: app)
        XCTAssertTrue(token.exists, "the plan card shows its limit as a token")
        XCTAssertTrue(app.buttons["Edit plan"].exists)
        XCTAssertTrue(element(app, "rule-check").exists, "sessions against the limits")
        shot("11-plan-card")
        XCTAssertFalse(app.buttons["Weight moved"].exists, "load and symmetry start folded")
        let load = app.buttons["Load and symmetry"]
        reveal(load, in: app)
        load.tap()
        XCTAssertTrue(app.buttons["Weight moved"].waitForExistence(timeout: 3))
    }

    func testRehabDarkAtAccessibilitySize() {
        let app = launch(dark: true, size: "UICTContentSizeCategoryAccessibilityXL")
        app.tabBars.buttons["Rehab"].tap()
        XCTAssertTrue(element(app, "checkin-card").waitForExistence(timeout: 5))
        sleep(1)
        shot("20-rehab-dark-ax3")
        XCTAssertTrue(app.buttons["Pain 0.5"].firstMatch.exists)
        reveal(app.buttons["Pain 10"].firstMatch, in: app)
        shot("21-rehab-dark-ax3-chips")
        let quad = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Left quad strain'")).firstMatch
        reveal(quad, in: app)
        shot("22-rehab-dark-ax3-card")
        quad.tap()
        sleep(1)
        shot("23-injury-dark-ax3")
        app.swipeUp()
        sleep(1)
        shot("24-injury-dark-ax3-more")
        app.swipeUp()
        sleep(1)
        shot("25-injury-dark-ax3-more")
    }
}
