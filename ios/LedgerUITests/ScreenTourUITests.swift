import XCTest

/// Not a test of behaviour: walks a screen top to bottom and saves a picture
/// of each stretch, for comparing the app with the web side by side.
///
/// Skipped unless TEST_RUNNER_LEDGER_TOUR_DIR names a folder on the Mac
/// (the simulator writes straight to it). TEST_RUNNER_LEDGER_TOUR picks the
/// launch arguments, e.g. "-LedgerTab 1".
final class ScreenTourUITests: XCTestCase {
    func testTour() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["LEDGER_TOUR_DIR"] else { throw XCTSkip("set TEST_RUNNER_LEDGER_TOUR_DIR") }
        let args = (env["LEDGER_TOUR"] ?? "-LedgerTab 0").split(separator: " ").map(String.init)
        let name = env["LEDGER_TOUR_NAME"] ?? "tour"
        let frames = Int(env["LEDGER_TOUR_FRAMES"] ?? "6") ?? 6

        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        sleep(3)
        // Taps before the pictures: buttons whose label begins with each "|"-separated prefix.
        for prefix in (env["LEDGER_TOUR_TAP"] ?? "").split(separator: "|") {
            let b = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", String(prefix))).firstMatch
            if b.waitForExistence(timeout: 5) { b.tap(); sleep(1) }
        }
        for i in 0..<frames {
            let png = app.screenshot().pngRepresentation
            try png.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(i).png"))
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.78))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.28))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(1)
        }
    }
}
