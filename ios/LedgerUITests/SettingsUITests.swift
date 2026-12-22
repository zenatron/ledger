import XCTest

/// Settings → Notifications: a switch saves to the server and comes back the
/// same after a relaunch. Restored at the end, so the account is as it was.
final class SettingsUITests: XCTestCase {
    private func openSettings(_ app: XCUIApplication) {
        let gear = app.buttons["Settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func openNotifications(_ app: XCUIApplication) {
        openSettings(app)
        let r = row(app, "Notifications")
        XCTAssertTrue(r.waitForExistence(timeout: 5))
        r.tap()
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testCategoryAddRenameRemove() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "0"]
        app.launch()
        openSettings(app)
        shot(app, "settings-hub")
        row(app, "Categories").tap()
        let add = app.buttons["New category"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        // Whatever an interrupted run left behind.
        let leftovers = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'UITest'"))
        var n = 0
        while leftovers.firstMatch.waitForExistence(timeout: 2) && n < 6 {
            let before = leftovers.count
            leftovers.firstMatch.press(forDuration: 1.0)
            app.buttons["Remove…"].tap()
            let c = app.buttons.matching(identifier: "Remove")
            XCTAssertTrue(c.firstMatch.waitForExistence(timeout: 5))
            c.element(boundBy: c.count - 1).tap()
            let fewer = NSPredicate { _, _ in leftovers.count < before }
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: fewer, object: nil)], timeout: 10)
            n += 1
        }
        let name = "UITest pets \(Int.random(in: 1000...9999))"
        add.tap()
        XCTAssertTrue(app.navigationBars["New category"].waitForExistence(timeout: 5))
        app.textFields["Emoji"].tap(); app.textFields["Emoji"].typeText("🐶")
        app.textFields["Name"].tap(); app.textFields["Name"].typeText(name)
        app.navigationBars.buttons["Add"].tap()
        let appeared = app.staticTexts[name].waitForExistence(timeout: 10)
        if !appeared { shot(app, "categories-failed") }
        XCTAssertTrue(appeared)
        shot(app, "categories")

        app.staticTexts[name].tap()
        XCTAssertTrue(app.navigationBars["Edit category"].waitForExistence(timeout: 5))
        // The sheet focuses the name with the cursor at the end; a tap would
        // drop the cursor wherever it landed, mid-word.
        let field = app.textFields["Name"]
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: field)], timeout: 3)
        field.typeText(" care")
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[name + " care"].waitForExistence(timeout: 10))

        app.staticTexts[name + " care"].press(forDuration: 1.0)
        app.buttons["Remove…"].tap()
        let confirm = app.buttons.matching(identifier: "Remove")
        XCTAssertTrue(confirm.firstMatch.waitForExistence(timeout: 5))
        confirm.element(boundBy: confirm.count - 1).tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.staticTexts[name + " care"])
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed)
    }

    func testMembersSecurityAndTheme() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "0"]
        app.launch()
        openSettings(app)

        row(app, "Members").tap()
        XCTAssertTrue(app.staticTexts["PEOPLE"].waitForExistence(timeout: 10))
        shot(app, "members")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let log = row(app, "Security log")
        if log.waitForExistence(timeout: 3) {
            log.tap()
            XCTAssertTrue(app.navigationBars["Security log"].waitForExistence(timeout: 5))
            sleep(2)
            shot(app, "security")
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }

        let appearance = row(app, "Appearance")
        var tries = 0
        while !appearance.isHittable && tries < 6 { app.swipeUp(velocity: .slow); tries += 1 }
        appearance.tap()
        app.buttons["Dark"].tap()
        sleep(1)
        shot(app, "appearance-dark")
        app.buttons["System"].tap()
    }

    private func reminders(_ app: XCUIApplication) -> XCUIElement {
        app.switches["Waiting-request reminders"]
    }

    private func isOn(_ el: XCUIElement) -> Bool { (el.value as? String) == "1" }

    private func flip(_ el: XCUIElement) {
        // A SwiftUI Toggle's switch sits at its trailing edge.
        el.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
    }

    func testNotificationSwitchSaves() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "0"]
        app.launch()
        openNotifications(app)

        let toggle = reminders(app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        let was = isOn(toggle)
        flip(toggle)
        let flipped = NSPredicate { _, _ in self.isOn(toggle) != was }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: flipped, object: nil)], timeout: 5), .completed)
        sleep(2) // let the save land

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "notifications"
        shot.lifetime = .keepAlways
        add(shot)

        app.terminate()
        app.launch()
        openNotifications(app)
        let again = reminders(app)
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        XCTAssertEqual(isOn(again), !was, "the server kept it")

        flip(again) // put it back
        let restored = NSPredicate { _, _ in self.isOn(again) == was }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: restored, object: nil)], timeout: 5), .completed)
        sleep(2)
    }
}
