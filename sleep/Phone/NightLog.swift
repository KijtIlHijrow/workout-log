import Foundation

/// One night or nap, read from the text log that the watch sends (the lines come from NapSession).
struct NightLog {
    /// `empty` = an alarm test, or a run with no sleep: nothing to show.
    enum Reading { case run(NightLog), empty, unreadable }

    struct Block {
        let at: Date
        let moved: Bool
        let pulse: Double?
    }

    struct Event: Equatable {
        enum Kind { case start, asleep, awake, end }
        let at: Date
        let kind: Kind
        let text: String
    }

    struct Point: Equatable {
        let x: Double  // 0 = start, 1 = end
        let level: Double  // 1 = awake, about 0.5 = restless, 0 = calm
    }

    let isNap: Bool
    let zone: TimeZone  // where he slept, so an old night keeps its times after a trip
    let start: Date
    let goal: TimeInterval
    private(set) var end: Date
    private(set) var slept: TimeInterval = 0
    private(set) var sleeps: [DateInterval] = []
    private(set) var blocks: [Block] = []
    private(set) var alarm: (at: Date, reason: String)?
    private(set) var ending: String?  // nil = the log stops in the middle of the run

    static func read(name: String, text: String) -> Reading {
        let lines = text.split(whereSeparator: \.isNewline).compactMap(Line.init)
        guard let first = lines.first, first.text.hasPrefix("start "), let goal = first.number("goal"),
              let epoch = name.split(whereSeparator: { !$0.isNumber }).first.flatMap({ TimeInterval($0) })
        else { return .unreadable }
        guard !first.text.hasPrefix("start alarm test") else { return .empty }
        let run = NightLog(start: Date(timeIntervalSince1970: epoch), first: first, goal: goal, lines: lines.dropFirst())
        return run.sleeps.isEmpty ? .empty : .run(run)
    }

    private init(start: Date, first: Line, goal: TimeInterval, lines: ArraySlice<Line>) {
        // The log has clock times only. The file name has the real start, so the first line gives the time zone.
        let offset = Self.nearest(first.clock - Int(start.timeIntervalSince1970) % 86400)
        let zone = TimeZone(secondsFromGMT: Int((Double(offset) / 900).rounded()) * 900) ?? .current
        self.start = start
        self.goal = goal
        self.zone = zone
        isNap = first.text.hasPrefix("start nap")
        end = start

        func date(_ clock: Int, near other: Date) -> Date {
            let otherClock = (Int(other.timeIntervalSince1970) + zone.secondsFromGMT()) % 86400
            return other.addingTimeInterval(TimeInterval(Self.nearest(clock - otherClock)))
        }

        var asleepSince: Date?
        var sleptText: TimeInterval?
        for line in lines {
            end = date(line.clock, near: end)
            if line.text.hasPrefix("block ") {
                blocks.append(Block(at: end, moved: (line.number("active") ?? 0) > 0, pulse: line.number("pulse")))
            } else if let clock = line.clock(after: "asleep since ") {
                asleepSince = date(clock, near: end)
            } else if let clock = line.clock(after: "awake since "), let since = asleepSince {
                sleeps.append(DateInterval(start: since, end: max(since, date(clock, near: end))))
                asleepSince = nil
            } else if line.text.hasPrefix("alarm reason=") {
                alarm = (end, String(line.text.dropFirst(13).prefix { $0 != " " }))
            } else if line.text.hasPrefix("end ") {
                ending = line.text.dropFirst(4).components(separatedBy: " slept=").first
                sleptText = line.number("slept")
            }
        }
        if let since = asleepSince { sleeps.append(DateInterval(start: since, end: max(since, end))) }
        slept = sleptText ?? sleeps.reduce(0) { $0 + $1.duration }
    }

    /// The same clock distance, but between -12 and +12 hours.
    private static func nearest(_ seconds: Int) -> Int {
        let day = 86400
        let positive = ((seconds % day) + day) % day
        return positive > day / 2 ? positive - day : positive
    }

    private struct Line {
        let clock: Int
        let text: String

        init?(_ line: Substring) {
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let clock = Self.seconds(parts[0]) else { return nil }
            self.clock = clock
            text = String(parts[1])
        }

        static func seconds(_ text: Substring) -> Int? {
            let parts = text.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 3 else { return nil }
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        }

        /// The number in `key=28800s`.
        func number(_ key: String) -> Double? {
            text.split(separator: " ").first { $0.hasPrefix(key + "=") }
                .flatMap { Double($0.dropFirst(key.count + 1).filter { $0.isNumber || $0 == "." }) }
        }

        func clock(after prefix: String) -> Int? {
            text.hasPrefix(prefix) ? Self.seconds(text.dropFirst(prefix.count)) : nil
        }
    }
}

// What the screen shows.
extension NightLog {
    var inBed: TimeInterval { end.timeIntervalSince(start) }
    var share: Double { goal > 0 ? slept / goal : 0 }
    var asleepAfter: TimeInterval { max(0, (sleeps.first?.start ?? end).timeIntervalSince(start)) }
    var awakeAfterFirstSleep: TimeInterval { max(0, inBed - asleepAfter - slept) }
    var longestSleep: TimeInterval { sleeps.map(\.duration).max() ?? 0 }
    var averagePulse: Int? {
        let pulses = sleepPulses
        return pulses.isEmpty ? nil : Int((pulses.reduce(0, +) / Double(pulses.count)).rounded())
    }

    private var sleepPulses: [Double] { blocks.filter { isAsleep(at: $0.at) }.compactMap(\.pulse) }

    private func isAsleep(at time: Date) -> Bool { sleeps.contains { $0.contains(time) } }

    var headline: String {
        let text = "You slept \(Self.duration(slept))"
        if share >= 1 { return text + ", your full goal." }
        if share >= 0.9 { return text + ", almost your full goal." }
        return text + ", \(Self.duration(goal - slept)) under your goal."
    }

    /// Short wake-ups are only counted, as a night can have 20 of them.
    static let longWake: TimeInterval = 5 * 60

    private var wakes: [DateInterval] {
        zip(sleeps, sleeps.dropFirst()).map { DateInterval(start: $0.end, end: max($0.end, $1.start)) }
    }

    var shortWakes: Int { wakes.filter { $0.duration < Self.longWake }.count }

    var events: [Event] {
        var list = [Event(at: start, kind: .start, text: isNap ? "You tapped Nap" : "You tapped Night")]
        if let first = sleeps.first { list.append(Event(at: first.start, kind: .asleep, text: "You fell asleep")) }
        for wake in wakes where wake.duration >= Self.longWake {
            list.append(Event(at: wake.start, kind: .awake, text: "Awake for \(Self.duration(wake.duration))"))
        }
        let stop = alarm?.at ?? end
        if let last = sleeps.last, stop.timeIntervalSince(last.end) >= 60 {
            list.append(Event(at: last.end, kind: .awake, text: "You woke up"))
        }
        if let alarm {
            let why = ["goal": "at your sleep goal", "light": "in light sleep", "latest": "at the latest time"][alarm.reason]
            list.append(Event(at: alarm.at, kind: .end, text: "The alarm rang" + (why.map { " " + $0 } ?? "")))
        }
        switch ending {
        case nil: list.append(Event(at: end, kind: .end, text: "The log stops here"))
        case "Stopped by hand": list.append(Event(at: end, kind: .end, text: "You stopped it by hand"))
        case let text? where !text.hasPrefix("Alarm stopped"): list.append(Event(at: end, kind: .end, text: text))
        default: break
        }
        return list
    }

    /// The curve: awake is the top. In sleep, movement and a higher pulse lift the line.
    var curve: [Point] {
        guard inBed > 0 else { return [] }
        let step = max(60, inBed / 120)
        let pulses = sleepPulses.sorted()
        let low = pulses.first ?? 0
        let range = pulses.isEmpty ? 0 : pulses[pulses.count * 9 / 10] - low
        return stride(from: 0, through: inBed, by: step).compactMap { seconds in
            let time = start.addingTimeInterval(seconds)
            let near = blocks.filter { abs($0.at.timeIntervalSince(time)) <= step * 0.8 }
            guard !near.isEmpty else { return nil }
            let count = Double(near.count)
            let level: Double
            if Double(near.filter { !isAsleep(at: $0.at) }.count) > count / 2 {
                level = 1
            } else {
                let moving = Double(near.filter(\.moved).count) / count
                let beats = near.compactMap(\.pulse)
                let raised = beats.isEmpty || range <= 0 ? 0.5
                    : min(1, max(0, (beats.reduce(0, +) / Double(beats.count) - low) / range))
                level = 0.62 * min(1, 0.55 * raised + 1.3 * moving)
            }
            return Point(x: seconds / inBed, level: level)
        }
    }

    /// Whole minutes, cut off like on the watch: "7h 46m" or "23 min".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60)h \(minutes % 60)m"
    }

    func clock(_ date: Date) -> String { text(date, "HH:mm") }

    /// "Mon 28 - Tue 29 Dec", or one day for a nap.
    var title: String {
        let (from, to) = (text(start, "EEE d MMM"), text(end, "EEE d MMM"))
        if from == to { return from }
        return (text(start, "MMM") == text(end, "MMM") ? text(start, "EEE d") : from) + " - " + to
    }

    private func text(_ date: Date, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = zone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
