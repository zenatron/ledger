import XCTest

/// A request waiting on you: who is asking, what a yes would leave, and that
/// both answers are in reach. Reads only: Deny is opened and cancelled. Needs a
/// request waiting on the signed-in member, and is skipped without one.
final class RequestUITests: XCTestCase {
    func testRequestSaysWhatApprovingDoes() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "0"]
        app.launch()

        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'asked today' OR label CONTAINS ' · waiting '")).firstMatch
        guard row.waitForExistence(timeout: 10) else { throw XCTSkip("nothing is waiting on this member") }
        row.tap()

        let approve = app.buttons["Approve"]
        XCTAssertTrue(approve.waitForExistence(timeout: 8), "no Approve")
        XCTAssertTrue(approve.isHittable)
        XCTAssertFalse(app.buttons["New purchase"].isHittable, "the new purchase button crowds the answers")

        let all = app.descendants(matching: .any)
        XCTAssertTrue(all.matching(NSPredicate(format: "label CONTAINS 'is asking for'")).firstMatch.exists, "doesn't say who is asking")
        // Development households have budgets, so a yes always has a consequence to state.
        let effect = all.matching(NSPredicate(format: "label CONTAINS 'Approving leaves' OR label CONTAINS 'Approving goes'")).firstMatch
        XCTAssertTrue(effect.waitForExistence(timeout: 5), "doesn't say what approving does")
        XCTAssertLessThanOrEqual(effect.frame.maxY, approve.frame.minY, "the buttons cover what approving does")

        app.buttons["Deny"].tap()
        let alert = app.alerts["Deny this request?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(approve.waitForExistence(timeout: 5), "still undecided")
    }
}
