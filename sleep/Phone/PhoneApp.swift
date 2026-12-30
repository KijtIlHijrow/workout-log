import SwiftUI
import WatchConnectivity

/// The iPhone half of the app. It keeps the logs that the watch sends (also in the Files app), and shows each night in plain words.
@main struct SleepAlarmApp: App {
    @StateObject private var inbox = LogInbox()
    var body: some Scene {
        WindowGroup { RootView(inbox: inbox).preferredColorScheme(.dark) }
    }
}

/// Opens on the newest night. The calendar button lists the older ones.
struct RootView: View {
    @ObservedObject var inbox: LogInbox
    @State private var picked: URL?
    @State private var showList = UserDefaults.standard.string(forKey: "demo") == "list"
    @State private var showRaw = false

    private var entry: LogInbox.Entry? { inbox.entries.first { $0.id == picked } ?? inbox.entries.first }

    var body: some View {
        NavigationStack {
            Group {
                if let entry {
                    if let night = entry.night {
                        JournalView(night: night) { showRaw = true }.id(entry.id)
                    } else {
                        RawLog(url: entry.id)
                    }
                } else {
                    ContentUnavailableView("No nights yet", systemImage: "moon.zzz", description: Text(inbox.state))
                }
            }
            .navigationTitle(entry?.title ?? "Sleep Alarm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !inbox.entries.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("All nights", systemImage: "calendar") { showList = true }
                    }
                }
            }
        }
        .sheet(isPresented: $showList) { list }
        .sheet(isPresented: $showRaw) {
            if let entry {
                NavigationStack { RawLog(url: entry.id).navigationTitle("Raw log").navigationBarTitleDisplayMode(.inline) }
            }
        }
    }

    private var list: some View {
        NavigationStack {
            List(inbox.entries) { entry in
                Button {
                    picked = entry.id
                    showList = false
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(entry.title)
                            if entry.night?.isNap == true { Text("Nap").font(.footnote).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Text(entry.night.map { NightLog.duration($0.slept) } ?? "Raw text").foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
            }
            .navigationTitle("All nights")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct RawLog: View {
    let url: URL
    var body: some View {
        ScrollView {
            Text((try? String(contentsOf: url, encoding: .utf8)) ?? "Cannot read this log")
                .font(.caption.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
    }
}

@MainActor final class LogInbox: NSObject, ObservableObject {
    /// A log to show: a night or nap, or a file that cannot be read (`night` is nil) and shows as text.
    struct Entry: Identifiable {
        let id: URL
        let night: NightLog?
        var title: String { night?.title ?? id.lastPathComponent }
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var state = "Open Sleep Alarm on your watch."

    override init() {
        super.init()
        reload()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: .documentsDirectory, includingPropertiesForKeys: nil)) ?? []
        entries = files.filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent > $1.lastPathComponent }.compactMap { url -> Entry? in
            switch NightLog.read(name: url.lastPathComponent, text: (try? String(contentsOf: url, encoding: .utf8)) ?? "") {
            case .run(let night): return Entry(id: url, night: night)
            case .unreadable: return Entry(id: url, night: nil)
            case .empty: return nil
            }
        }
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
