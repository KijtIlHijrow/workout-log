import AlarmKit
import SwiftUI
import WebKit

/// The Workout Log's rest bar posts "rest" with the seconds; this starts an AlarmKit timer.
final class RestTimer: NSObject, WKScriptMessageHandler {
    weak var web: WKWebView?
    private var current: UUID?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let seconds = (message.body as? Double) ?? 120
        Task { @MainActor in
            let text: String
            do {
                try await start(seconds: seconds)
                text = "Rest timer started"
            } catch {
                text = "Rest timer did not start: \(error.localizedDescription)"
            }
            let js = "window.wlRestResult && window.wlRestResult(\(String(reflecting: text)))"
            _ = try? await web?.evaluateJavaScript(js)
        }
    }

    @MainActor private func start(seconds: Double) async throws {
        let manager = AlarmManager.shared
        if manager.authorizationState != .authorized {
            guard try await manager.requestAuthorization() == .authorized else {
                throw RestError.notAllowed
            }
        }
        if let old = current { try? manager.cancel(id: old) }
        let alert = AlarmPresentation.Alert(
            title: "Rest over",
            stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.circle")
        )
        let countdown = AlarmPresentation.Countdown(title: "Rest", pauseButton: nil)
        let attributes = AlarmAttributes<RestMetadata>(
            presentation: AlarmPresentation(alert: alert, countdown: countdown),
            metadata: RestMetadata(),
            tintColor: .orange
        )
        let id = UUID()
        _ = try await manager.schedule(id: id, configuration: .timer(duration: seconds, attributes: attributes))
        current = id
    }
}

enum RestError: LocalizedError {
    case notAllowed
    var errorDescription: String? { "allow alarms for My Apps in Settings" }
}
