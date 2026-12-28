import SwiftUI
import WatchConnectivity

/// The iPhone half of the test app. It only keeps the logs that the watch sends (Files app, or a cable to the PC).
@main struct SleepAlarmApp: App {
    @StateObject private var inbox = LogInbox()
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List(inbox.logs, id: \.self) { url in
                    NavigationLink(url.lastPathComponent) {
                        ScrollView {
                            Text((try? String(contentsOf: url, encoding: .utf8)) ?? "Cannot read this log")
                                .font(.caption.monospaced())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                        }
                    }
                }
                .overlay {
                    if inbox.logs.isEmpty {
                        ContentUnavailableView("No tests yet", systemImage: "applewatch", description: Text(inbox.state))
                    }
                }
                .navigationTitle("Sleep Alarm")
            }
        }
    }
}

@MainActor final class LogInbox: NSObject, ObservableObject {
    @Published private(set) var logs: [URL] = []
    @Published private(set) var state = "Open Sleep Alarm on your watch."

    override init() {
        super.init()
        reload()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: .documentsDirectory, includingPropertiesForKeys: nil)) ?? []
        logs = files.filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func show(installed: Bool) {
        state = installed ? "Open Sleep Alarm on your watch." : "Sleep Alarm is not on your watch yet."
    }
}

extension LogInbox: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let target = URL.documentsDirectory.appending(path: file.fileURL.lastPathComponent)
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.moveItem(at: file.fileURL, to: target)
        Task { @MainActor in reload() }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let installed = session.isWatchAppInstalled
        Task { @MainActor in show(installed: installed) }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        let installed = session.isWatchAppInstalled
        Task { @MainActor in show(installed: installed) }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
