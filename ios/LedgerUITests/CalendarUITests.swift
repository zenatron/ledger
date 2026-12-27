import XCTest

/// The scheduled calendar: turning the pad, coming back to today, ordering
/// what's upcoming, opening a day. Reads only; needs a development server
/// whose household has at least one monthly charge.
final class CalendarUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "2", "-LedgerPlan", "calendar"]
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
        XCTAssertFalse(today.exists, "this month already")

        next.tap()
        XCTAssertTrue(today.waitForExistence(timeout: 5), "didn't turn to next month")

        order("By amount")
        order("By name")
        order("By date")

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
}
