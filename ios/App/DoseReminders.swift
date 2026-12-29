import ActivityKit
import UIKit
import UserNotifications
import WebKit

/// Reminders for the Doses page. The page works out what is due and posts the plan to "doses":
/// {plan: [{id: "2026-12-25T13:30", text: "names", items: [ids]}]}, each id once, soonest first.
/// The id is the local due time. A dose that is logged is no longer in the plan, so its reminder goes away.
/// Every sync replaces all waiting notifications, so running it twice does no harm.
///
/// iOS has no notification that cannot be cleared. So a swiped one is posted again at once (the dismiss action),
/// and quiet copies follow later, because iOS does not tell the app about "Clear All".
/// iOS also moves a notification down to the older ones after an unlock. So each due dose gets a card too (DoseCard, a
/// Live Activity), which stays on the Lock Screen. iOS removes a card after 8 to 12 hours; the next sync starts it again.
@MainActor final class DoseReminders: NSObject, WKScriptMessageHandler, @preconcurrency UNUserNotificationCenterDelegate {
    static let shared = DoseReminders()
    weak var web: WKWebView?

    private struct Due {
        let id: String, text: String, items: [String], at: Date

        init?(id: String, text: String, items: [String]) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd'T'HH:mm"
            guard let at = f.date(from: id) else { return nil }
            self.id = id
            self.text = text
            self.items = items
            self.at = at
        }

        init?(_ raw: [String: Any]) {
            guard let id = raw["id"] as? String, let text = raw["text"] as? String,
                  let items = raw["items"] as? [String] else { return nil }
            self.init(id: id, text: text, items: items)
        }
    }

    private static let category = "dose"
    private static let copies: [TimeInterval] = [3600, 3 * 3600, 6 * 3600]
    private static let maxDue = 15  // iOS keeps 64 waiting notifications: 15 doses x (1 + 3 copies) = 60
    private static let maxCards = 3  // iOS limits the cards of one app, and the waiting ones count too
    private let center = UNUserNotificationCenter.current()
    private let store = UserDefaults.standard
    private var last: Task<Void, Never>?
    private var cardError = ""
    private var toLog: [String] = []  // items from "Log it", until the page has taken them

    private var skipped: [String: [String]] {  // due id: items. Kept until the page has saved it.
        get { store.dictionary(forKey: "dose-skipped") as? [String: [String]] ?? [:] }
        set { store.set(newValue, forKey: "dose-skipped") }
    }
    private var snoozed: [String: Date] {
        get { store.dictionary(forKey: "dose-snoozed") as? [String: Date] ?? [:] }
        set { store.set(newValue, forKey: "dose-snoozed") }
    }
    private var events: [String] {  // the last button presses, so a test can be read back
        get { store.stringArray(forKey: "dose-events") ?? [] }
        set { store.set(Array(newValue.suffix(30)), forKey: "dose-events") }
    }

    /// Call at launch: iOS can start the app in the background for a button press.
    func start() {
        center.delegate = self
        DoseCardIntent.handler = { [weak self] action, id in
            guard let self, let due = self.carded(id) else { return }
            await self.run { await self.answer(action, due) }.value
        }
        let actions = [
            UNNotificationAction(identifier: "log", title: "Log it", options: [.foreground]),
            UNNotificationAction(identifier: "snooze", title: "Remind me in 1 hour"),
            UNNotificationAction(identifier: "skip", title: "Skip this one"),
        ]
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.category, actions: actions, intentIdentifiers: [],
            hiddenPreviewsBodyPlaceholder: "A dose is due", options: [.customDismissAction])])
    }

    /// One job at a time: a sync and a button press must not mix their changes.
    @discardableResult private func run(_ job: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let before = last
        let task = Task { @MainActor in
            await before?.value
            await job()
        }
        last = task
        return task
    }

    // MARK: the page

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let raw = body["plan"] as? [[String: Any]] else { return }
        let plan = raw.compactMap { Due($0) }
        run { await self.sync(plan) }
    }

    private func sync(_ plan: [Due]) async {
        if !plan.isEmpty, await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        let ids = Set(plan.map(\.id))
        skipped = skipped.filter { ids.contains($0.key) }
        snoozed = snoozed.filter { ids.contains($0.key) }
        let active = plan.filter { skipped[$0.id] == nil }.prefix(Self.maxDue)
        let texts = Dictionary(active.map { ($0.id, $0.text) }, uniquingKeysWith: { a, _ in a })

        center.removeAllPendingNotificationRequests()  // only this class uses notifications: the rest timer is an alarm
        var shown = Set<String>()
        var gone: [String] = []
        for n in await center.deliveredNotifications() {
            let request = n.request
            guard let id = request.content.userInfo["id"] as? String else { continue }
            if texts[id] == request.content.title, snoozed[id].map({ $0 <= Date() }) ?? true {
                shown.insert(id)
            } else {
                gone.append(request.identifier)
            }
        }
        center.removeDeliveredNotifications(withIdentifiers: gone)
        for due in active {
            let base = snoozed[due.id] ?? due.at
            await schedule(due, from: base)
            if base <= Date(), !shown.contains(due.id) { await post(due) }
        }
        await syncCards(Array(active.prefix(Self.maxCards)))
        await reply()
    }

    private func reply() async {
        let allowed = await center.notificationSettings().authorizationStatus == .authorized
        let waiting = await center.pendingNotificationRequests().count
        let out: [String: Any] = [
            "allowed": allowed, "waiting": waiting, "events": events, "log": toLog,
            "cards": Activity<DoseCard>.activities.map { "\($0.attributes.id) \($0.activityState)" }.sorted(),
            "cardError": cardError,
            "skips": skipped.map { ["day": String($0.key.prefix(10)), "items": $0.value] as [String: Any] },
        ]
        guard let web, let data = try? JSONSerialization.data(withJSONObject: out),
              let json = String(data: data, encoding: .utf8) else { return }
        let took = try? await web.evaluateJavaScript("window.dosesNative ? window.dosesNative(\(json)) : false")
        if took as? Bool == true { toLog = [] }
    }

    // MARK: cards

    private func carded(_ id: String) -> Due? {
        Activity<DoseCard>.activities.first { $0.attributes.id == id }
            .flatMap { Due(id: id, text: $0.attributes.text, items: $0.attributes.items) }
    }

    private func syncCards(_ dues: [Due]) async {
        cardError = ""
        let ids = Set(dues.map(\.id))
        for card in Activity<DoseCard>.activities where !ids.contains(card.attributes.id) {
            await card.end(nil, dismissalPolicy: .immediate)
        }
        for due in dues { await setCard(due, at: snoozed[due.id] ?? due.at) }
    }

    /// One card for this dose, from `start` on. A right one is left alone. The old card goes only after the new one is
    /// accepted: iOS may refuse a new card while the app is in the background, and then the old one must stay.
    private func setCard(_ due: Due, at start: Date) async {
        var old = Activity<DoseCard>.activities.filter { $0.attributes.id == due.id }
        if let right = old.firstIndex(where: {
            [.active, .pending, .stale].contains($0.activityState) && $0.attributes.text == due.text
                && abs($0.attributes.start.timeIntervalSince(start)) < 1
        }) {
            old.remove(at: right)
        } else {
            let card = DoseCard(id: due.id, text: due.text, items: due.items, start: start)
            let content = ActivityContent(state: DoseCard.ContentState(note: "Due at \(card.time). Not logged yet."), staleDate: nil)
            do {
                if start > Date() {
                    _ = try Activity.request(
                        attributes: card, content: content, pushType: nil, style: .standard,
                        alertConfiguration: AlertConfiguration(title: "\(due.text)", body: "Due at \(card.time)", sound: .default),
                        start: start)
                } else {
                    _ = try Activity.request(attributes: card, content: content, pushType: nil)
                }
            } catch {
                cardError = "\(error)"
                let again = start > Date() ? " Rings again at \(start.formatted(date: .omitted, time: .shortened))." : ""
                for card in old {
                    await card.update(ActivityContent(state: .init(note: content.state.note + again), staleDate: nil))
                }
                return
            }
        }
        for card in old { await card.end(nil, dismissalPolicy: .immediate) }
    }

    private func endCard(_ id: String) async {
        for card in Activity<DoseCard>.activities where card.attributes.id == id {
            await card.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// A tap on the card or its "Log it": myapps://doses?log=ID. Returns false for any other link.
    func open(_ url: URL) -> Bool {
        guard url.scheme == "myapps", url.host == "doses" else { return false }
        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "log" }?.value
        if let id, let due = carded(id) { run { await self.answer("log", due) } }
        else { showPage() }
        return true
    }

    private func showPage() {
        if let app = HubApp.all.first(where: { $0.id == "doses" }) { Router.shared.open(app) }
    }

    // MARK: notifications

    private func content(_ due: Due, sound: Bool) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = due.text
        c.body = "Due at \(due.id.suffix(5)). Not logged yet."
        c.categoryIdentifier = Self.category
        c.threadIdentifier = due.id
        c.userInfo = ["id": due.id, "text": due.text, "items": due.items]
        if sound { c.sound = .default }
        return c
    }

    /// The reminder with a sound at `base`, then the quiet copies. Times that have passed are left out.
    private func schedule(_ due: Due, from base: Date) async {
        for (n, delay) in ([0] + Self.copies).enumerated() {
            let at = base.addingTimeInterval(delay)
            guard at > Date() else { continue }
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: at)
            try? await center.add(UNNotificationRequest(
                identifier: "\(due.id)#\(n)", content: content(due, sound: n == 0),
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }

    private func post(_ due: Due) async {
        try? await center.add(UNNotificationRequest(identifier: "\(due.id)#now", content: content(due, sound: false), trigger: nil))
    }

    private func clear(_ id: String) async {
        let ids = ([0] + Self.copies).indices.map { "\(id)#\($0)" } + ["\(id)#now"]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done(notification.request.content.sound == nil ? [.list] : [.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        guard let id = info["id"] as? String, let text = info["text"] as? String, let items = info["items"] as? [String],
              let due = Due(id: id, text: text, items: items) else { return done() }
        let action = response.actionIdentifier
        run {
            await self.answer(action, due)
            done()
        }
    }

    /// A button press, on the notification or on the card.
    private func answer(_ action: String, _ due: Due) async {
        events.append("\(ISO8601DateFormatter().string(from: Date())) \(action.components(separatedBy: ".").last ?? action) \(due.id)")
        switch action {
        case "snooze":
            await clear(due.id)
            let at = Date().addingTimeInterval(3600)
            snoozed[due.id] = at
            await schedule(due, from: at)
            await setCard(due, at: at)
        case "skip":
            await clear(due.id)
            await endCard(due.id)
            skipped[due.id] = due.items
            await reply()
        case UNNotificationDismissActionIdentifier:
            await post(due)
        default:  // "Log it", or a tap on the notification or the card. Both stay until the dose is saved.
            await post(due)
            toLog = due.items
            showPage()
            await reply()
        }
    }
}
