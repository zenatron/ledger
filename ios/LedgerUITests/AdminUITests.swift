import XCTest

/// The settings that used to be web-only, done from the phone. Each test puts
/// back what it changed. Needs a token with the admin scope: run
/// SignInUITests first (scripts/ui-tests.sh does).
final class AdminUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ extra: [String] = []) {
        app.launchArguments = ["-LedgerTab", "0"] + extra
        app.launch()
    }

    private func openSettings() {
        let gear = app.buttons["Settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    private func open(_ title: String) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        var tries = 0
        while !row.isHittable && tries < 8 { app.swipeUp(velocity: .slow); tries += 1 }
        row.tap()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// Replace a text field's whole value: the cursor goes to the end first,
    /// where a tap in the middle would leave it mid-number.
    private func replace(_ field: XCUIElement, with text: String) {
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        let current = (field.value as? String) ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2) + text)
    }

    private func waitGone(_ el: XCUIElement, _ timeout: TimeInterval = 10) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: el)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: timeout), .completed)
    }

    private func confirm(_ label: String) {
        let q = app.buttons.matching(identifier: label)
        XCTAssertTrue(q.firstMatch.waitForExistence(timeout: 5))
        q.element(boundBy: q.count - 1).tap()
    }

    func testAdvancedSavesAndRestores() {
        launch()
        openSettings()
        open("Advanced")
        let stale = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Stale after'")).firstMatch
        XCTAssertTrue(stale.waitForExistence(timeout: 10))
        let before = stale.label
        app.steppers.firstMatch.buttons["Increment"].tap()
        app.navigationBars.buttons["Save"].tap()
        sleep(2)
        shot("advanced")
        app.terminate()

        launch()
        openSettings()
        open("Advanced")
        let after = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Stale after'")).firstMatch
        XCTAssertTrue(after.waitForExistence(timeout: 10))
        XCTAssertNotEqual(after.label, before, "the server kept the change")
        app.steppers.firstMatch.buttons["Decrement"].tap()
        app.navigationBars.buttons["Save"].tap()
        sleep(2)
    }

    func testMemberRuleChangesAndRestores() {
        launch()
        openSettings()
        open("Members")
        let bob = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Bob Test'")).firstMatch
        XCTAssertTrue(bob.waitForExistence(timeout: 10))
        bob.tap()
        let ask = app.textFields["50.00"].firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        let original = (ask.value as? String) ?? ""
        replace(ask, with: "60")
        shot("member-edit")
        let save = app.buttons["Save the rule"]
        var tries = 0
        while !save.isHittable && tries < 6 { app.swipeUp(velocity: .slow); tries += 1 }
        save.tap()
        sleep(2)
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Approval above $60.00"].waitForExistence(timeout: 10))

        bob.tap()
        let again = app.textFields["50.00"].firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        replace(again, with: original)
        tries = 0
        while !save.isHittable && tries < 6 { app.swipeUp(velocity: .slow); tries += 1 }
        save.tap()
        sleep(2)
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Approval above $\(original)"].waitForExistence(timeout: 10))
    }

    func testHarmonySettingsAndBankSyncOpen() {
        launch()
        openSettings()
        open("Harmony")
        XCTAssertTrue(app.staticTexts["AI ASSISTANCE"].waitForExistence(timeout: 10))
        shot("harmony-settings")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        open("Bank sync")
        XCTAssertTrue(app.staticTexts["Read-only, one way"].waitForExistence(timeout: 10))
        shot("bank-sync")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        open("Help")
        let first = app.buttons["Logging vs asking"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'records something you already bought'")).firstMatch
            .waitForExistence(timeout: 5))
        shot("help")
    }

    func testTokenCreateAndRevoke() {
        launch()
        openSettings()
        open("API & MCP")
        let add = app.buttons["New token"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let name = "UITest token \(Int.random(in: 1000...9999))"
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name + "\n")
        app.buttons["Create token"].tap()
        let copy = app.buttons["Copy token"]
        XCTAssertTrue(copy.waitForExistence(timeout: 10), "the secret, shown once")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'ldg_'")).firstMatch.exists)
        copy.tap()
        app.navigationBars.buttons["Done"].tap()

        let row = app.staticTexts[name]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        shot("tokens")
        let revoke = app.buttons.matching(identifier: "Revoke").firstMatch
        XCTAssertTrue(revoke.waitForExistence(timeout: 5))
        // The newest token is listed first.
        revoke.tap()
        confirm("Revoke")
        waitGone(row)
    }

    private func reconcile(_ file: String) -> String {
        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        return here.appending(path: "Fixtures/\(file)").path
    }

    /// Open a statement from the list and delete it from its own screen.
    private func deleteStatement(_ row: XCUIElement) {
        row.tap()
        let trash = app.buttons["Delete statement"]
        let there = trash.waitForExistence(timeout: 10)
        if !there { shot("reconcile-leftover") }
        XCTAssertTrue(there)
        trash.tap()
        confirm("Delete")
    }

    private func importAndClean(_ file: String, expect description: String) {
        launch(["-LedgerImportFile", reconcile(file)])
        openSettings()
        open("Reconcile")
        // A run that stopped halfway leaves its statement behind, and the
        // server rightly refuses the same file twice. Clear those first.
        let cancel = app.buttons["Cancel"]
        if cancel.waitForExistence(timeout: 8) {
            cancel.tap()
            sleep(1) // let the sheet finish going
        }
        let leftovers = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'uitest-statement'"))
        var n = 0
        while leftovers.firstMatch.waitForExistence(timeout: 3) && n < 5 {
            deleteStatement(leftovers.firstMatch)
            sleep(1)
            n += 1
        }
        app.terminate()

        launch(["-LedgerImportFile", reconcile(file)])
        openSettings()
        open("Reconcile")
        let go = app.buttons["Import and match"]
        let ready = go.waitForExistence(timeout: 15)
        if !ready { shot("reconcile-failed-\(file)") }
        XCTAssertTrue(ready, "read and ready to import")
        shot("reconcile-review-\(file)")
        go.tap()
        let line = app.staticTexts[description]
        let shown = line.waitForExistence(timeout: 15)
        if !shown { shot("reconcile-nolines-\(file)") }
        XCTAssertTrue(shown, "the statement's lines")
        shot("reconcile-import-\(file)")
        let notPurchase = app.buttons["Not a purchase"].firstMatch
        XCTAssertTrue(notPurchase.waitForExistence(timeout: 5))
        notPurchase.tap()
        XCTAssertTrue(app.buttons["Back in review"].firstMatch.waitForExistence(timeout: 10))

        // Clean up from the statement itself: it goes, purchases are untouched.
        let trash = app.buttons["Delete statement"]
        trash.tap()
        confirm("Delete")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", file)).firstMatch
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed)
    }

    func testReconcileCSV() {
        importAndClean("uitest-statement.csv", expect: "UITEST COFFEE")
    }

    func testReconcilePDFReadOnThePhone() {
        importAndClean("uitest-statement.pdf", expect: "UITEST HARDWARE STORE")
    }
}
