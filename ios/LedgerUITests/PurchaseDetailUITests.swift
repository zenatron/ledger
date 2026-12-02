import XCTest

/// The purchase page's own actions, driven as a person would: ask first,
/// mark it as bought for a different amount, record a refund, then remove
/// the entry (which takes its refund with it). Named "UITest …" and gone at
/// the end; a leftover from an interrupted run is removed first.
final class PurchaseDetailUITests: XCTestCase {
    private var app: XCUIApplication!
    private let tag = String(Int.random(in: 1000...9999))

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func leftovers() -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'UITest lamp'")) // originals, not "Refund: …"
    }

    private func scrollTo(_ el: XCUIElement) {
        var tries = 0
        while !el.isHittable && tries < 8 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.75))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.35)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
            tries += 1
        }
    }

    private func confirm(_ label: String) {
        let q = app.buttons.matching(identifier: label)
        _ = q.firstMatch.waitForExistence(timeout: 5)
        q.element(boundBy: q.count - 1).tap()
    }

    private func removeOpenPurchase() {
        let remove = app.buttons["Remove this entry"]
        scrollTo(remove)
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "no Remove this entry")
        remove.tap()
        confirm("Remove")
    }

    private func type(_ field: XCUIElement, _ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 5), "missing \(field)")
        field.tap()
        field.typeText(text)
    }

    func testAskBuyRefundRemove() {
        app.launchArguments = ["-LedgerTab", "0"]
        app.launch()

        var n = 0
        while leftovers().firstMatch.waitForExistence(timeout: 4) && n < 4 {
            leftovers().firstMatch.tap()
            removeOpenPurchase()
            n += 1
        }

        let name = "UITest lamp \(tag)"
        app.buttons["New purchase"].tap()
        let ask = app.buttons["Ask first"]
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        ask.tap()
        type(app.textFields["Amount"], "40")
        type(app.textFields["What was it?"], name)
        app.navigationBars.buttons["Ask"].tap()

        // The owner asks no one, so it is approved straight away and waits to be bought.
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "new purchase not in the ledger")
        row.tap()

        let final = app.textFields["Final amount"]
        scrollTo(final)
        XCTAssertTrue(final.waitForExistence(timeout: 8), "no Mark as bought")
        final.tap()
        final.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "38")
        let completeButton = app.buttons["Complete purchase"]
        scrollTo(completeButton)
        completeButton.tap()
        XCTAssertTrue(app.staticTexts["COMPLETED"].waitForExistence(timeout: 10), "not marked as bought")
        XCTAssertTrue(app.staticTexts["$38.00"].exists)

        let refund = app.textFields["Refund amount"]
        scrollTo(refund)
        refund.tap()
        refund.typeText("5")
        app.buttons["Record"].tap()

        // A refund is an entry of its own in the ledger, named after the original.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let refundRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Refund: \(name)")).firstMatch
        XCTAssertTrue(refundRow.waitForExistence(timeout: 10), "refund not in the ledger")

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "purchase-refunded"
        shot.lifetime = .keepAlways
        add(shot)

        // Removing the original takes its refund with it.
        row.tap()
        removeOpenPurchase()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, "purchase still in the ledger")
        XCTAssertFalse(refundRow.exists, "refund outlived its purchase")
    }
}
