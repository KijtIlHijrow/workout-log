import EventKit
import XCTest
@testable import SleepAlarm

/// Runs in the app on the simulator, with the real calendar of iOS. The build gives the app the calendar permission first.
@MainActor final class CalendarSyncTests: XCTestCase {
    private let store = EKEventStore()
    private let suite = "CalendarSyncTests"
    private var defaults: UserDefaults!
    private let start = Date(timeIntervalSince1970: 1_797_200_000)

    private var run: (name: String, entry: CalendarEntry) {
        ("sleep-1.txt", CalendarEntry(title: "😴 Sleep | 7h 0m", start: start, end: start.addingTimeInterval(27000), notes: "Goal: 8h 0m"))
    }

    override func setUp() async throws {
        XCTAssertEqual(EKEventStore.authorizationStatus(for: .event), .fullAccess)
        UserDefaults.standard.removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
        try removeCalendars()
    }

    override func tearDown() async throws { try removeCalendars() }

    private func removeCalendars() throws {
        for calendar in store.calendars(for: .event) where calendar.title == CalendarSync.calendarName {
            try store.removeCalendar(calendar, commit: true)
        }
    }

    private func makeCalendar() throws {
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = CalendarSync.calendarName
        calendar.source = try XCTUnwrap(store.sources.first { $0.sourceType == .local } ?? store.defaultCalendarForNewEvents?.source)
        try store.saveCalendar(calendar, commit: true)
    }

    private func events() -> [EKEvent] {
        let calendars = store.calendars(for: .event).filter { $0.title == CalendarSync.calendarName }
        guard !calendars.isEmpty else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start.addingTimeInterval(-86400), end: start.addingTimeInterval(172800), calendars: calendars))
    }

    func testAddsANightOnceWithNoAlert() throws {
        try makeCalendar()
        let sync = CalendarSync(store: store, defaults: defaults)
        XCTAssertNil(sync.add([run]))
        XCTAssertNil(sync.add([run]))
        let event = try XCTUnwrap(events().first)
        XCTAssertEqual(events().count, 1)
        XCTAssertEqual(event.title, run.entry.title)
        XCTAssertEqual(event.startDate, run.entry.start)
        XCTAssertEqual(event.endDate, run.entry.end)
        XCTAssertEqual(event.notes, run.entry.notes)
        XCTAssertFalse(event.hasAlarms)
    }

    func testANewInstallMakesNoCopy() throws {
        try makeCalendar()
        XCTAssertNil(CalendarSync(store: store, defaults: defaults).add([run]))
        defaults.removePersistentDomain(forName: suite)
        XCTAssertNil(CalendarSync(store: store, defaults: defaults).add([run]))
        XCTAssertEqual(events().count, 1)
    }

    func testANightThatHeDeletedStaysDeleted() throws {
        try makeCalendar()
        let sync = CalendarSync(store: store, defaults: defaults)
        XCTAssertNil(sync.add([run]))
        try store.remove(try XCTUnwrap(events().first), span: .thisEvent, commit: true)
        XCTAssertNil(sync.add([run]))
        XCTAssertEqual(events().count, 0)
    }

    func testWithNoSleepCalendarItWaitsAndThenAdds() throws {
        let sync = CalendarSync(store: store, defaults: defaults)
        XCTAssertEqual(sync.add([run]), .noCalendar)
        try makeCalendar()
        XCTAssertNil(sync.add([run]))
        XCTAssertEqual(events().count, 1)
    }
}
