import XCTest

final class HoldTests: XCTestCase {
    func testOnlyALongPressStopsTheNight() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "start"]
        app.launch()
        let hold = app.descendants(matching: .any)["Hold to stop"].firstMatch
        XCTAssertTrue(hold.waitForExistence(timeout: 30))
        let stopped = app.staticTexts["Stopped by hand"]
        hold.tap()
        XCTAssertFalse(stopped.waitForExistence(timeout: 4), "a short tap must not stop the night")
        hold.press(forDuration: 1)
        XCTAssertFalse(stopped.waitForExistence(timeout: 4), "a 1-second press must not stop the night")
        hold.press(forDuration: 3)
        XCTAssertTrue(stopped.waitForExistence(timeout: 5), "a long press must stop the night")
    }
}
