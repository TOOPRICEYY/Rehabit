import XCTest

extension XCUIApplication {
    /// Scrolls up in short drags until the element is on screen and clear of
    /// the tab bar and the workout accessory above it, which cover the bottom
    /// of the screen while staying "hittable" to XCTest.
    func scrollClear(_ element: XCUIElement, tries: Int = 10) {
        let limit = frame.height * 0.7
        for _ in 0..<tries where !(element.exists && element.isHittable && element.frame.maxY < limit) {
            coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        }
    }
}

extension XCUIApplication {
    /// Taps a tab, first bringing the tab bar back if scrolling minimised it.
    func openTab(_ name: String) {
        let tab = tabBars.buttons[name]
        for _ in 0..<3 where !(tab.exists && tab.isHittable) { swipeDown() }
        tab.tap()
    }
}
