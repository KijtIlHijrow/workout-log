import Foundation
import HealthKit

/// Keeps the app running all night with a workout session that is prepared and never started: a started workout switches
/// the wearer's Focus to Fitness. Without a workout the Watch reads the pulse less often.
/// If watchOS ends the prepared session, a real workout takes over, so the alarm still rings. It is thrown away at the end.
@MainActor final class WorkoutKeeper: NSObject {
    var onPulse: (Double) -> Void = { _ in }
    var onEnd: (String) -> Void = { _ in }
    var onNote: (String) -> Void = { _ in }
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var pulseQuery: HKQuery?

    func start() async throws {
        try await store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [HKQuantityType(.heartRate)])
        let session = try HKWorkoutSession(healthStore: store, configuration: setup)
        session.delegate = self
        self.session = session
        session.prepare()
        readPulse()
    }

    private var setup: HKWorkoutConfiguration {
        let setup = HKWorkoutConfiguration()
        setup.activityType = .mindAndBody
        setup.locationType = .indoor
        return setup
    }

    /// The pulse that the Watch measures by itself.
    private func readPulse() {
        let new: @Sendable (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, Error?) -> Void = { [weak self] _, samples, _, _, _ in
            guard let last = samples?.last as? HKQuantitySample else { return }
            let bpm = last.quantity.doubleValue(for: .count().unitDivided(by: .minute()))
            Task { @MainActor in self?.onPulse(bpm) }
        }
        let query = HKAnchoredObjectQuery(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForSamples(withStart: Date(), end: nil),
                                          anchor: nil, limit: HKObjectQueryNoLimit, resultsHandler: new)
        query.updateHandler = new
        store.execute(query)
        pulseQuery = query
    }

    private func startWorkout() async throws {
        let session = try HKWorkoutSession(healthStore: store, configuration: setup)
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: setup)
        session.delegate = self
        builder.delegate = self
        (self.session, self.builder) = (session, builder)
        let now = Date()
        session.startActivity(with: now)
        try await builder.beginCollection(at: now)
    }

    func stop() {
        onEnd = { _ in }  // our own stop is not a problem to report
        if let pulseQuery { store.stop(pulseQuery) }
        session?.end()
        builder?.discardWorkout()
        (session, builder, pulseQuery) = (nil, nil, nil)
    }

    private func ended(_ old: ObjectIdentifier, _ text: String) {
        guard let session, ObjectIdentifier(session) == old else { return }  // not the session in use
        guard builder == nil else { return onEnd(text) }
        onNote("PROBLEM prepared session ended: \(text). A workout takes over")
        self.session = nil
        Task {
            do { try await startWorkout() } catch { onEnd(error.localizedDescription) }
        }
    }
}

extension WorkoutKeeper: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ session: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState,
                                    from: HKWorkoutSessionState, date: Date) {
        let id = ObjectIdentifier(session)
        Task { @MainActor in
            onNote("workout session state \(to.rawValue)")  // 5 = prepared, 2 = running
            if to == .ended || to == .stopped { ended(id, "workout state \(to.rawValue)") }
        }
    }

    nonisolated func workoutSession(_ session: HKWorkoutSession, didFailWithError error: Error) {
        let (id, text) = (ObjectIdentifier(session), error.localizedDescription)
        Task { @MainActor in ended(id, text) }
    }
}

extension WorkoutKeeper: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(_ builder: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        let pulse = HKQuantityType(.heartRate)
        guard types.contains(pulse),
              let bpm = builder.statistics(for: pulse)?.mostRecentQuantity()?.doubleValue(for: .count().unitDivided(by: .minute()))
        else { return }
        Task { @MainActor in onPulse(bpm) }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ builder: HKLiveWorkoutBuilder) {}
}
