import Foundation
import WatchKit

/// One run on the watch: it keeps the app awake, reads wrist movement, and taps the wrist when it is time.
/// A nap uses a physical therapy session (1 hour at most, no Health access). A night uses a workout session.
@MainActor final class NapSession: NSObject, ObservableObject {
    enum Phase: Equatable {
        case ready, waiting, asleep, ringing
        case done(String)
    }

    struct Plan {
        let name: String
        let goal: TimeInterval
        let latest: TimeInterval  // it rings this long after the start, even with no sleep
        var early: TimeInterval = 0
        let allNight: Bool

        static let test = Plan(name: "alarm test", goal: 3600, latest: 120, allNight: true)
        static let nap = Plan(name: "nap", goal: 20 * 60, latest: 35 * 60, allNight: false)
        static func night(goalHours: Double, latestHours: Double) -> Plan {
            Plan(name: "night", goal: goalHours * 3600, latest: latestHours * 3600, early: 30 * 60, allNight: true)
        }
    }

    private enum Keeper {
        case nap(WKExtendedRuntimeSession)
        case night(WorkoutKeeper)
    }

    @Published private(set) var phase = Phase.ready
    @Published private(set) var wakeAt = Date()
    @Published private(set) var sleptMinutes = 0
    private(set) var holdToStop = false  // a night must not end by an accidental tap

    private let movementLimit = 0.05  // g, range of one axis inside a second
    private let motion = MotionMeter()
    private let log = RunLog()
    private var keeper: Keeper?
    private var timer: Timer?
    private var engine = SleepEngine()
    private var pulse = PulseTrend()
    private var lastPulse: Double?
    private(set) var rule = WakeRule(goal: 0, latest: .distantFuture)
    private var light = false
    private var blockStart = Date()
    private var activeSeconds = 0
    private var widest = 0.0
    private var samples = 0
    private var rings = 0
    private var endedAt = Date.distantPast
    private var lastTick = Date()

    override init() {
        super.init()
        #if targetEnvironment(simulator)
        showDemo()
        #endif
    }

    func start(_ plan: Plan) {
        guard keeper == nil else { return }
        let now = Date()
        engine = SleepEngine()
        pulse = PulseTrend()
        rule = WakeRule(goal: plan.goal, latest: now.addingTimeInterval(plan.latest), early: plan.early)
        wakeAt = rule.expected(slept: 0, now: now)
        (blockStart, activeSeconds, widest, samples, rings, sleptMinutes) = (now, 0, 0, 0, 0, 0)
        (light, lastPulse, lastTick) = (false, nil, now)
        log.open(at: now)
        let device = WKInterfaceDevice.current()
        device.isBatteryMonitoringEnabled = true
        log.add("start \(plan.name) goal=\(Int(plan.goal))s latest=\(Int(plan.latest))s early=\(Int(plan.early))s watchOS=\(device.systemVersion) battery=\(battery())")
        holdToStop = plan.allNight
        phase = .waiting
        if plan.allNight { keepAllNight() } else { keepForNap() }
        if !motion.start() { log.add("PROBLEM no accelerometer") }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        #if targetEnvironment(simulator)
        if keeper == nil { phase = .done("Stopped by hand") }  // the demo screens have no session
        #endif
        guard keeper != nil else { return }
        let rang = phase == .ringing
        finish(rang ? "Alarm stopped after \(rings) taps" : "Stopped by hand", ok: rang)
    }

    func reset() {
        guard Date().timeIntervalSince(endedAt) > 1.5 else { return }  // a double tap on "I'm up" must not hide the result
        phase = .ready
    }

    private func keepForNap() {
        let session = WKExtendedRuntimeSession()
        session.delegate = self
        session.start()
        keeper = .nap(session)
    }

    private func keepAllNight() {
        let workout = WorkoutKeeper()
        workout.onPulse = { [weak self] bpm in
            self?.lastPulse = bpm
            self?.pulse.add(bpm, at: Date())
        }
        workout.onNote = { [weak self] text in self?.log.add(text) }
        workout.onEnd = { [weak self] text in self?.keeperEnded(text) }
        keeper = .night(workout)
        Task {
            do {
                try await workout.start()
                log.add("workout session asked to prepare")
            } catch {
                workout.stop()
                keeperEnded("cannot start: \(error.localizedDescription)")
            }
        }
    }

    private func keeperEnded(_ text: String) {
        guard keeper != nil else { return }
        log.add("PROBLEM session ended: \(text)")
        WKInterfaceDevice.current().play(.failure)
        finish("This alarm is off. watchOS stopped it: \(text)", ok: false)
    }

    private func tick() {
        guard keeper != nil else { return }
        let now = Date()
        let gap = now.timeIntervalSince(lastTick)
        if gap > 5 { log.add("PROBLEM watchOS paused the app for \(Int(gap))s") }
        lastTick = now
        if phase == .ringing {
            rings += 1
            WKInterfaceDevice.current().play(rings < 5 ? .notification : .failure)
            if rings == 1 || rings % 10 == 0 { log.add("tap \(rings) app=\(appState())") }
            if rings >= 300 { finish("Rang for 5 minutes and nobody stopped it", ok: false) }
            return
        }
        closeSecond()
        if now.timeIntervalSince(blockStart) >= engine.rules.block { closeBlock(now) }
        let slept = engine.slept(at: now)
        if sleptMinutes != Int(slept / 60) { sleptMinutes = Int(slept / 60) }
        let expected = rule.expected(slept: slept, now: now)
        if abs(expected.timeIntervalSince(wakeAt)) >= 20 { wakeAt = expected }
        if let reason = rule.due(slept: slept, now: now, light: light) {
            log.add("alarm reason=\(reason.rawValue) slept=\(Int(slept))s goal=\(Int(rule.goal))s pulse=\(pulseText())")
            motion.stop()
            phase = .ringing
        }
    }

    private func closeSecond() {
        let second = motion.read()
        if let problem = second.problem { log.add("PROBLEM motion: \(problem)") }
        samples += second.samples
        widest = max(widest, second.range)
        if second.range > movementLimit { activeSeconds += 1 }
    }

    private func closeBlock(_ now: Date) {
        if samples == 0 {
            log.add("PROBLEM no movement data in this block")  // no data is not the same as no movement
            activeSeconds = engine.rules.activeSecondsToMove
        }
        let change = engine.add(blockStart: blockStart, activeSeconds: activeSeconds)
        light = samples > 0 && (activeSeconds > 0 || !engine.isAsleep || pulse.isUp(at: now))
        log.add("block active=\(activeSeconds) widest=\(String(format: "%.3f", widest)) samples=\(samples) pulse=\(pulseText()) light=\(light) battery=\(battery()) app=\(appState())")
        switch change {
        case .fellAsleep(let at):
            phase = .asleep
            log.add("asleep since \(at.formatted(date: .omitted, time: .standard))")
        case .wokeUp(let at):
            phase = .waiting
            log.add("awake since \(at.formatted(date: .omitted, time: .standard))")
        case nil: break
        }
        (blockStart, activeSeconds, widest, samples, lastPulse) = (now, 0, 0, 0, nil)
    }

    private func finish(_ text: String, ok: Bool) {
        timer?.invalidate()
        timer = nil
        motion.stop()
        log.add("end \(text) slept=\(Int(engine.slept(at: Date())))s battery=\(battery())")
        log.add("VERDICT \(ok && log.problems == 0 ? "OK" : "NOT OK") problems=\(log.problems)")
        let old = keeper
        keeper = nil
        endedAt = Date()
        phase = .done(text)
        switch old {
        case .nap(let session): session.invalidate()
        case .night(let workout): workout.stop()
        case nil: break
        }
        log.close()
    }

    private func pulseText() -> String { lastPulse.map { String(Int($0)) } ?? "none" }
    private func battery() -> Int { Int(WKInterfaceDevice.current().batteryLevel * 100) }
    private func appState() -> Int { WKApplication.shared().applicationState.rawValue }  // 0 active, 1 inactive, 2 background

    #if targetEnvironment(simulator)
    /// Screens for the pictures that the build makes: `-demo asleep`.
    private func showDemo() {
        sleptMinutes = 252
        holdToStop = true
        wakeAt = Calendar.current.date(bySettingHour: 7, minute: 42, second: 0, of: Date()) ?? Date()
        switch UserDefaults.standard.string(forKey: "demo") {
        case "asleep": phase = .asleep
        case "awake": phase = .waiting
        case "start":
            sleptMinutes = 0
            rule = WakeRule(goal: 8 * 3600, latest: wakeAt.addingTimeInterval(2 * 3600))
            phase = .waiting
        case "ringing": phase = .ringing
        case "slept":
            sleptMinutes = 466
            phase = .done("Alarm stopped after 12 taps")
        default: break
        }
    }
    #endif
}

extension NapSession: WKExtendedRuntimeSessionDelegate {
    nonisolated func extendedRuntimeSessionDidStart(_ session: WKExtendedRuntimeSession) {
        Task { @MainActor in log.add("nap session started") }
    }

    nonisolated func extendedRuntimeSessionWillExpire(_ session: WKExtendedRuntimeSession) {
        Task { @MainActor in
            log.add("PROBLEM session is about to end")
            if keeper != nil, phase != .ringing { phase = .ringing }  // wake him early, never not at all
        }
    }

    nonisolated func extendedRuntimeSession(_ session: WKExtendedRuntimeSession,
                                            didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
                                            error: Error?) {
        let text = "\(reason.rawValue) \(error?.localizedDescription ?? "")"
        Task { @MainActor in
            guard case .nap(let current) = keeper, current === session else { return }  // our own stop
            keeperEnded(text)
        }
    }
}
