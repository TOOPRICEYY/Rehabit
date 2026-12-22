import XCTest

/// A strength session logged here and recorded by the watch: offered on Today,
/// merged after a look, with a heart rate chart, and separated again.
final class MergeTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 240
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "merge-" + name
        a.lifetime = .keepAlways
        add(a)
    }

    func testLight() { walk(dark: false) }
    func testDark() { walk(dark: true) }

    private func walk(dark: Bool) {
        let mode = dark ? "dark-" : "light-"
        let app = XCUIApplication()
        app.launchArguments = ["-demo-workout", "-demo-overlap"] + (dark ? ["-demo-dark"] : [])
        app.launch()
        let card = app.buttons["overlap-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        app.scrollClear(card)
        shot(mode + "1-today")
        card.tap()

        let merge = app.buttons["merge-confirm"].firstMatch
        XCTAssertTrue(app.navigationBars["Same visit"].waitForExistence(timeout: 5))
        sleep(1)
        shot(mode + "2-review")
        app.scrollClear(merge)
        shot(mode + "3-review-lower")
        merge.tap()
        XCTAssertTrue(app.staticTexts["Nothing left to review."].waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertFalse(card.exists, "nothing left to ask on Today")

        app.openTab("Train")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Leg day'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.scrollClear(row)
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["merged-with"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["heart-chart"].firstMatch.exists, "the heart rate chart")
        sleep(1)
        shot(mode + "4-workout")
        let right = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'right side'")).firstMatch
        app.scrollClear(right)
        XCTAssertTrue(right.exists, "the leg only the watch had was added")
        shot(mode + "5-sets")

        app.buttons["More"].firstMatch.tap()
        let separate = app.buttons["Separate from Garmin…"].firstMatch
        XCTAssertTrue(separate.waitForExistence(timeout: 3))
        separate.tap()
        app.alerts.buttons["Separate"].tap()
        for _ in 0..<3 { app.swipeDown() }
        XCTAssertFalse(app.descendants(matching: .any)["merged-with"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["heart-chart"].firstMatch.exists)
        // And merged by hand from the menu.
        app.buttons["More"].firstMatch.tap()
        app.buttons["Merge with a watch recording…"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Merge"].waitForExistence(timeout: 5))
        app.scrollClear(merge)
        merge.tap()
        XCTAssertTrue(app.descendants(matching: .any)["merged-with"].firstMatch.waitForExistence(timeout: 5))
    }

    /// Two workouts logged during one recording: the review names both.
    func testTwoLoggedInOneRecording() {
        for dark in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-demo-workout", "-demo-overlap", "-demo-overlap-two"] + (dark ? ["-demo-dark"] : [])
            app.launch()
            let card = app.buttons["overlap-card"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 10))
            app.scrollClear(card)
            card.tap()
            XCTAssertTrue(app.navigationBars["Same visit"].waitForExistence(timeout: 5))
            sleep(1)
            shot((dark ? "dark-" : "light-") + "6-two-review")
            app.swipeUp()
            sleep(1)
            shot((dark ? "dark-" : "light-") + "7-two-review-lower")
            app.terminate()
        }
    }
}
