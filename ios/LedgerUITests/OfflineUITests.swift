import XCTest

/// What you last saw stays readable without the server, and the app says so.
final class OfflineUITests: XCTestCase {
    func testScreensShowStoredAnswersOffline() {
        continueAfterFailure = false
        let app = XCUIApplication()

        // Online once, so there's something stored.
        app.launchArguments = ["-LedgerTab", "3"]
        app.launch()
        XCTAssertTrue(app.staticTexts["INCOME · PER MONTH"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Plan"].tap()
        XCTAssertTrue(app.staticTexts["RECURRING · PER MONTH"].waitForExistence(timeout: 10))
        app.terminate()

        // Then with the network gone.
        app.launchArguments = ["-LedgerTab", "3", "-LedgerOffline", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["INCOME · PER MONTH"].waitForExistence(timeout: 10), "income from the store")
        let pill = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Offline'")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "the offline pill")
        app.tabBars.buttons["Plan"].tap()
        XCTAssertTrue(app.staticTexts["RECURRING · PER MONTH"].waitForExistence(timeout: 10), "plan from the store")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "offline-plan"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
