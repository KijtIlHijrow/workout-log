import ActivityKit
import AppIntents
import Foundation

/// The Lock Screen card for a due dose. Unlike a notification, it stays in place after the phone is unlocked.
/// Shared by the app (which starts and ends it) and the widget (which draws it).
nonisolated struct DoseCard: ActivityAttributes {
    struct ContentState: Codable, Hashable { var note: String }
    let id: String       // the local due time, the same id as the reminder
    let text: String
    let items: [String]
    let start: Date      // when the card is meant to appear: the due time, or the end of a snooze

    var time: String { String(id.suffix(5)) }
    var logURL: URL {
        var c = URLComponents()
        c.scheme = "myapps"
        c.host = "doses"
        c.queryItems = [URLQueryItem(name: "log", value: id)]
        return c.url!
    }
}

/// "In 1 hour" and "Skip" on the card. iOS runs a LiveActivityIntent in the app, which sets `handler` at launch.
struct DoseCardIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Answer a dose reminder"
    static let isDiscoverable = false
    @MainActor static var handler: ((_ action: String, _ id: String) async -> Void)?

    @Parameter(title: "Action") var action: String
    @Parameter(title: "Dose") var dose: String

    init() {}
    init(_ action: String, dose: String) {
        self.action = action
        self.dose = dose
    }

    @MainActor func perform() async throws -> some IntentResult {
        await Self.handler?(action, dose)
        return .result()
    }
}
