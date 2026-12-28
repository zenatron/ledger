import XCTest

/// Signing out and back in through the real flow: the system sign-in sheet,
/// your server's page, choosing the workspace, and back into the app with a
/// fresh token. Run against a dev server (DEV_MODE signs the page in).
///
/// Also how the simulator gets a token with the `admin` scope that the
/// settings screens need; scripts/ui-tests.sh runs it first.
final class SignInUITests: XCTestCase {
    func testSignOutAndBackIn() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "0"]
        app.launch()

        let gear = app.buttons["Settings"]
        if gear.waitForExistence(timeout: 10) {
            gear.tap()
            let signOut = app.buttons["Sign out"].firstMatch
            XCTAssertTrue(signOut.waitForExistence(timeout: 5))
            signOut.tap()
            let confirm = app.buttons.matching(identifier: "Sign out")
            XCTAssertTrue(confirm.firstMatch.waitForExistence(timeout: 5))
            confirm.element(boundBy: confirm.count - 1).tap()
        }

        let signIn = app.buttons["Sign in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 10), "the sign-in screen")
        let field = app.textFields.firstMatch
        if let v = field.value as? String, v.isEmpty || v == "ledger.example.com" {
            field.tap()
            field.typeText("http://localhost:5174")
        }
        signIn.tap()

        // "Ledger" wants to use "localhost" to sign in.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Continue"]
        if allow.waitForExistence(timeout: 10) { allow.tap() }

        // The server's page, in the sign-in sheet.
        let go = app.webViews.buttons["Continue to the app"].firstMatch
        XCTAssertTrue(go.waitForExistence(timeout: 20), "the server's sign-in page")
        // It waits for its own script before it can be pressed.
        let ready = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: go)
        wait(for: [ready], timeout: 20)
        go.tap()

        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20), "back in, signed in")
    }
}
