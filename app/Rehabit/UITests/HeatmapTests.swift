import XCTest

/// The Body tab with the demo data: the figures, the ranked tissues and the
/// tissue sheet. Keeps a screenshot of each state.
final class HeatmapTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
        executionTimeAllowance = 120
    }

    private func open(_ extra: [String] = ["-demo-workout"]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = extra
        app.launch()
        app.tabBars.buttons["Body"].tap()
        XCTAssertTrue(app.buttons["reading-menu"].waitForExistence(timeout: 5))
        sleep(1)
        return app
    }

    /// Chooses what the colour shows from the toolbar menu.
    private func choose(_ app: XCUIApplication, _ reading: String) {
        app.buttons["reading-menu"].tap()
        let item = app.buttons[reading].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3))
        item.tap()
        XCTAssertTrue(app.buttons["reading-menu"].label.hasSuffix(reading), app.buttons["reading-menu"].label)
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "heatmap-" + name
        a.lifetime = .keepAlways
        add(a)
    }

    private func walk(_ tag: String) {
        let app = open()
        choose(app, "Versus usual")
        shot("\(tag)-01-versus-usual")
        app.swipeUp()
        sleep(1)
        shot("\(tag)-02-ranked")
        app.swipeUp()
        sleep(1)
        shot("\(tag)-03-recovery")
        app.swipeDown(); app.swipeDown()
        choose(app, "This week")
        sleep(1)
        shot("\(tag)-04-this-week")
        choose(app, "Versus usual")
        let quad = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Left quadriceps'")).firstMatch
        if quad.waitForExistence(timeout: 3) { quad.tap() }
        XCTAssertTrue(app.otherElements["week-chart"].firstMatch.waitForExistence(timeout: 3)
                      || app.descendants(matching: .any)["week-chart"].firstMatch.exists)
        sleep(1)
        shot("\(tag)-05-detail-left-quads")
        app.swipeUp()
        sleep(1)
        shot("\(tag)-06-detail-large")
    }

    func testLight() {
        XCUIDevice.shared.appearance = .light
        walk("light")
    }

    func testDark() {
        XCUIDevice.shared.appearance = .dark
        walk("dark")
        XCUIDevice.shared.appearance = .light
    }

    /// The ranked list sits under the figures, injured first; a row opens the tissue sheet.
    func testRankedListOpensDetail() {
        XCUIDevice.shared.appearance = .light
        let app = open()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tissue-row-'"))
        let first = rows.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5), "the ranked list is on the Body tab")
        // Bring it to the upper half, clear of the workout accessory and the tab bar.
        for _ in 0..<6 where first.frame.minY > app.frame.height * 0.5 { app.swipeUp() }
        XCTAssertLessThanOrEqual(rows.count, 8, "the top eight only")
        // The demo injury is the left quad strain, so the left quadriceps come first.
        XCTAssertEqual(first.identifier, "tissue-row-quads|left")
        XCTAssertTrue(first.label.hasPrefix("Left quadriceps"), first.label)
        XCTAssertTrue(app.buttons["all-tissues"].exists)
        shot("ranked-01")
        first.tap()
        XCTAssertTrue(app.navigationBars["Left quadriceps"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any)["week-chart"].firstMatch.exists)
        shot("ranked-02-detail")
        app.buttons["Done"].tap()
        app.buttons["all-tissues"].tap()
        XCTAssertTrue(app.navigationBars["All tissues"].waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(app.cells.count, 8)
        shot("ranked-03-all")
    }

    func testStepBackAndLargestText() {
        // Five launches and about twenty-five screenshots: more than the usual two minutes.
        executionTimeAllowance = 300
        XCUIDevice.shared.appearance = .light
        let app = open()
        app.buttons["Earlier week"].tap()
        sleep(1)
        shot("week-back")
        app.terminate()
        for (name, size) in [("ax3", "UICTContentSizeCategoryAccessibilityL"), ("ax5", "UICTContentSizeCategoryAccessibilityXXXL")] {
            for dark in [false, true] {
                XCUIDevice.shared.appearance = dark ? .dark : .light
                let big = open(["-demo-workout", "-UIPreferredContentSizeCategoryName", size])
                let tag = name + (dark ? "-dark" : "")
                shot("\(tag)-01")
                for i in 2...5 {
                    big.swipeUp()
                    sleep(1)
                    shot("\(tag)-0\(i)")
                }
                let row = big.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tissue-row-'")).firstMatch
                if row.exists && row.isHittable {
                    row.tap()
                    sleep(1)
                    shot("\(tag)-06-detail")
                }
                big.terminate()
            }
        }
        XCUIDevice.shared.appearance = .light
    }

    /// A tap on a muscle or a tendon opens that tissue on that side; on the
    /// front figure the person's left is on the viewer's right, on the back on the left.
    func testTapsLandOnTheRightTissueAndSide() {
        XCUIDevice.shared.appearance = .light
        let app = open()
        func element(_ figure: String, _ label: String) -> XCUIElement {
            app.descendants(matching: .any)[figure]
                .descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        }
        for figure in ["Front of the body", "Back of the body"] {
            let tissue = figure.hasPrefix("Front") ? "quadriceps" : "hamstrings"
            let left = element(figure, "Left \(tissue)"), right = element(figure, "Right \(tissue)")
            XCTAssertTrue(left.waitForExistence(timeout: 3) && right.exists, figure)
            if figure.hasPrefix("Front") {
                XCTAssertGreaterThan(left.frame.midX, right.frame.midX, "front: the left side is on the viewer's right")
            } else {
                XCTAssertLessThan(left.frame.midX, right.frame.midX, "back: the left side is on the viewer's left")
            }
        }
        let cases = [("Front of the body", "Right quadriceps"), ("Front of the body", "Left patellar tendon"),
                     ("Front of the body", "Right patellar tendon"), ("Back of the body", "Left hamstrings"),
                     ("Back of the body", "Right achilles tendon"), ("Back of the body", "Left achilles tendon")]
        for (figure, label) in cases {
            let target = element(figure, label)
            XCTAssertTrue(target.waitForExistence(timeout: 3), label)
            guard target.exists else { continue }
            target.tap()
            XCTAssertTrue(app.navigationBars[label].waitForExistence(timeout: 3), "a tap on \(label) opens \(label)")
            if app.buttons["Done"].exists { app.buttons["Done"].tap() }
            sleep(1)
        }
    }

    func testEmpty() {
        XCUIDevice.shared.appearance = .light
        _ = open(["-demo-empty"])
        shot("empty")
    }
}
