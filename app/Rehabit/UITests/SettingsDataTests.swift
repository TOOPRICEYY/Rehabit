import XCTest

/// Settings on demo data: saving a body weight and seeing it on the chart,
/// recently deleted workouts, the spreadsheet export, and the Apple Health page.
final class SettingsDataTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
        executionTimeAllowance = 240
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "settings-" + name
        a.lifetime = .keepAlways
        add(a)
    }

    private func launch(dark: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-demo-workout"]
        app.launch()
        return app
    }

    /// Swipes the screen up until the element can be tapped, a few times at most.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        var tries = 0
        while !(element.exists && element.isHittable) && tries < 8 {
            app.swipeUp()
            tries += 1
        }
    }

    private func openSettings(_ app: XCUIApplication) {
        app.buttons["Settings"].firstMatch.tap()
        // A swipe left open takes the first tap to close; tap again if needed.
        if !app.navigationBars["Settings"].waitForExistence(timeout: 2) { app.buttons["Settings"].firstMatch.tap() }
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3))
    }

    private func row(_ app: XCUIApplication, _ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// A row's label and value together, however SwiftUI splits them.
    private func says(_ element: XCUIElement) -> String {
        element.label + " " + String(describing: element.value ?? "")
    }

    /// Scrolls up, then down, until the element can be tapped.
    private func find(_ element: XCUIElement, in app: XCUIApplication) {
        var tries = 0
        while !(element.exists && element.isHittable) && tries < 6 { app.swipeUp(); tries += 1 }
        tries = 0
        while !(element.exists && element.isHittable) && tries < 8 { app.swipeDown(); tries += 1 }
    }

    func testBodyweightIsSavedAndCharted() {
        let app = launch()
        openSettings(app)
        shot("00-settings")
        row(app, "Body weight").tap()
        let field = app.textFields["Body weight in pounds"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        shot("01-before")
        field.tap()
        field.typeText("170")
        app.buttons["Save body weight for today"].tap()
        XCTAssertTrue(app.staticTexts["Saved 170 lb for today."].waitForExistence(timeout: 3))
        let chart = app.otherElements["Body weight chart, last 90 days"].firstMatch
        let anyChart = chart.exists ? chart : app.descendants(matching: .any)["Body weight chart, last 90 days"].firstMatch
        XCTAssertTrue(anyChart.waitForExistence(timeout: 3))
        XCTAssertTrue(String(describing: anyChart.value ?? "").contains("170 lb"), "chart says \(String(describing: anyChart.value))")
        sleep(1)
        shot("02-saved-and-charted")

        // Back in Settings the row shows the weight, and in kilograms once the unit changes.
        app.navigationBars.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(row(app, "Body weight").waitForExistence(timeout: 3))
        XCTAssertTrue(says(row(app, "Body weight")).contains("170 lb"), "row says \(says(row(app, "Body weight")))")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unit'")).firstMatch.tap()
        let kg = app.buttons["kg"].firstMatch
        if kg.waitForExistence(timeout: 2) { kg.tap() }
        sleep(1)
        XCTAssertTrue(says(row(app, "Body weight")).contains("kg"), "row says \(says(row(app, "Body weight")))")
        shot("03-in-kg")
    }

    func testRecentlyDeletedAndRestore() {
        let app = launch()
        // Delete one workout if the history offers it; the screen is checked either way.
        app.tabBars.buttons["Train"].tap()
        let workout = app.buttons.matching(NSPredicate(format: "label CONTAINS ' sets'")).firstMatch
        if workout.waitForExistence(timeout: 3) {
            reveal(workout, in: app)
            workout.swipeLeft()
            let delete = app.buttons["Delete"].firstMatch
            if delete.waitForExistence(timeout: 2) { delete.tap() }
        }
        sleep(1)

        openSettings(app)
        let link = row(app, "Recently deleted")
        reveal(link, in: app)
        XCTAssertTrue(link.exists)
        shot("10-data")
        link.tap()
        XCTAssertTrue(app.navigationBars["Recently deleted"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Kept for 30 days."].exists)
        sleep(1)
        shot("11-recently-deleted")
        let restore = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Restore '")).firstMatch
        if restore.exists {
            restore.tap()
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'is back in your workouts.'")).firstMatch
                .waitForExistence(timeout: 3))
            XCTAssertTrue(app.staticTexts["Nothing deleted"].waitForExistence(timeout: 3))
            sleep(1)
            shot("12-restored")
            // Back in Settings the count is read again.
            app.navigationBars.buttons["Settings"].firstMatch.tap()
            XCTAssertTrue(says(row(app, "Recently deleted")).contains("None"), "row says \(says(row(app, "Recently deleted")))")
        }
    }

    func testExportSpreadsheet() {
        let app = launch()
        openSettings(app)
        let share = row(app, "Export spreadsheet (CSV)")
        reveal(share, in: app)
        XCTAssertTrue(share.exists)
        XCTAssertTrue(row(app, "Export everything (JSON)").exists)
        sleep(1)
        shot("20-export")
        share.tap()
        // The system share sheet, with the file's name or its actions.
        let sheet = app.otherElements["ActivityListView"].firstMatch
        let copy = app.buttons.matching(NSPredicate(format: "label IN {'Copy', 'Save to Files'}")).firstMatch
        let shown = sheet.waitForExistence(timeout: 10) || copy.waitForExistence(timeout: 5)
        sleep(2)
        shot("21-share-sheet")
        XCTAssertTrue(shown, "the share sheet did not appear")
    }

    /// Settings → Connections → Apple Health in demo mode: the status line and
    /// the Connect action, with nothing connected.
    func testAppleHealthPageShowsStatus() {
        let app = launch()
        openSettings(app)
        let health = app.buttons["connection-health"]
        reveal(health, in: app)
        XCTAssertTrue(health.exists)
        for id in ["connection-garmin", "connection-hevy", "connection-mac"] {
            let other = app.buttons[id]
            reveal(other, in: app)
            XCTAssertTrue(other.exists, "\(id) is missing")
        }
        shot("40-connections")
        reveal(health, in: app)
        if !health.isHittable { app.swipeDown() }
        health.tap()
        XCTAssertTrue(app.navigationBars["Apple Health"].waitForExistence(timeout: 3))
        let status = app.descendants(matching: .any)["health-status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 3))
        let words = says(status)
        XCTAssertTrue(["Not connected", "Connected", "Updated", "Not updated"].contains { words.contains($0) }, "status says \(words)")
        if words.contains("Not connected") {
            XCTAssertTrue(app.buttons["Connect"].exists)
        } else {
            XCTAssertTrue(app.buttons["Refresh now"].exists)
            XCTAssertTrue(app.staticTexts["step-weighting"].exists)
        }
        sleep(1)
        shot("41-apple-health")
    }

    func testDarkModeAndLargeText() {
        let app = XCUIApplication()
        XCUIDevice.shared.appearance = .dark
        app.launchArguments = ["-demo-workout", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        XCUIDevice.shared.appearance = .dark
        sleep(2)
        openSettings(app)
        sleep(1)
        shot("30-dark-large")
        let health = app.buttons["connection-health"]
        reveal(health, in: app)
        sleep(1)
        shot("31-dark-large-connections")
        app.swipeUp()
        sleep(1)
        shot("32-dark-large-data")
        find(health, in: app)
        health.tap()
        XCTAssertTrue(app.navigationBars["Apple Health"].waitForExistence(timeout: 3))
        sleep(1)
        shot("33-dark-large-apple-health")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3))
        let mac = app.buttons["connection-mac"]
        find(mac, in: app)
        mac.tap()
        XCTAssertTrue(app.navigationBars["Mac sync"].waitForExistence(timeout: 3))
        sleep(1)
        shot("34-dark-large-mac-sync")
        XCUIDevice.shared.appearance = .light
    }
}
