import XCTest

/// Activity's "+ New budget", driven as a person would: a budget scheduled
/// for next month shows under Scheduled, then is removed again. Next month,
/// so the figures for this one are never touched.
final class BudgetUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    /// "Jan 2027": how the web labels a month a budget can start in.
    private var nextMonthLabel: String {
        let next = Calendar.current.date(byAdding: .month, value: 1, to: .now)!
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM yyyy"
        return f.string(from: next)
    }

    private func scheduledRow() -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "monthly from \(nextMonthLabel)")).firstMatch
    }

    private func scrollTo(_ el: XCUIElement) {
        var tries = 0
        while !el.isHittable && tries < 6 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.75))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.35)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
            tries += 1
        }
    }

    private func removeScheduled() {
        let row = scheduledRow()
        scrollTo(row)
        // The row's own remove button: the first "Remove" after the scheduled list's label.
        let remove = app.buttons["Remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        let q = app.buttons.matching(identifier: "Remove")
        let b = q.element(boundBy: q.count - 1)
        XCTAssertTrue(b.waitForExistence(timeout: 5))
        b.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, "scheduled budget still listed")
    }

    func testScheduleAndRemoveBudget() {
        app.launchArguments = ["-LedgerTab", "1"]
        app.launch()
        // Left by an interrupted run: clear it first.
        if scheduledRow().waitForExistence(timeout: 6) { removeScheduled() }

        let newBudget = app.buttons["+ New budget"]
        scrollTo(newBudget)
        XCTAssertTrue(newBudget.waitForExistence(timeout: 10))
        newBudget.tap()

        let amount = app.textFields["Amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        if !amount.hasFocus { amount.tap() }
        amount.typeText("123.45")

        // Starts: next month.
        let starts = app.buttons.matching(NSPredicate(format: "label CONTAINS 'This month'")).firstMatch
        XCTAssertTrue(starts.waitForExistence(timeout: 5))
        starts.tap()
        let next = app.buttons[nextMonthLabel].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 5), "no \(nextMonthLabel) in Starts")
        next.tap()

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "budget-new"
        shot.lifetime = .keepAlways
        add(shot)

        app.navigationBars.buttons["Save"].tap()
        let row = scheduledRow()
        XCTAssertTrue(row.waitForExistence(timeout: 10), "scheduled budget not listed")
        XCTAssertTrue(app.staticTexts["$123.45"].exists)

        removeScheduled()
    }
}
