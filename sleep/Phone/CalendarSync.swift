import EventKit

/// Adds each night and nap once to the "Sleep" calendar (a Google calendar that iOS syncs).
@MainActor final class CalendarSync {
    enum Problem: Equatable {
        case notAsked, denied, noCalendar, failed(String)

        var text: String {
            switch self {
            case .notAsked: "Sleep Alarm needs your OK to add your sleep to the calendar."
            case .denied: "Sleep Alarm may not use your calendar. Tap here, then choose Calendars > Full Access."
            case .noCalendar: "This iPhone has no calendar with the name \"Sleep\", so your sleep is not added yet."
            case .failed(let reason): "Your sleep is not in the calendar yet: \(reason)"
            }
        }
    }

    static let calendarName = "Sleep"
    private static let addedKey = "addedToCalendar"

    private let store: EKEventStore
    private let defaults: UserDefaults

    init(store: EKEventStore = EKEventStore(), defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
    }

    /// iOS shows the question only once, and only when the app is open.
    func askOnce() async {
        guard EKEventStore.authorizationStatus(for: .event) == .notDetermined else { return }
        _ = try? await store.requestFullAccessToEvents()
    }

    /// `runs`: the log's file name and what goes in the calendar. A run that was added stays added, also after he deletes or moves it.
    func add(_ runs: [(name: String, entry: CalendarEntry)]) -> Problem? {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: break
        case .notDetermined: return .notAsked
        default: return .denied
        }
        var added = Set(defaults.stringArray(forKey: Self.addedKey) ?? [])
        let open = runs.filter { !added.contains($0.name) }
        guard !open.isEmpty else { return nil }
        guard let calendar = store.calendars(for: .event).first(where: { $0.title == Self.calendarName && $0.allowsContentModifications })
        else { return .noCalendar }
        for run in open {
            do {
                if !isThere(run.entry, in: calendar) { try save(run.entry, in: calendar) }
            } catch {
                return .failed(error.localizedDescription)
            }
            added.insert(run.name)
            defaults.set(added.sorted(), forKey: Self.addedKey)
        }
        return nil
    }

    /// The app's own list is gone after a delete and a new install, but the calendar still has the events.
    private func isThere(_ entry: CalendarEntry, in calendar: EKCalendar) -> Bool {
        let near = store.predicateForEvents(withStart: entry.start.addingTimeInterval(-60), end: entry.end.addingTimeInterval(60), calendars: [calendar])
        return store.events(matching: near).contains { abs($0.startDate.timeIntervalSince(entry.start)) < 60 }
    }

    private func save(_ entry: CalendarEntry, in calendar: EKCalendar) throws {
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = entry.title
        event.startDate = entry.start
        event.endDate = entry.end
        event.notes = entry.notes
        event.availability = .free
        event.alarms = nil
        try store.save(event, span: .thisEvent, commit: true)
    }
}
