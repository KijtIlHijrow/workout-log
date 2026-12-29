import Foundation
import HealthKit

/// Keeps the app running all night with a workout session, and passes on the pulse. The workout is thrown away at the end.
/// Any workout session starts the Fitness Focus, also one that is only prepared (tried on 29 Dec 2026): only the iPhone switch stops that.
@MainActor final class WorkoutKeeper: NSObject {
    var onPulse: (Double) -> Void = { _ in }
    var onEnd: (String) -> Void = { _ in }
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?

    func start() async throws {
        try await store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [HKQuantityType(.heartRate)])
        let setup = HKWorkoutConfiguration()
        setup.activityType = .mindAndBody
        setup.locationType = .indoor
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
        session?.end()
        builder?.discardWorkout()
        (session, builder) = (nil, nil)
    }
}

extension WorkoutKeeper: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ session: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState,
                                    from: HKWorkoutSessionState, date: Date) {
        guard to == .ended || to == .stopped else { return }
        Task { @MainActor in onEnd("workout state \(to.rawValue)") }
    }

    nonisolated func workoutSession(_ session: HKWorkoutSession, didFailWithError error: Error) {
        let text = error.localizedDescription
        Task { @MainActor in onEnd(text) }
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
