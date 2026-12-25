import CoreMotion
import Foundation
import WatchConnectivity
import WatchKit

/// One run on the watch: it keeps the app awake, reads wrist movement, and taps the wrist when it is time.
/// No HealthKit: WatchBridge does not give a free Apple ID that permission. A physical therapy session runs
/// for up to 1 hour in the background, which is enough for a nap and not for a night.
@MainActor final class NapSession: NSObject, ObservableObject {
    enum Phase: Equatable {
        case ready, waiting, asleep, ringing
        case done(String)
    }

    @Published private(set) var phase = Phase.ready
    @Published private(set) var wakeAt = Date()
    @Published private(set) var sleptMinutes = 0

    private let movementLimit = 0.05  // g, range of one axis inside a second
    private let motion = CMMotionManager()
    private let motionQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    private var runtime: WKExtendedRuntimeSession?
    private var timer: Timer?
    private var engine = SleepEngine()
    private var rule: WakeRule?
    private var started = Date()
    private var second: [SIMD3<Double>] = []
    private var blockStart = Date()
    private var activeSeconds = 0
    private var widest = 0.0
    private var samples = 0
    private var rings = 0
    private var log: [String] = []

    override init() {
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    /// `latest` is the time after which it rings even with no sleep.
    func start(name: String, goal: TimeInterval, latest: TimeInterval) {
        guard runtime == nil else { return }
        let now = Date()
        started = now
        engine = SleepEngine()
        rule = WakeRule(goal: goal, latest: now.addingTimeInterval(latest))
        wakeAt = now.addingTimeInterval(latest)
        (blockStart, activeSeconds, widest, samples, rings, sleptMinutes) = (now, 0, 0, 0, 0, 0)
        second = []
        log = []
        let device = WKInterfaceDevice.current()
        device.isBatteryMonitoringEnabled = true
        note("start \(name) goal=\(Int(goal))s latest=\(Int(latest))s watchOS=\(device.systemVersion) battery=\(battery())")

        let session = WKExtendedRuntimeSession()
        session.delegate = self
        session.start()
        runtime = session
        phase = .waiting

        guard motion.isAccelerometerAvailable else {
            note("PROBLEM no accelerometer")
            return
        }
        motion.accelerometerUpdateInterval = 1.0 / 10
        motion.startAccelerometerUpdates(to: motionQueue) { [weak self] data, error in
            let sample = data.map { SIMD3($0.acceleration.x, $0.acceleration.y, $0.acceleration.z) }
            let problem = error?.localizedDescription
            Task { @MainActor in self?.take(sample, problem) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        guard runtime != nil else { return }
        let rang = phase == .ringing
        finish(rang ? "Alarm stopped after \(rings) taps" : "Stopped by hand", ok: rang)
    }

    func reset() { phase = .ready }

    private func take(_ sample: SIMD3<Double>?, _ problem: String?) {
        if let problem { note("PROBLEM motion: \(problem)") }
        if let sample { second.append(sample) }
    }

    private func tick() {
        guard let rule, runtime != nil else { return }
        let now = Date()
        if phase == .ringing {
            rings += 1
            WKInterfaceDevice.current().play(rings < 5 ? .notification : .failure)
            if rings == 1 || rings % 10 == 0 { note("tap \(rings) app=\(appState())") }
            if rings >= 300 { finish("Rang for 5 minutes and nobody stopped it", ok: false) }
            return
        }
        closeSecond()
        if now.timeIntervalSince(blockStart) >= engine.rules.block { closeBlock(now) }
        let slept = engine.slept(at: now)
        sleptMinutes = Int(slept / 60)
        if engine.isAsleep { wakeAt = min(rule.latest, now.addingTimeInterval(rule.goal - slept)) } else { wakeAt = rule.latest }
        if let reason = rule.due(slept: slept, now: now) {
            note("alarm reason=\(reason.rawValue) slept=\(Int(slept))s late=\(Int(now.timeIntervalSince(wakeAt)))s")
            motion.stopAccelerometerUpdates()
            phase = .ringing
        }
    }

    private func closeSecond() {
        guard let first = second.first else { return }
        let low = second.reduce(first) { pointwiseMin($0, $1) }
        let high = second.reduce(first) { pointwiseMax($0, $1) }
        let range = (high - low).max()
        samples += second.count
        widest = max(widest, range)
        if range > movementLimit { activeSeconds += 1 }
        second = []
    }

    private func closeBlock(_ now: Date) {
        note("block active=\(activeSeconds) widest=\(String(format: "%.3f", widest)) samples=\(samples) app=\(appState())")
        if samples == 0 {
            note("PROBLEM no movement data in this block")  // no data is not the same as no movement
            activeSeconds = engine.rules.activeSecondsToMove
        }
        switch engine.add(blockStart: blockStart, activeSeconds: activeSeconds) {
        case .fellAsleep(let at):
            phase = .asleep
            note("asleep since \(clock(at))")
        case .wokeUp(let at):
            phase = .waiting
            note("awake since \(clock(at))")
        case nil: break
        }
        (blockStart, activeSeconds, widest, samples) = (now, 0, 0, 0)
    }

    private func finish(_ text: String, ok: Bool) {
        timer?.invalidate()
        timer = nil
        motion.stopAccelerometerUpdates()
        note("end \(text) slept=\(Int(engine.slept(at: Date())))s battery=\(battery())")
        let problems = log.filter { $0.contains("PROBLEM") }.count
        note("VERDICT \(ok && problems == 0 ? "OK" : "PROBLEM") problems=\(problems)")
        let session = runtime
        runtime = nil
        rule = nil
        session?.invalidate()
        phase = .done(text)
        send()
    }

    private func send() {
        let text = log.joined(separator: "\n")
        let name = "sleep-\(Int(started.timeIntervalSince1970)).txt"
        try? text.write(to: URL.documentsDirectory.appending(path: name), atomically: true, encoding: .utf8)
        if WCSession.default.activationState == .activated {
            WCSession.default.transferUserInfo(["name": name, "log": text])
        }
    }

    private func note(_ text: String) { log.append("\(clock(Date())) \(text)") }
    private func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .standard) }
    private func battery() -> Int { Int(WKInterfaceDevice.current().batteryLevel * 100) }
    private func appState() -> Int { WKApplication.shared().applicationState.rawValue }  // 0 active, 1 inactive, 2 background
}

extension NapSession: WKExtendedRuntimeSessionDelegate {
    nonisolated func extendedRuntimeSessionDidStart(_ session: WKExtendedRuntimeSession) {
        Task { @MainActor in note("session started, ends \(session.expirationDate.map { clock($0) } ?? "?")") }
    }

    nonisolated func extendedRuntimeSessionWillExpire(_ session: WKExtendedRuntimeSession) {
        Task { @MainActor in
            note("PROBLEM session is about to end")
            if runtime != nil, phase != .ringing { phase = .ringing }  // wake him early, never not at all
        }
    }

    nonisolated func extendedRuntimeSession(_ session: WKExtendedRuntimeSession,
                                            didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
                                            error: Error?) {
        let text = "\(reason.rawValue) \(error?.localizedDescription ?? "")"
        Task { @MainActor in
            guard session === runtime else { return }  // our own stop
            note("PROBLEM session ended: \(text)")
            finish("watchOS stopped the session", ok: false)
        }
    }
}

extension NapSession: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
}
