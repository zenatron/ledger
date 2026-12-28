import XCTest

/// Pulling to refresh moves the list and nothing above it, however long the
/// pull is held. A pull still held when the answer came used to leave the
/// spinner running for good, which XCTest sees as an app that never rests.
final class LedgerMotionUITests: XCTestCase {
    func testPullingLeavesTheBarWhereItIs() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "0"]
        app.launch()
        let till = app.buttons["Safe to spend, hidden. Double-tap to reveal."]
        XCTAssertTrue(till.waitForExistence(timeout: 15))
        till.tap()
        let bar = app.searchFields.firstMatch
        let rest = bar.frame.minY
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        for hold in [0, 1.5] {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: hold)
            sleep(2)
            let started = Date()
            XCTAssertEqual(bar.frame.minY, rest, accuracy: 1, "the search bar moved after a pull held for \(hold)s")
            app.buttons["Hide the amount"].tap()
            till.tap()
            XCTAssertLessThan(Date().timeIntervalSince(started), 30, "the refresh never finished")
        }
    }
}
