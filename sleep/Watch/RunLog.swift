import Foundation
import WatchConnectivity

/// The text log of one run. Each line goes to the disk at once, so a crash in the night still leaves a log.
/// The iPhone gets the file at the end, or at the next start of the app.
@MainActor final class RunLog: NSObject {
    private(set) var problems = 0
    private var file: URL?

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func open(at start: Date) {
        problems = 0
        let url = URL.documentsDirectory.appending(path: "sleep-\(Int(start.timeIntervalSince1970)).txt")
        try? Data().write(to: url)
        file = url
    }

    func add(_ text: String) {
        guard let file, let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        if text.contains("PROBLEM") { problems += 1 }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data("\(Date().formatted(date: .omitted, time: .standard)) \(text)\n".utf8))
    }

    func close() {
        file = nil
        sendAll()
    }

    /// Sends each finished log that is still here. A log leaves the watch only after the iPhone has it.
    private func sendAll() {
        guard WCSession.default.activationState == .activated else { return }
        let onTheWay = Set(WCSession.default.outstandingFileTransfers.map(\.file.fileURL.lastPathComponent))
        let files = (try? FileManager.default.contentsOfDirectory(at: .documentsDirectory, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension == "txt" && url.lastPathComponent != file?.lastPathComponent
            && !onTheWay.contains(url.lastPathComponent) {
            WCSession.default.transferFile(url, metadata: nil)
        }
    }
}

extension RunLog: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in sendAll() }
    }

    nonisolated func session(_ session: WCSession, didFinish transfer: WCSessionFileTransfer, error: Error?) {
        if error == nil { try? FileManager.default.removeItem(at: transfer.file.fileURL) }
    }
}
