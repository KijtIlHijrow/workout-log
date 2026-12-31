import XCTest
@testable import SleepJournal

final class NightLogTests: XCTestCase {
    private let file = "sleep-1798496675.txt"  // 28 Dec 2026 22:24:35 UTC, so 23:24:35 on the clock is UTC+1

    private struct NotANight: Error {}

    private func read(_ lines: String, name: String? = nil) throws -> NightLog {
        guard case .run(let night) = NightLog.read(name: name ?? file, text: lines) else {
            throw NotANight()
        }
        return night
    }

    private let full = """
    23:24:35 start night goal=28800s latest=36000s early=1800s watchOS=26.6.2 battery=60
    23:24:35 workout session started
    23:54:08 asleep since 23:48:05
    0:34:18 awake since 0:33:05
    1:10:24 asleep since 1:03:05
    1:34:18 awake since 1:33:05
    1:40:24 asleep since 1:34:05
    7:19:25 alarm reason=light slept=27955s goal=28800s pulse=none
    7:19:26 tap 1 app=1
    7:19:38 end Alarm stopped after 12 taps slept=27968s battery=25
    7:19:38 VERDICT OK problems=0
    """

    func testNightPastMidnight() throws {
        let night = try read(full)
        XCTAssertEqual(night.title, "Mon 28 - Tue 29 Dec")
        XCTAssertEqual(night.clock(night.start), "23:24")
        XCTAssertEqual(NightLog.duration(night.slept), "7h 46m")
        XCTAssertEqual(NightLog.duration(night.inBed), "7h 55m")
        XCTAssertEqual(NightLog.duration(night.asleepAfter), "23 min")
        XCTAssertEqual(night.headline, "You slept 7h 46m, almost your full goal.")
        XCTAssertEqual(night.shortWakes, 1)
        XCTAssertEqual(night.events.map { "\(night.clock($0.at)) \($0.text)" }, [
            "23:24 You tapped Night", "23:48 You fell asleep", "00:33 Awake for 30 min", "07:19 The alarm rang in light sleep",
        ])
    }

    func testTestsAndRunsWithNoSleepAreNotShown() {
        let test = "20:53:30 start alarm test goal=3600s latest=120s watchOS=26.6.1 battery=40\n20:55:43 VERDICT OK problems=0"
        let short = "22:50:28 start night goal=28800s latest=36000s early=1800s\n22:51:08 end Stopped by hand slept=0s battery=60"
        for text in [test, short] {
            guard case .empty = NightLog.read(name: file, text: text) else { return XCTFail(text) }
        }
    }

    func testOtherTextIsUnreadable() {
        for text in ["", "hello", "11:24:35\u{202F}PM start night goal=28800s"] {
            guard case .unreadable = NightLog.read(name: file, text: text) else { return XCTFail(text) }
        }
    }

    func testLogThatStopsInTheNightCountsSleepUntilTheLastLine() throws {
        let night = try read("""
        23:24:35 start night goal=28800s latest=36000s early=1800s
        23:54:08 asleep since 23:48:05
        1:48:05 block active=0 widest=0.014 samples=311 pulse=60 light=false battery=55 app=1
        """)
        XCTAssertEqual(NightLog.duration(night.slept), "2h 0m")
        XCTAssertEqual(night.events.last?.text, "The log stops here")
        XCTAssertEqual(night.headline, "You slept 2h 0m, 6h 0m under your goal.")
    }

    func testStoppedByHandAfterWakingUp() throws {
        let night = try read("""
        13:00:00 start nap goal=1200s latest=2100s early=0s
        13:11:00 asleep since 13:05:00
        13:17:00 awake since 13:16:00
        13:20:00 end Stopped by hand slept=660s battery=20
        """, name: "sleep-1798545600.txt")  // 12:00:00 UTC
        XCTAssertEqual(night.title, "Tue 29 Dec")
        XCTAssertEqual(night.events.map(\.text), ["You tapped Nap", "You fell asleep", "You woke up", "You stopped it by hand"])
    }

    func testCalendarBlockRunsFromFirstSleepToTheAlarm() throws {
        let night = try read(full)
        let entry = try XCTUnwrap(night.calendarEntry)
        XCTAssertEqual(entry.title, "😴 Sleep | 7h 46m")
        XCTAssertEqual(night.clock(entry.start), "23:48")
        XCTAssertEqual(entry.end.timeIntervalSince(entry.start), 27080)  // 23:48:05 to 7:19:25, not to the tap that stopped it
        XCTAssertEqual(entry.notes, "In bed: 23:24 to 07:19\nAsleep after: 23 min\nAwake after that: 0 min\nGoal: 8h 0m")
    }

    func testCalendarBlockOfANapEndsWhenHeWoke() throws {
        let nap = try read("""
        13:00:00 start nap goal=1200s latest=2100s early=0s
        13:11:00 asleep since 13:05:00
        13:17:00 awake since 13:16:00
        13:20:00 end Stopped by hand slept=660s battery=20
        """, name: "sleep-1798545600.txt")
        let entry = try XCTUnwrap(nap.calendarEntry)
        XCTAssertEqual(entry.title, "😴 Nap | 11 min")
        XCTAssertEqual([entry.start, entry.end].map(nap.clock), ["13:05", "13:16"])
    }

    func testCurveIsHighAwakeMiddleRestlessLowCalm() throws {
        var lines = ["13:00:00 start night goal=28800s latest=36000s early=0s"]
        for minute in 1...180 {
            if minute == 61 { lines.append("14:01:00 asleep since 14:00:30") }
            let (active, pulse) = minute <= 60 ? (20, 80) : minute <= 120 ? (3, 66) : (0, 56)
            lines.append(String(format: "%d:%02d:00 block active=%d widest=0.1 samples=311 pulse=%d light=false", 13 + minute / 60, minute % 60, active, pulse))
        }
        let night = try read(lines.joined(separator: "\n"), name: "sleep-1798545600.txt")
        func level(_ x: Double) -> Double { night.curve.min { abs($0.x - x) < abs($1.x - x) }?.level ?? -1 }
        XCTAssertEqual(level(0.15), 1)
        XCTAssertEqual(level(0.5), 0.62, accuracy: 0.01)
        XCTAssertEqual(level(0.85), 0, accuracy: 0.01)
        XCTAssertEqual(night.averagePulse, 61)
    }
}
