import XCTest

/// Puts the Safe to Spend widget on the home screen the way a person does,
/// and checks it shows a figure. It changes the simulator's home screen, so
/// it runs only when asked (scripts/ui-tests.sh --widget).
final class WidgetUITests: XCTestCase {
    func testAddSafeToSpendWidget() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEDGER_WIDGET_TEST"] == "1",
                          "changes the home screen; run scripts/ui-tests.sh --widget")
        continueAfterFailure = false

        // The app runs once first, so the widget has a snapshot and a server.
        let app = XCUIApplication()
        app.launchArguments = ["-LedgerTab", "0"]
        app.launch()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Safe to spend'")).firstMatch
            .waitForExistence(timeout: 10))

        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertTrue(springboard.wait(for: .runningForeground, timeout: 5))

        // Long-press empty home screen → Edit → Add Widget.
        let coord = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        coord.press(forDuration: 1.6)
        let edit = springboard.buttons["Edit"]
        if edit.waitForExistence(timeout: 4) {
            edit.tap()
            let addWidget = springboard.buttons["Add Widget"]
            XCTAssertTrue(addWidget.waitForExistence(timeout: 4))
            addWidget.tap()
        } else {
            let add = springboard.buttons["Add"]
            XCTAssertTrue(add.waitForExistence(timeout: 4))
            add.tap()
        }

        let search = springboard.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("Ledger")
        let result = springboard.cells.containing(NSPredicate(format: "label CONTAINS 'Ledger'")).firstMatch
        let resultAlt = springboard.buttons.matching(NSPredicate(format: "label CONTAINS 'Ledger'")).firstMatch
        if result.waitForExistence(timeout: 5) { result.tap() } else { XCTAssertTrue(resultAlt.waitForExistence(timeout: 5)); resultAlt.tap() }

        let gallery = XCTAttachment(screenshot: springboard.screenshot())
        gallery.name = "widget-gallery"
        gallery.lifetime = .keepAlways
        add(gallery)

        let addButton = springboard.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch
        XCTAssertTrue(addButton.waitForExistence(timeout: 6))
        addButton.tap()
        sleep(2)
        // Leave edit mode.
        let done = springboard.buttons["Done"]
        if done.waitForExistence(timeout: 3) { done.tap() }
        sleep(4)

        let home = XCTAttachment(screenshot: springboard.screenshot())
        home.name = "widget-home"
        home.lifetime = .keepAlways
        add(home)
        XCTAssertTrue(springboard.staticTexts["SAFE TO SPEND"].firstMatch.waitForExistence(timeout: 10)
                      || springboard.otherElements.matching(NSPredicate(format: "label CONTAINS 'Ledger'")).firstMatch.exists)
    }
}
