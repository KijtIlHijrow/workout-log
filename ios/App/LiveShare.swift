import CoreLocation
import MapKit
import SwiftUI
import UIKit

/// Shares this iPhone's position on a web link for a fixed time.
/// Started by the shortcut with myapps://live?key=KEY&to=PHONE&minutes=40: it makes a new secret link, sends the
/// first position, then opens that person's WhatsApp chat with the link typed in.
/// With &id=LINK the shortcut has made the link and sends the message itself: this app only sends the positions.
/// With &dest=LAT,LNG it also sends the arrival time there by car (Apple Maps, with traffic), asked again every minute.
/// The place itself is never sent. iOS keeps the app running in the background while it reads the location (UIBackgroundModes: location).
@MainActor final class LiveShare: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = LiveShare()

    struct Request {
        let key: String, phone: String, minutes: Int, id: String, dest: CLLocation?

        init?(_ url: URL) {
            guard url.scheme == "myapps", url.host == "live",
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
            func value(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
            guard !value("key").isEmpty, let minutes = Int(value("minutes")), (1...480).contains(minutes) else { return nil }
            key = value("key")
            phone = value("to").filter(\.isNumber)
            id = value("id")
            let point = value("dest").split(separator: ",").compactMap { Double($0) }
            dest = point.count == 2 ? CLLocation(latitude: point[0], longitude: point[1]) : nil
            self.minutes = minutes
        }
    }

    private struct Session { let key: String, id: String, until: Date, dest: CLLocation? }
    private struct EtaClock { var arrival: Date?, asked = Date.distantPast, answered = Date.distantPast }
    private struct Started: Decodable { let id: String }

    @Published private(set) var until: Date?
    @Published var problem: String?

    private static let api = URL(string: "https://cnetfzepibbdrmnwdqmy.supabase.co/functions/v1/live-share")!
    private static let page = "https://kijtilhijrow.github.io/workout-log/live/#"
    private static let sendEvery: TimeInterval = 5
    private static let askEvery: TimeInterval = 60
    private static let etaGoodFor: TimeInterval = 300  // no newer answer from Maps: the page shows no time, not an old one

    private let manager = CLLocationManager()
    private var waiting: Request?      // until iOS has the location answer
    private var session: Session?
    private var latest: CLLocation?
    private var lastSend = Date.distantPast
    private var sending = false
    private var eta = EtaClock()
    private var timer: Timer?

    override private init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
    }

    func open(_ url: URL) {
        guard let request = Request(url) else { return }
        problem = nil
        waiting = request
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            begin()
        }
    }

    func stop() {
        guard let ended = session else { return }
        finish()
        Task { _ = try? await Self.post(["action": "stop", "id": ended.id], key: ended.key) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus != .notDetermined { begin() }
    }

    private func begin() {
        guard let request = waiting else { return }
        waiting = nil
        guard [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) else {
            problem = "My Apps may not use your location. Turn it on in Settings, Privacy & Security, Location Services, My Apps."
            return
        }
        stop()
        latest = nil
        manager.allowsBackgroundLocationUpdates = true
        manager.startUpdatingLocation()
        Task { await start(request) }
    }

    private func start(_ request: Request) async {
        do {
            var id = request.id
            if id.isEmpty {
                let data = try await Self.post(["action": "start", "minutes": request.minutes], key: request.key)
                id = try JSONDecoder().decode(Started.self, from: data).id
            }
            let end = Date().addingTimeInterval(TimeInterval(request.minutes * 60))
            session = Session(key: request.key, id: id, until: end, dest: request.dest)
            eta = EtaClock()
            until = end
            lastSend = .distantPast
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            tick()
            guard request.id.isEmpty else { return }
            let words = "My live location for \(request.minutes) min: \(Self.page)\(id)"
            var chat = URLComponents(string: "https://wa.me/\(request.phone)")!
            chat.queryItems = [URLQueryItem(name: "text", value: words)]
            await UIApplication.shared.open(chat.url!)
        } catch {
            finish()
            problem = "Live location did not start. Check your connection and run the shortcut again."
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        latest = locations.last ?? latest
        tick()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}  // iOS keeps trying; the page shows the age

    private func tick() {
        guard let live = session else { return }
        if Date() >= live.until { return finish() }
        askEta(live)
        guard let spot = latest, !sending, Date().timeIntervalSince(lastSend) >= Self.sendEvery else { return }
        sending = true
        lastSend = Date()
        Task {
            defer { sending = false }
            var body: [String: Any] = ["action": "update", "id": live.id, "lat": spot.coordinate.latitude,
                                       "lng": spot.coordinate.longitude, "acc": max(0, spot.horizontalAccuracy),
                                       "age_s": max(0, Date().timeIntervalSince(spot.timestamp))]
            if let arrival = eta.arrival, Date().timeIntervalSince(eta.answered) < Self.etaGoodFor {
                body["eta_s"] = max(0, arrival.timeIntervalSinceNow)
            }
            do {
                _ = try await Self.post(body, key: live.key)
            } catch URLError.resourceUnavailable {
                if session?.id == live.id { finish() }  // the server says this share is over
            } catch {}  // no signal: the next tick sends the newest position
        }
    }

    private func askEta(_ live: Session) {
        guard let dest = live.dest, let spot = latest, Date().timeIntervalSince(eta.asked) >= Self.askEvery else { return }
        eta.asked = Date()
        let trip = MKDirections.Request()
        trip.source = MKMapItem(location: spot, address: nil)
        trip.destination = MKMapItem(location: dest, address: nil)
        trip.transportType = .automobile
        Task {
            guard let seconds = try? await MKDirections(request: trip).calculateETA().expectedTravelTime,
                  session?.id == live.id else { return }
            eta.arrival = Date().addingTimeInterval(seconds)
            eta.answered = Date()
        }
    }

    private func finish() {
        timer?.invalidate()
        timer = nil
        session = nil
        until = nil
        latest = nil
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    private static func post(_ body: [String: Any], key: String) async throws -> Data {
        var request = URLRequest(url: api, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 410: throw URLError(.resourceUnavailable)
        default: throw URLError(.badServerResponse)
        }
    }
}

/// Bar at the bottom of My Apps while a share is on.
struct LiveShareBar: View {
    @ObservedObject private var share = LiveShare.shared

    var body: some View {
        if let until = share.until {
            HStack {
                Image(systemName: "location.fill")
                Text("Sharing live location, ") + Text(until, style: .timer).monospacedDigit()
                Spacer()
                Button("Stop") { share.stop() }.buttonStyle(.borderedProminent).tint(.red)
            }
            .font(.subheadline)
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 12)
        }
    }
}
