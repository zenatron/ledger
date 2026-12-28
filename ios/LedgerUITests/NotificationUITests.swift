import XCTest

/// Tapping a notification opens its purchase, with the app in the background
/// and with it closed. The push has to come from the Mac: scripts/ui-tests.sh
/// sends it when this test says it is ready.
final class NotificationUITests: XCTestCase {
    func testOpensThePurchaseFromTheBackground() throws { try open(closed: false) }
    func testOpensThePurchaseFromCold() throws { try open(closed: true) }

    private func open(closed: Bool) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEDGER_PUSH_TEST"] == "1",
                          "run through scripts/ui-tests.sh, which sends the notification")
        continueAfterFailure = false
        let app = XCUIApplication()
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.launchArguments = ["-LedgerTab", "0"]
        app.launch()
        let allow = board.buttons["Allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        XCTAssertTrue(app.navigationBars["Ledger"].waitForExistence(timeout: 15))
        if closed { app.terminate() } else { XCUIDevice.shared.press(.home) }
        print("READY-FOR-PUSH")
        let banner = board.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'UITest push'")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 30), "no notification came")
        banner.tap()
        XCTAssertTrue(app.navigationBars.buttons["Back"].waitForExistence(timeout: 15)
            || app.buttons["Approve"].waitForExistence(timeout: 5), "the purchase didn't open")
        sleep(3)
        XCTAssertEqual(app.state, .runningForeground, "the app went away")
    }
}
