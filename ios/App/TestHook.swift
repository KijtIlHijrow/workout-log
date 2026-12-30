import ActivityKit
import AlarmKit
import SwiftUI

extension DoseReminders {
    func testSync() {
        guard let mode = ProcessInfo.processInfo.environment["DOSE_TEST"] else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        func day(_ s: TimeInterval) -> String { f.string(from: Date().addingTimeInterval(s)) }
        let offsets: [TimeInterval] = ["relay": [-7200], "stop": [-86400 + 150], "limit": [-7200, -3600, 86400]][mode] ?? []
        testPlan(offsets.enumerated().map { n, s in
            var p: [String: Any] = ["id": day(s), "text": "Alpha + Beta \(n) in L quad", "items": ["a\(n)"], "until": day(s + 86400)]
            if mode != "limit" { p["relay"] = 1.0 }
            return p
        })
        if mode == "limit" { Task { await testLimit() } }
    }

    private func testLimit() async {
        try? await Task.sleep(for: .seconds(4))
        var out = "cards \(Activity<DoseCard>.activities.count)"
        do {
            if try await AlarmManager.shared.requestAuthorization() != .authorized { out += " alarm not allowed" }
            let alert = AlarmPresentation.Alert(title: "Rest over", stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.circle"))
            let a = AlarmAttributes<RestMetadata>(presentation: AlarmPresentation(alert: alert, countdown: .init(title: "Rest", pauseButton: nil)), metadata: RestMetadata(), tintColor: .orange)
            _ = try await AlarmManager.shared.schedule(id: UUID(), configuration: .timer(duration: 60, attributes: a))
            try? await Task.sleep(for: .seconds(2))
            out += " alarm ok, rest cards \(Activity<AlarmAttributes<RestMetadata>>.activities.count)"
        } catch { out += " alarm error \(error)" }
        for n in 1...8 {
            do {
                _ = try Activity.request(attributes: DoseCard(id: "2030-01-01T00:0\(n)", text: "x", items: [], start: Date()), content: .init(state: .init(note: "x"), staleDate: nil), pushType: nil)
            } catch { out += " extra \(n) refused: \(error)"; break }
            if n == 8 { out += " 8 extra accepted" }
        }
        UserDefaults.standard.set(out, forKey: "limit")
    }

    func testLog(_ text: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        let old = UserDefaults.standard.stringArray(forKey: "runs") ?? []
        UserDefaults.standard.set(old + ["\(f.string(from: Date())) \(UIApplication.shared.applicationState.rawValue) \(text)"], forKey: "runs")
    }
}

struct TestDump: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Text("DUMP " + DoseReminders.shared.testState()).font(.system(size: 6)).background(.yellow).accessibilityIdentifier("dump")
        }
    }
}
