import XCTest

/// The pad on the Plan page: turning it, coming back to today, opening a day;
/// then ordering the charges below. Reads only; needs a development server
/// whose household has at least one monthly charge.
final class CalendarUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "2"]
        app.launch()
    }

    private func order(_ label: String) {
        let menu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Order, '")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "missing the order menu")
        menu.tap()
        let choice = app.buttons[label].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "missing \(label)")
        choice.tap()
        XCTAssertTrue(app.buttons["Order, \(label)"].waitForExistence(timeout: 5), "didn't switch to \(label)")
    }

    func testTurnMonthsAndOrder() {
        let next = app.buttons["Next month"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        let today = app.buttons["Today"]
        // Late in a month with nothing left in it, the pad opens on the next.
        if today.exists {
            today.tap()
            XCTAssertTrue(today.waitForNonExistence(timeout: 5), "didn't come back to this month")
        }

        next.tap()
        XCTAssertTrue(today.waitForExistence(timeout: 5), "didn't turn to next month")

        // A day with something on it opens as a sheet.
        let day = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "[A-Z][a-z]+ [0-9]+, .* out")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5), "no day with a bill on it")
        let title = day.label.components(separatedBy: ",")[0]
        day.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), "missing the sheet for \(title)")
        app.navigationBars[title].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        XCTAssertTrue(app.navigationBars[title].waitForNonExistence(timeout: 5), "the day's sheet didn't close")

        XCTAssertTrue(today.waitForExistence(timeout: 5))
        today.tap()
        XCTAssertTrue(today.waitForNonExistence(timeout: 5), "didn't come back to this month")

        app.buttons["Previous month"].tap()
        XCTAssertTrue(today.waitForExistence(timeout: 5), "didn't turn back a month")
    }

    func testOrderCharges() {
        app.terminate()
        app.launchArguments += ["-LedgerPlan", "charges"]
        app.launch()
        order("By amount")
        order("By category")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' a month'")).firstMatch.exists, "no category subtotals")
        order("By date")
    }
}
