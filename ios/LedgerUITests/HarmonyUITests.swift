import XCTest

/// Harmony answers from the server, hands a sentence to the new purchase form,
/// and opens the screen it names. Nothing is saved: the form is cancelled.
final class HarmonyUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "0"]
        app.launch()
    }

    private func openHarmony() {
        let b = app.buttons["Ask Harmony"].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 10))
        b.tap()
        XCTAssertTrue(app.navigationBars["Harmony"].waitForExistence(timeout: 5))
    }

    private func ask(_ q: String) {
        let field = app.textFields["Ask Harmony…"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(q)
        app.buttons["Ask"].tap()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testAnswersASuggestedQuestion() {
        openHarmony()
        app.buttons["How much is safe to spend?"].tap()
        let answer = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Free to spend'")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 15))
        shot("harmony-answer")
    }

    func testLogAPurchaseOpensTheFilledForm() {
        openHarmony()
        ask("log 23 on lunch at Chipotle")
        let open = app.buttons["Open the new purchase form"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        shot("harmony-log")
        open.tap()
        let merchant = app.textFields["Store or vendor"]
        let filled = NSPredicate { _, _ in (merchant.value as? String) == "Chipotle" }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: filled, object: nil)], timeout: 15), .completed)
        XCTAssertEqual(app.textFields["Amount"].value as? String, "23")
        shot("harmony-filled-form")
        app.navigationBars.buttons["Cancel"].tap()
    }

    func testOpensTheScreenItNames() {
        openHarmony()
        ask("go to income")
        let open = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open Income'")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        XCTAssertTrue(app.navigationBars["Income"].waitForExistence(timeout: 10), "didn't land on Income")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Coming in each month'")).firstMatch
            .waitForExistence(timeout: 10), "the page didn't load")
    }

    func testStartsANewConversation() {
        openHarmony()
        XCTAssertFalse(app.buttons["New conversation"].exists)
        ask("go to income")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open Income'")).firstMatch
            .waitForExistence(timeout: 15))
        XCTAssertTrue(app.textFields["Ask a follow-up…"].exists)
        app.buttons["New conversation"].tap()
        XCTAssertTrue(app.staticTexts["Ask about your money"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["New conversation"].exists)
    }
}
