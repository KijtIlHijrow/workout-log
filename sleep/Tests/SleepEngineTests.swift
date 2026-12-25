import XCTest
@testable import SleepEngine

final class SleepEngineTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// Feeds one movement count per 30 s block and returns the engine, the changes and the time at the end.
    private func run(_ blocks: [Int]) -> (engine: SleepEngine, changes: [SleepEngine.Change], end: Date) {
        var engine = SleepEngine()
        var changes: [SleepEngine.Change] = []
        for (i, active) in blocks.enumerated() {
            if let change = engine.add(blockStart: minute(Double(i) / 2), activeSeconds: active) { changes.append(change) }
        }
        return (engine, changes, minute(Double(blocks.count) / 2))
    }

    private func minute(_ m: Double) -> Date { start.addingTimeInterval(m * 60) }
    private func still(_ minutes: Int) -> [Int] { Array(repeating: 0, count: minutes * 2) }
    private func moving(_ minutes: Int) -> [Int] { Array(repeating: 9, count: minutes * 2) }

    func testTimeAwakeInBedDoesNotCount() {
        let r = run(moving(10) + still(20))
        XCTAssertEqual(r.changes, [.fellAsleep(at: minute(10))])
        XCTAssertEqual(r.engine.slept(at: r.end), 20 * 60)
    }

    func testFiveStillMinutesAreNotSleep() {
        let r = run(moving(2) + still(5) + moving(1))
        XCTAssertEqual(r.changes, [])
        XCTAssertEqual(r.engine.slept(at: r.end), 0)
    }

    func testTimeAwakeInTheNightDoesNotCount() {
        let r = run(still(60) + moving(16) + still(30))
        XCTAssertEqual(r.changes, [.fellAsleep(at: minute(0)), .wokeUp(at: minute(60)), .fellAsleep(at: minute(76))])
        XCTAssertEqual(r.engine.slept(at: r.end), 90 * 60)
    }

    func testOneTurnInBedDoesNotEndSleep() {
        let r = run(still(20) + [15] + still(20))
        XCTAssertEqual(r.changes, [.fellAsleep(at: minute(0))])
        XCTAssertEqual(r.engine.slept(at: r.end), 40.5 * 60)
    }

    func testATwitchDoesNotRestartTheCount() {
        let r = run(still(3) + [1] + still(10))
        XCTAssertEqual(r.changes, [.fellAsleep(at: minute(0))])
    }

    func testAlarmAtTheGoalAndNotBefore() {
        let rule = WakeRule(goal: 20 * 60, latest: minute(35))
        XCTAssertNil(rule.due(slept: 20 * 60 - 1, now: minute(30)))
        XCTAssertEqual(rule.due(slept: 20 * 60, now: minute(30)), .goal)
    }

    func testAlarmAtTheLatestTimeWithNoSleep() {
        let rule = WakeRule(goal: 20 * 60, latest: minute(35))
        XCTAssertNil(rule.due(slept: 0, now: minute(34.9)))
        XCTAssertEqual(rule.due(slept: 0, now: minute(35)), .latest)
    }
}
