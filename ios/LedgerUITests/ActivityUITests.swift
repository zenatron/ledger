import XCTest

/// Activity's line, driven as a person would: step back to a whole month, run
/// a finger along it to read any day, open that day, and switch windows.
/// Reads only; relies on the dev data having spending in the month before.
final class ActivityUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func text(_ format: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: format)).firstMatch
    }

    private func launch(_ extra: [String] = []) {
        app.launchArguments = ["-LedgerTab", "1"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["Previous"].waitForExistence(timeout: 10))
        // A part-month is held against the same stretch, and says so.
        XCTAssertTrue(text("label CONTAINS 'by the same point'").waitForExistence(timeout: 10))
    }

    func testReadTheLine() {
        launch(["-appTheme", "light"])
        app.buttons["Previous"].tap()
        // A finished month is compared whole.
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: text("label CONTAINS 'by the same point'"))
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed)
        sleep(1)
        shoot("activity-month")

        let line = text("label BEGINSWITH 'Spending so far'")
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        let open = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open '")).firstMatch
        // A day with nothing on it says so instead; a neighbour will have something.
        for x in [0.55, 0.6, 0.65, 0.7, 0.75] where !open.exists {
            line.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
                .press(forDuration: 0.4, thenDragTo: line.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)),
                       withVelocity: .default, thenHoldForDuration: 0.2)
            _ = open.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(open.exists, "no way into the day under the finger")
        shoot("activity-picked")
        open.tap()
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '$'")).firstMatch.waitForExistence(timeout: 10),
                      "the day opened with no purchases")
        XCTAssertFalse(text("label == 'Nothing here.'").exists)
    }

    func testWindows() {
        launch(["-appTheme", "dark"])
        for (kind, name) in [("Year", "Period, Year"), ("Week", "Period, Week"), ("Day", "Period, Day")] {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Period, '")).firstMatch.tap()
            let choice = app.buttons[kind].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            choice.tap()
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 5))
            sleep(1)
            shoot("activity-\(kind.lowercased())")
        }
    }

    func testLargestText() {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        shoot("activity-large-0")
        for i in 1...4 {
            app.swipeUp()
            shoot("activity-large-\(i)")
        }
    }
}
