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

    func testLightSleepRingsOnlyInTheLastHalfHour() {
        let rule = WakeRule(goal: 8 * 3600, latest: minute(600), early: 30 * 60)
        XCTAssertNil(rule.due(slept: 7.4 * 3600, now: minute(450), light: true))
        XCTAssertEqual(rule.due(slept: 7.5 * 3600, now: minute(460), light: true), .light)
        XCTAssertNil(rule.due(slept: 7.9 * 3600, now: minute(480), light: false))
    }

    func testANapNeverRingsEarly() {
        let rule = WakeRule(goal: 20 * 60, latest: minute(35))
        XCTAssertNil(rule.due(slept: 19 * 60, now: minute(25), light: true))
    }

    func testTimeAwakeMovesTheAlarmLaterButNotPastTheLatest() {
        let rule = WakeRule(goal: 8 * 3600, latest: minute(600))
        XCTAssertEqual(rule.expected(slept: 0, now: minute(5)), minute(485))
        XCTAssertEqual(rule.expected(slept: 0, now: minute(30)), minute(510))
        XCTAssertEqual(rule.expected(slept: 0, now: minute(200)), minute(600))
        XCTAssertEqual(rule.expected(slept: 60 * 60, now: minute(60)), minute(480))
        XCTAssertEqual(rule.expected(slept: 60 * 60, now: minute(75)), minute(495))
        XCTAssertEqual(rule.expected(slept: 60 * 60, now: minute(300)), minute(600))
    }

    /// One reading every 10 seconds.
    private func pulse(_ parts: [(minutes: Int, bpm: Double)]) -> (trend: PulseTrend, end: Date) {
        var trend = PulseTrend()
        var now = start
        for part in parts {
            for _ in 0..<(part.minutes * 6) {
                now = now.addingTimeInterval(10)
                trend.add(part.bpm, at: now)
            }
        }
        return (trend, now)
    }

    func testPulseUpIsLightSleep() {
        let up = pulse([(30, 50), (2, 57)])
        XCTAssertTrue(up.trend.isUp(at: up.end))
        let steady = pulse([(30, 50), (2, 52)])
        XCTAssertFalse(steady.trend.isUp(at: steady.end))
    }

    func testTooFewPulseReadingsAreNotLightSleep() {
        let short = pulse([(1, 50), (2, 80)])
        XCTAssertFalse(short.trend.isUp(at: short.end))
        let old = pulse([(30, 50), (2, 80)])
        XCTAssertFalse(old.trend.isUp(at: old.end.addingTimeInterval(600)))
    }
}
