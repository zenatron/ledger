import XCTest

/// With "Face ID to show Safe to Spend" on, the figure stays masked until the
/// phone recognises you. Run with the simulator enrolled and a matching face
/// sent (scripts/ui-tests.sh does both).
final class FaceIDUITests: XCTestCase {
    func testRevealAsksForFaceID() throws {
        // Needs the host to keep sending a matching face; scripts/ui-tests.sh does.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEDGER_FACEID_MATCH"] == "1",
                          "run through scripts/ui-tests.sh to send a matching face")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "0", "-revealWithBiometrics", "<true/>"]
        app.launch()

        let hidden = app.buttons["Safe to spend, hidden. Double-tap to reveal."]
        XCTAssertTrue(hidden.waitForExistence(timeout: 10))
        hidden.tap()

        let shown = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Safe to spend, ' AND NOT (label CONTAINS 'hidden')")).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: 30), "revealed once Face ID matched")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "faceid-revealed"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Without a matching face (cancel the prompt), the figure stays masked.
    func testStaysHiddenWithoutAMatch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "0", "-revealWithBiometrics", "<true/>"]
        app.launch()

        let hidden = app.buttons["Safe to spend, hidden. Double-tap to reveal."]
        XCTAssertTrue(hidden.waitForExistence(timeout: 10))
        hidden.tap()

        // The system's prompt is SpringBoard's, not the app's.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let cancel = springboard.buttons["Cancel"]
        if cancel.waitForExistence(timeout: 8) { cancel.tap() }
        sleep(2)
        XCTAssertTrue(app.buttons["Safe to spend, hidden. Double-tap to reveal."].exists, "still masked")
    }
}
