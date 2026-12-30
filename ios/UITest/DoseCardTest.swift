import XCTest

final class DoseCardTest: XCTestCase {
    let app = XCUIApplication()
    let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        print("DOSE \(name) at \(Date()): Log it buttons \(board.descendants(matching: .any).matching(NSPredicate(format: "label == 'In 1 hour' AND elementType == 9")).count)")
    }
    func dump(_ name: String) {
        let t = app.staticTexts["dump"]
        _ = t.waitForExistence(timeout: 20)
        sleep(3)
        print("DOSE \(name): \(t.label)")
    }
    func lock() { XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton")); sleep(2) }
    func run(_ mode: String) {
        app.launchEnvironment["DOSE_TEST"] = mode
        app.launch()
        let allow = board.buttons["Allow"]
        for _ in 0..<2 where allow.waitForExistence(timeout: 6) { allow.tap() }
    }
    func relay(_ name: String, close: Bool) {
        run("relay")
        dump(name + "-planned")
        if close { app.terminate() } else { XCUIDevice.shared.press(.home); sleep(1) }
        lock(); lock()
        for n in 0..<5 { shot(name + "-\(n)"); sleep(57) }
        app.launchEnvironment = [:]
        XCUIDevice.shared.press(.home); sleep(1)
        app.activate()
        dump(name + "-end")
        XCUIDevice.shared.press(.home)
        lock(); lock()
        shot(name + "-tidy")
    }
    func testClosed() { relay("closed", close: true) }
    func testSuspended() { relay("suspended", close: false) }
    func testStop() {
        run("stop")
        dump("stop-planned")
        app.terminate()
        sleep(75)
        lock(); lock(); shot("stop-1")
        sleep(90)
        app.launchEnvironment = [:]
        app.launch()
        dump("stop-end")
    }
    func testLimit() {
        run("limit")
        sleep(12)
        dump("limit")
    }
}
