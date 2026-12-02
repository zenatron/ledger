import XCTest

/// Settings → Notifications: a switch saves to the server and comes back the
/// same after a relaunch. Restored at the end, so the account is as it was.
final class SettingsUITests: XCTestCase {
    private func openNotifications(_ app: XCUIApplication) {
        let gear = app.buttons["Settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        let row = app.buttons["Notifications"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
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
