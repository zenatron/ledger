import XCTest

/// The Income page: what's coming in, and the way through to what it's spent
/// on. Reads only; needs a development server, and skips what its household
/// has nothing to show for.
final class IncomeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "3"]
        app.launch()
    }

    /// The figure and its caption are read as one element.
    private var monthly: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Coming in each month'")).firstMatch
    }
    private var empty: XCUIElement { app.staticTexts["No income yet"] }

    /// The navigation bar is there before the figures are, so wait for something the page only says once loaded.
    private func waitForPage() throws {
        XCTAssertTrue(app.navigationBars["Income"].waitForExistence(timeout: 10))
        let oneOffs = app.staticTexts["One-offs"]
        for _ in 0..<10 where !(monthly.exists || oneOffs.exists || empty.exists) {
            _ = monthly.waitForExistence(timeout: 1)
        }
        if empty.exists { throw XCTSkip("this household has no income") }
        XCTAssertTrue(monthly.exists || oneOffs.exists, "the page didn't load")
    }

    /// Clear of the tab bar, which "hittable" alone doesn't promise. Bounded, so a missing element can't hang the run.
    private func scrollTo(_ el: XCUIElement) {
        for _ in 0..<8 {
            if el.exists && el.isHittable && el.frame.midY < app.frame.height * 0.8 { return }
            app.swipeUp(velocity: .slow)
        }
    }

    func testShowsMoneyComingIn() throws {
        try waitForPage()
        // Only one-offs are written with a "+"; a household paid only monthly has none.
        let amount = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '+'")).firstMatch
        if !app.staticTexts["One-offs"].exists && !amount.exists { throw XCTSkip("this household has no one-off income") }
        XCTAssertTrue(amount.waitForExistence(timeout: 5), "no amount coming in")
    }

    func testSpokenForLeadsToPlan() throws {
        try waitForPage()
        guard monthly.exists else { throw XCTSkip("this household has no monthly income") }
        // It follows a second request, for the plan. Development households have recurring charges, so it's always due.
        let heading = app.staticTexts["Already spoken for"]
        XCTAssertTrue(heading.waitForExistence(timeout: 8), "doesn't say what's spoken for")
        scrollTo(heading)
        XCTAssertTrue(heading.exists)

        let charges = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Charges'")).firstMatch
        XCTAssertTrue(charges.waitForExistence(timeout: 3), "no charges among what's spoken for")
        scrollTo(charges)
        charges.tap()
        XCTAssertTrue(app.navigationBars["Plan"].waitForExistence(timeout: 5), "didn't land on Plan")
    }
}
