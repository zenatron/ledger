import XCTest

/// Searching the ledger with a token, as Mail and Photos do: typing part of a
/// category offers it as a filter, and picking it narrows the list to it.
/// Reads only; relies on the dev data's grocery and dining purchases.
final class LedgerSearchUITests: XCTestCase {
    func testCategoryTokenNarrowsTheLedger() {
        let app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "0"]
        app.launch()

        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("gro")

        // Ends with: the rows behind say their category too, but end with an amount.
        let suggestion = app.buttons.matching(NSPredicate(format: "label ENDSWITH 'Groceries'")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5), "no Groceries suggestion")
        suggestion.tap()

        let grocery = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sourdough and coffee'")).firstMatch
        XCTAssertTrue(grocery.waitForExistence(timeout: 10), "grocery purchase missing")
        // A dining purchase from the same day is filtered out.
        let dining = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tally'")).firstMatch
        XCTAssertFalse(dining.exists, "dining purchase still listed")

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "ledger-token"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
