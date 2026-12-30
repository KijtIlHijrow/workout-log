import ActivityKit
import UIKit
import UserNotifications
import WebKit

/// Reminders for the Doses page. The page works out what is due and posts the plan to "doses":
/// {plan: [{id: "2026-12-25T13:30", text: "names", items: [ids], until: "2026-12-27T13:30"}]}, each id once, soonest first.
/// The id is the local due time. A dose that is logged is no longer in the plan, so its reminder goes away.
/// Every sync replaces all waiting notifications, so running it twice does no harm.
///
/// iOS has no notification that cannot be cleared. So a swiped one is posted again at once (the dismiss action),
/// and quiet copies follow later, because iOS does not tell the app about "Clear All".
/// iOS also moves a notification down to the older ones after an unlock. So each due dose gets a card too (DoseCard, a
/// Live Activity), which stays on the Lock Screen. iOS ends a card after 8 hours, so the next card takes over before that.
/// iOS refuses new cards from the background ("visibility"), so the next ones are set in advance: when the app opens, on
/// each plan and on a card button. When a card starts, iOS mostly wakes the app, which then removes the old one.
@MainActor final class DoseReminders: NSObject, WKScriptMessageHandler, @preconcurrency UNUserNotificationCenterDelegate {
    static let shared = DoseReminders()
    weak var web: WKWebView?

    private struct Due {
        let id: String, text: String, items: [String], at: Date, until: Date, relay: TimeInterval

        static func date(_ id: String) -> Date? {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd'T'HH:mm"
            return f.date(from: id)
        }

        init?(id: String, text: String, items: [String], until: String? = nil, relay: TimeInterval? = nil) {
            guard let at = Self.date(id) else { return nil }
            self.id = id
            self.text = text
            self.items = items
            self.at = at
            self.until = until.flatMap { Self.date($0) } ?? .distantFuture
            self.relay = relay ?? 7.5 * 3600
        }

        init?(_ raw: [String: Any]) {
            guard let id = raw["id"] as? String, let text = raw["text"] as? String,
                  let items = raw["items"] as? [String] else { return nil }
            self.init(id: id, text: text, items: items, until: raw["until"] as? String, relay: (raw["relay"] as? Double).map { $0 * 60 })
        }
    }

    private static let category = "dose"
    private static let copies: [TimeInterval] = [3600, 3 * 3600, 6 * 3600]
    private static let maxDue = 15  // iOS keeps 64 waiting notifications: 15 doses x (1 + 3 copies) = 60
    private static let maxCards = 5  // iOS limits the cards of one app, and the waiting ones count too
    private static let maxCarded = 3  // doses that get a card
    private let center = UNUserNotificationCenter.current()
    private let store = UserDefaults.standard
    private var last: Task<Void, Never>?
    private var cardError = ""
    private var toLog: [String] = []  // items from "Log it", until the page has taken them

    private var plan: [[String: Any]] {  // the page's last plan, for when iOS starts the app without the page
        get { store.array(forKey: "dose-plan") as? [[String: Any]] ?? [] }
        set { store.set(newValue, forKey: "dose-plan") }
    }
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
        run { await self.syncCards() }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { _ = self.run { await self.syncCards() } }
        }
        Task {
            for await card in Activity<DoseCard>.activityUpdates {
                Task {
                    for await state in card.activityStateUpdates where state == .active { self.run { await self.syncCards() } }
                }
            }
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
        run {
            self.plan = raw
            await self.sync(raw.compactMap { Due($0) })
        }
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
        await syncCards()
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

    func testPlan(_ raw: [[String: Any]]) { run { self.plan = raw; await self.sync(raw.compactMap { Due($0) }) } }
    func testState() -> String {
        Activity<DoseCard>.activities.map { "\($0.attributes.id)=\($0.activityState)@\($0.attributes.start.formatted(date: .omitted, time: .standard))" }.sorted().joined(separator: "; ")
            + " | error: \(cardError) | runs: \((UserDefaults.standard.stringArray(forKey: "runs") ?? []).joined(separator: " / ")) | limit: \(UserDefaults.standard.string(forKey: "limit") ?? "") | skipped: \(skipped.keys.sorted())"
    }

    // MARK: cards

    private func carded(_ id: String) -> Due? {
        Activity<DoseCard>.activities.first { $0.attributes.id == id }
            .flatMap { Due(id: id, text: $0.attributes.text, items: $0.attributes.items) }
    }

    private struct Slot { let due: Due, base: Date, start: Date }

    /// Make the cards match the plan. First the cards on screen and the ones that take over from them, then the doses to
    /// come, then more take-over cards with the places that are left.
    private func syncCards() async {
        let now = Date()
        cardError = ""
        let dues = plan.compactMap { Due($0) }.filter { skipped[$0.id] == nil && $0.until > now }.prefix(Self.maxCarded)
        var keep = Set<String>()  // Activity ids
        var ranked: [(rank: Int, slot: Slot)] = []
        let live = Activity<DoseCard>.activities.filter { [.active, .stale, .pending].contains($0.activityState) }

        for due in dues {
            let base = snoozed[due.id] ?? due.at
            let mine = live.filter { Self.fits($0.attributes, due, base) }.sorted { $0.attributes.start < $1.attributes.start }
            // A card can still read "pending" in the moment that it starts.
            let current = mine.last { $0.activityState != .pending || $0.attributes.start <= now }
            let begin = base > now ? base : (current?.attributes.start ?? now)
            for n in 0..<Self.maxCards {
                let start = begin + Double(n) * due.relay
                if n > 0, start >= due.until { break }
                if n > 1, start <= now { continue }
                let rank = base > now ? 2 + 2 * n : n < 2 ? n : 1 + 2 * (n - 1)
                ranked.append((rank, Slot(due: due, base: base, start: n == 1 ? max(start, now + 5) : start)))
            }
        }
        let wanted = ranked.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element.slot)

        var missing: [Slot] = []
        for slot in wanted.prefix(Self.maxCards) {
            let card = live.first {
                !keep.contains($0.id) && Self.fits($0.attributes, slot.due, slot.base) && abs($0.attributes.start.timeIntervalSince(slot.start)) < 1
            }
            if let card { keep.insert(card.id) } else { missing.append(slot) }
        }

        // In the background iOS may refuse a new card, so an old one that is on screen stays until the new one is accepted.
        let refusable = UIApplication.shared.applicationState != .active
        var waiting: [Activity<DoseCard>] = []
        for card in Activity<DoseCard>.activities where !keep.contains(card.id) {
            let replaced = missing.contains { $0.due.id == card.attributes.id }
            if refusable, replaced, card.activityState != .pending { waiting.append(card) }
            else { await card.end(nil, dismissalPolicy: .immediate) }
        }
        testLog("live \(live.count) keep \(keep.count) missing \(missing.count)")
        var refused = Set<String>()
        for slot in missing {
            do { try request(slot, now: now); testLog("set \(slot.start.formatted(date: .omitted, time: .standard))") } catch {
                testLog("REFUSED \(slot.start.formatted(date: .omitted, time: .standard)) \(error)")
                cardError = "\(error)"
                refused.insert(slot.due.id)
            }
        }
        for card in waiting {
            guard refused.contains(card.attributes.id), !keep.contains(where: { id in live.contains { $0.id == id && $0.attributes.id == card.attributes.id } }) else {
                await card.end(nil, dismissalPolicy: .immediate)
                continue
            }
            let again = snoozed[card.attributes.id].map { " Rings again at \($0.formatted(date: .omitted, time: .shortened))." } ?? ""
            await card.update(ActivityContent(state: .init(note: "Due at \(card.attributes.time). Not logged yet." + again), staleDate: nil))
        }
    }

    private static func fits(_ card: DoseCard, _ due: Due, _ base: Date) -> Bool {
        card.id == due.id && card.text == due.text && card.relay == due.relay
            && card.base.map { abs($0.timeIntervalSince(base)) < 1 } == true && card.until == due.until
    }

    private func request(_ slot: Slot, now: Date) throws {
        let due = slot.due
        let card = DoseCard(id: due.id, text: due.text, items: due.items, start: slot.start,
                            base: slot.base, until: due.until, relay: due.relay)
        let content = ActivityContent(state: DoseCard.ContentState(note: "Due at \(card.time). Not logged yet."), staleDate: nil)
        guard slot.start > now else {
            _ = try Activity.request(attributes: card, content: content, pushType: nil)
            return
        }
        // iOS wants an alert for each card that starts by itself. A take-over card gets a file with no sound.
        let takesOver = slot.start > slot.base + 1
        _ = try Activity.request(
            attributes: card, content: content, pushType: nil, style: .standard,
            alertConfiguration: AlertConfiguration(title: "\(due.text)", body: "Due at \(card.time)",
                                                   sound: takesOver ? .named("silence.wav") : .default),
            start: slot.start)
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
            await syncCards()
        case "skip":
            await clear(due.id)
            skipped[due.id] = due.items
            await syncCards()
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
