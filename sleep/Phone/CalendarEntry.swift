import Foundation

/// How one night or nap looks in the calendar: a block from the first sleep to the last wake-up.
struct CalendarEntry: Equatable {
    let title: String
    let start: Date
    let end: Date
    let notes: String
}

extension NightLog {
    /// nil = no sleep, so nothing to add.
    var calendarEntry: CalendarEntry? {
        guard let first = sleeps.first, let last = sleeps.last else { return nil }
        let woke = min(last.end, alarm?.at ?? last.end)  // asleep until the alarm: the time that it rang does not count
        guard woke > first.start else { return nil }
        return CalendarEntry(
            title: "😴 \(isNap ? "Nap" : "Sleep") | \(Self.duration(slept))",
            start: first.start,
            end: woke,
            notes: """
            In bed: \(clock(start)) to \(clock(end))
            Asleep after: \(Self.duration(asleepAfter))
            Awake after that: \(Self.duration(awakeAfterFirstSleep))
            Goal: \(Self.duration(goal))
            """
        )
    }
}
