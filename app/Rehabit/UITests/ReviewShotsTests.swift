import XCTest

/// Screens changed by the Dec 21 review, in light and dark, on demo data.
/// The pictures are kept in the result bundle for a person to look at.
final class ReviewShotsTests: XCTestCase {
    override func setUp() { continueAfterFailure = true; executionTimeAllowance = 300 }

    private func shot(_ name: String, _ dark: Bool) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = (dark ? "dark-" : "light-") + name
        a.lifetime = .keepAlways
        add(a)
    }

    func testLight() { pass(dark: false) }
    func testDark() { pass(dark: true) }

    private func pass(dark: Bool) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo-workout", "-demo-steps"] + (dark ? ["-demo-dark"] : [])
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 10))

        // The live workout: expected pain open, the step after a strain, the leg press step.
        app.buttons["Resume workout"].firstMatch.tap()
        let expected = app.descendants(matching: .any)["expected-pain"].firstMatch
        XCTAssertTrue(expected.waitForExistence(timeout: 5), "expected-pain section")
        expected.tap()
        sleep(1)
        shot("1-expected-pain", dark)
        expected.tap()
        let sinceStrain = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'strain'")).firstMatch
        app.scrollClear(sinceStrain)
        XCTAssertTrue(sinceStrain.exists, "a line comparing with the best since the strain")
        shot("2-after-strain", dark)
        let legPress = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '49 lb above'")).firstMatch
        app.scrollClear(legPress, tries: 20)
        XCTAssertTrue(legPress.exists, "the leg press line")
        shot("3-leg-press-step", dark)
        app.buttons["Minimise"].firstMatch.tap()

        // Rehab: every site, then one injury's load and pain panels.
        app.openTab("Rehab")
        let all = app.buttons["all-sites-link"].firstMatch
        app.scrollClear(all)
        XCTAssertTrue(all.waitForExistence(timeout: 5), "every-site link")
        all.tap()
        XCTAssertTrue(app.navigationBars["Every site"].waitForExistence(timeout: 5))
        sleep(1)
        shot("4-every-site", dark)
        app.swipeUp()
        sleep(1)
        shot("5-every-site-lower", dark)
        app.navigationBars.buttons.firstMatch.tap()
        let quad = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Left quad strain'")).firstMatch
        app.swipeDown()
        XCTAssertTrue(quad.waitForExistence(timeout: 5))
        quad.tap()
        sleep(2)
        shot("6-injury", dark)
        app.swipeUp()
        sleep(1)
        shot("7-injury-pain", dark)
        let loadLink = app.buttons["Load and symmetry"].firstMatch
        app.scrollClear(loadLink)
        XCTAssertTrue(loadLink.exists, "load and symmetry link")
        loadLink.tap()
        sleep(2)
        shot("8-load-and-pain", dark)
        app.swipeUp()
        sleep(1)
        shot("9-load-and-pain-lower", dark)
    }
}
