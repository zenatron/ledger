import XCTest

/// The new purchase slip: what you usually buy fills it in, and never over a
/// figure you've typed. Saves nothing.
final class NewPurchaseUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "0"]
        app.launch()
        let add = app.buttons["New purchase"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
    }

    override func tearDown() {
        app.navigationBars.buttons["Cancel"].tap()
    }

    private func value(_ field: String) -> String { app.textFields[field].value as? String ?? "" }

    private func usual() -> XCUIElement {
        let chip = app.buttons.matching(NSPredicate(format: "label ENDSWITH 'last time'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "nothing usual above the keyboard")
        return chip
    }

    func testAUsualFillsTheSlip() {
        let chip = usual()
        let name = chip.label
        chip.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Log $'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(name.hasPrefix(value("What was it?")), "\(name) wrote \(value("What was it?"))")
        XCTAssertTrue(name.contains(value("Amount")), "\(name) wrote \(value("Amount"))")
    }

    func testAUsualKeepsTheFigureYouTyped() {
        let chip = usual()
        app.textFields["Amount"].typeText("3.21")
        chip.tap()
        XCTAssertEqual(value("Amount"), "3.21")
        XCTAssertFalse(value("What was it?").isEmpty)
    }

    func testTheButtonOpensOverAnyTabAndLeavesYouThere() {
        app.navigationBars.buttons["Cancel"].tap()
        app.buttons["Income"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Income"].waitForExistence(timeout: 10))
        app.buttons["New purchase"].tap()
        XCTAssertTrue(app.textFields["What was it?"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Income"].waitForExistence(timeout: 5), "closing the form moved to another tab")
        app.buttons["New purchase"].tap()
        XCTAssertTrue(app.textFields["What was it?"].waitForExistence(timeout: 5), "it only opened once")
    }

    func testAskingLeavesRoomForTheStamp() {
        let space = app.staticTexts["Not bought until it's stamped here"]
        XCTAssertTrue(app.buttons["Ask first"].waitForExistence(timeout: 5))
        XCTAssertFalse(space.exists)
        app.buttons["Ask first"].tap()
        XCTAssertTrue(space.waitForExistence(timeout: 5))
    }
}
