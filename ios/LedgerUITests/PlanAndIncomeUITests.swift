import XCTest

/// End-to-end walks through the Plan and Income forms, driven the way a
/// person would: tap, type, hold, confirm.
///
/// They run against whatever server the simulator is signed in to, so sign
/// in to a development server first (see README → Run in the simulator).
/// Everything they make is named "UITest …" and removed again, except a
/// bucket, which can only be archived.
final class PlanAndIncomeUITests: XCTestCase {
    private var app: XCUIApplication!
    /// Unique per run, so a row from an interrupted run is never mistaken for this one's.
    private let tag = String(Int.random(in: 1000...9999))

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ args: String...) {
        app.launchArguments = args
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func type(_ field: XCUIElement, _ text: String, clear: Bool = false) {
        XCTAssertTrue(field.waitForExistence(timeout: 5), "missing field \(field)")
        field.tap()
        if clear, let current = field.value as? String, !current.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
        }
        field.typeText(text)
    }

    private func tapNavButton(_ label: String) {
        let b = app.navigationBars.buttons[label]
        XCTAssertTrue(b.waitForExistence(timeout: 5), "missing \(label)")
        b.tap()
    }

    /// The + menu on Plan, then what to add.
    private func addToPlan(_ item: String) {
        let add = app.buttons["Add to plan"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: add)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        add.tap()
        let choice = app.buttons[item].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "missing \(item) in the + menu")
        choice.tap()
    }

    /// Into the middle of the screen: "hittable" is also true under the translucent bars.
    private func center(_ el: XCUIElement) {
        let height = app.frame.height
        for _ in 0..<14 {
            guard el.exists else { return }
            let y = el.frame.midY
            if y > height * 0.2 && y < height * 0.8 { return }
            let up = y >= height * 0.8
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: up ? 0.75 : 0.35))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: up ? 0.35 : 0.75)),
                       withVelocity: .default, thenHoldForDuration: 0.1)
        }
    }

    private func hold(_ text: String, then item: String) {
        let row = app.staticTexts[text].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), "missing row \(text)")
        center(row)
        row.press(forDuration: 1.0)
        let b = app.buttons[item].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 5), "missing menu item \(item)")
        b.tap()
    }

    /// The dialog's button, which sits above (after) any same-named button on
    /// the screen that opened it — "Archive" both opens and confirms.
    private func confirm(_ label: String) {
        let q = app.buttons.matching(identifier: label)
        let before = q.count
        let appeared = NSPredicate { _, _ in q.count > before || (before == 0 && q.count > 0) }
        if before > 0 { _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: appeared, object: nil)], timeout: 3) }
        let b = q.count > 0 ? q.element(boundBy: q.count - 1) : app.buttons[label]
        XCTAssertTrue(b.waitForExistence(timeout: 5), "missing confirm \(label)")
        b.tap()
    }

    private func waitGone(_ text: String) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: app.staticTexts[text].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, "\(text) still on screen")
    }

    /// Anything an interrupted run left behind: rows whose name starts "UITest".
    private func leftovers() -> XCUIElementQuery {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'UITest'"))
    }

    private func clearLeftovers(menuItem: String, confirmLabel: String) {
        var n = 0
        while leftovers().firstMatch.waitForExistence(timeout: 3) && n < 8 {
            let before = leftovers().count
            let row = leftovers().firstMatch
            row.press(forDuration: 1.0)
            let b = app.buttons[menuItem].firstMatch
            XCTAssertTrue(b.waitForExistence(timeout: 5))
            b.tap()
            confirm(confirmLabel)
            let fewer = NSPredicate { _, _ in self.leftovers().count < before }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: fewer, object: nil)], timeout: 10), .completed)
            n += 1
        }
    }

    private func scrollTo(_ el: XCUIElement) {
        var tries = 0
        while (!el.isHittable || app.keyboards.count > 0) && tries < 8 { app.swipeUp(velocity: .slow); tries += 1 }
    }

    // MARK: income

    func testIncomeAddEditRemove() {
        launch("-LedgerTab", "3")
        clearLeftovers(menuItem: "Remove…", confirmLabel: "Remove")
        let name = "UITest bonus \(tag)"
        let add = app.buttons["New income"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()

        type(app.textFields["Amount"], "123.45")
        type(app.textFields["Where from? Salary, a refund…"], name)
        shot("income-new")
        tapNavButton("Add")

        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["+$123.45"].exists)
        shot("income-added")

        app.staticTexts[name].firstMatch.tap()
        type(app.textFields["Amount"], "200", clear: true)
        tapNavButton("Save")
        XCTAssertTrue(app.staticTexts["+$200.00"].waitForExistence(timeout: 10))

        hold(name, then: "Remove…")
        confirm("Remove")
        waitGone(name)
    }

    // MARK: recurring

    func testRecurringCreatePauseEndRestartDelete() {
        launch("-LedgerTab", "2", "-LedgerPlan", "charges")
        let name = "UITest stream \(tag)"
        addToPlan("Recurring Charge")

        type(app.textFields["Amount"], "9.99")
        type(app.textFields["What is it? A streaming service…"], name)
        app.buttons["Weekly"].tap()
        app.buttons["Monday"].tap()
        app.buttons["Thursday"].tap()
        XCTAssertTrue(app.staticTexts["Every week on Mon and Thu"].waitForExistence(timeout: 3))
        shot("recurring-new")
        tapNavButton("Add")

        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 10))
        shot("recurring-added")

        hold(name, then: "Pause")
        XCTAssertTrue(app.staticTexts["Paused"].waitForExistence(timeout: 10))
        hold(name, then: "Resume")

        center(app.staticTexts[name].firstMatch)
        app.staticTexts[name].firstMatch.tap()
        let end = app.buttons["End this charge"]
        scrollTo(end)
        end.tap()
        confirm("End it")

        let ended = app.buttons.matching(NSPredicate(format: "label MATCHES '[0-9]+ ended charges?'")).firstMatch
        XCTAssertTrue(ended.waitForExistence(timeout: 10))
        center(ended)
        ended.tap()
        let row = app.staticTexts[name].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        center(row)
        shot("recurring-ended")
        row.tap()

        XCTAssertTrue(app.navigationBars["Start again"].waitForExistence(timeout: 5))
        let delete = app.buttons["Delete for good"]
        scrollTo(delete)
        delete.tap()
        confirm("Delete")
        waitGone(name)
    }

    // MARK: buckets

    /// Archive from the row's menu, answering the "where does the money go?"
    /// sheet with `choice` (a button label), or whichever archive button it offers.
    private func archiveBucket(_ name: String, choice: String? = nil) {
        hold(name, then: "Archive…")
        if let choice {
            let b = app.buttons[choice].firstMatch
            XCTAssertTrue(b.waitForExistence(timeout: 5), "no \(choice) in the archive sheet")
            b.tap()
        } else {
            let keep = app.buttons["Archive and Keep It Here"].firstMatch
            if keep.waitForExistence(timeout: 3) { keep.tap() } else { confirm("Archive") }
        }
        // Gone from the live rows (it may still be named in the Archived list).
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, "\(name) still among the buckets")
    }

    private func createBucket(_ name: String, amount: String) {
        addToPlan("Bucket")
        type(app.textFields["Amount"], amount)
        type(app.textFields["What's it for? A trip, a rainy day…"], name + "\n")
        let onlyMe = app.buttons["Only me"]
        scrollTo(onlyMe)
        onlyMe.tap()
        shot("bucket-new")
        tapNavButton("Create")
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 10))
    }

    func testBucketCreateMoveArchive() {
        launch("-LedgerTab", "2", "-LedgerPlan", "buckets")
        var n = 0
        while leftovers().firstMatch.waitForExistence(timeout: 3) && n < 8 {
            archiveBucket(leftovers().firstMatch.label)
            n += 1
        }
        let trip = "UITest trip \(tag)"
        let jar = "UITest jar \(tag)"
        createBucket(trip, amount: "50")
        shot("bucket-added")
        XCTAssertTrue(app.staticTexts["Only me"].exists, "the charge scope shows on the row")
        createBucket(jar, amount: "10")

        hold(trip, then: "Move Money…")
        app.buttons["Add money"].tap()
        type(app.textFields["Amount"], "20")
        shot("bucket-move")
        app.buttons["Add it"].tap()
        // Back on the list once the server took it.
        XCTAssertTrue(app.buttons["Add to plan"].waitForExistence(timeout: 10))

        // Archiving a bucket that holds money offers to move it into another.
        hold(trip, then: "Archive…")
        let move = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Move ' AND label ENDSWITH %@", " to \(jar)")).firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 5), "no offer to move the money to \(jar)")
        shot("bucket-archive-sheet")
        move.tap()
        let tripRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", trip)).firstMatch
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: tripRow)], timeout: 10), .completed)
        // The jar now holds what the trip held (at least the $20 added by hand).
        let jarRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", jar)).firstMatch
        XCTAssertTrue(jarRow.waitForExistence(timeout: 10))

        archiveBucket(jar)

        // Archived isn't gone: open the list, restore it, and it's back (paused).
        let archivedList = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Archived buckets'")).firstMatch
        XCTAssertTrue(archivedList.waitForExistence(timeout: 10), "no Archived list")
        center(archivedList)
        archivedList.tap()
        hold(jar, then: "Restore")
        let paused = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", jar)).firstMatch
        // The shelf is above the archived list, and only builds the buckets in view.
        for _ in 0..<4 where !paused.waitForExistence(timeout: 2) { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(paused.waitForExistence(timeout: 10), "\(jar) not back among the buckets")
        shot("bucket-restored")
        archiveBucket(jar)
    }
}
