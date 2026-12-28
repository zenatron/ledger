import XCTest

/// What you last saw stays readable without the server, and the app says so.
final class OfflineUITests: XCTestCase {
    func testScreensShowStoredAnswersOffline() {
        continueAfterFailure = false
        let app = XCUIApplication()

        // Online once, so there's something stored.
        app.launchArguments = ["-LedgerTab", "3"]
        app.launch()
        checkIncome(app, "online")
        app.tabBars.buttons["Plan"].tap()
        checkPlan(app, "online")
        app.terminate()

        // Then with the network gone.
        app.launchArguments = ["-LedgerTab", "3", "-LedgerOffline", "YES"]
        app.launch()
        checkIncome(app, "from the store")
        let pill = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Offline'")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "the offline pill")
        app.tabBars.buttons["Plan"].tap()
        checkPlan(app, "from the store")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "offline-plan"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Income asks twice: for itself, and for the plan it's spoken for by.
    private func checkIncome(_ app: XCUIApplication, _ how: String) {
        let monthly = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Coming in each month'")).firstMatch
        XCTAssertTrue(monthly.waitForExistence(timeout: 10), "no income \(how)")
        XCTAssertTrue(app.staticTexts["Already spoken for"].waitForExistence(timeout: 10), "nothing spoken for \(how)")
    }

    /// The calendar comes by its own request, the buckets and charges by another.
    private func checkPlan(_ app: XCUIApplication, _ how: String) {
        XCTAssertTrue(app.buttons["Next month"].waitForExistence(timeout: 10), "no calendar \(how)")
        XCTAssertTrue(app.staticTexts["Buckets"].waitForExistence(timeout: 10), "no buckets \(how)")
        XCTAssertTrue(app.staticTexts["Charges"].waitForExistence(timeout: 10), "no charges \(how)")
    }
}
