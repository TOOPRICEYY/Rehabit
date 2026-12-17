import XCTest

/// Pain in a tissue with no injury: picked on the Rehab tab, logged, listed
/// under Other body parts, and kept on its own page.
final class BodyPartPainTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 240
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "bodypart-" + name
        a.lifetime = .keepAlways
        add(a)
    }

    private func walk(dark: Bool) {
        let mode = dark ? "dark-" : "light-"
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-demo-workout"] + (dark ? ["-demo-dark"] : [])
        app.launch()
        app.tabBars.buttons["Rehab"].tap()
        let record = app.buttons["rehab-record-body-part"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Other body parts"].exists, "no card before anything is logged")
        app.scrollClear(record)
        shot(mode + "1-rehab")
        record.tap()

        XCTAssertTrue(app.navigationBars["Body part"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Left"].firstMatch.isSelected, "left is the side to start")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        shot(mode + "2-picker")
        search.tap()
        search.typeText("hamstring")
        let hamstrings = app.buttons["Hamstrings"].firstMatch
        XCTAssertTrue(hamstrings.waitForExistence(timeout: 3))
        shot(mode + "3-search")
        hamstrings.tap()

        let sheet = app.navigationBars["Log pain"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "the pain sheet follows the picker")
        XCTAssertTrue(app.staticTexts["Left hamstrings"].exists)
        XCTAssertTrue(app.buttons["record-uninjured-body-part"].exists, "another part can be added here")
        XCTAssertFalse(sheet.buttons["Save"].isEnabled, "nothing to save before a number is chosen")
        app.buttons["Pain 3"].firstMatch.tap()
        shot(mode + "4-log-pain")
        sheet.buttons["Save"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Left hamstrings'")).firstMatch
        app.scrollClear(row)
        XCTAssertTrue(row.exists, "the body part is listed")
        XCTAssertTrue(app.staticTexts["Other body parts"].exists)
        XCTAssertTrue(row.label.contains("Pain 3"), row.label)
        shot(mode + "5-card")
        row.tap()

        XCTAssertTrue(app.navigationBars["Left hamstrings"].waitForExistence(timeout: 3))
        let reading = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Pain 3'")).firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout: 3), "its page shows the reading")
        XCTAssertTrue(app.buttons["Log pain"].exists)
        XCTAssertTrue(app.buttons["Turn into an injury"].exists)
        shot(mode + "6-page")
        guard !dark else { return }

        app.buttons["Turn into an injury"].tap()
        sleep(1)
        shot(mode + "7-turn-into-injury")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Left hamstrings"].waitForExistence(timeout: 3))
        reading.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Left hamstrings"].waitForNonExistence(timeout: 5),
                      "the page closes when its last reading goes")
        XCTAssertFalse(app.staticTexts["Other body parts"].exists)
    }

    func testRecordUninjuredBodyPart() { walk(dark: false) }
    func testRecordUninjuredBodyPartDark() { walk(dark: true) }
}
