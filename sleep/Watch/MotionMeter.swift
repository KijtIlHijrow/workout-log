import CoreMotion
import Foundation

/// Reads wrist movement at 10 Hz off the main thread, and gives the widest move since the last read.
final class MotionMeter: @unchecked Sendable {
    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    private let lock = NSLock()
    private var low = SIMD3<Double>(repeating: .infinity)
    private var high = SIMD3<Double>(repeating: -.infinity)
    private var samples = 0
    private var problem: String?

    /// False when the watch has no accelerometer.
    func start() -> Bool {
        guard manager.isAccelerometerAvailable else { return false }
        _ = read()
        manager.accelerometerUpdateInterval = 1.0 / 10
        manager.startAccelerometerUpdates(to: queue) { [weak self] data, error in self?.take(data, error) }
        return true
    }

    func stop() { manager.stopAccelerometerUpdates() }

    /// `range` is the largest range of one axis in g, 0 with no samples.
    func read() -> (range: Double, samples: Int, problem: String?) {
        lock.lock()
        defer {
            (low, high, samples, problem) = (SIMD3(repeating: .infinity), SIMD3(repeating: -.infinity), 0, nil)
            lock.unlock()
        }
        return (samples == 0 ? 0 : (high - low).max(), samples, problem)
    }

    private func take(_ data: CMAccelerometerData?, _ error: Error?) {
        lock.lock()
        defer { lock.unlock() }
        if let error { problem = error.localizedDescription }
        guard let a = data?.acceleration else { return }
        let sample = SIMD3(a.x, a.y, a.z)
        low = pointwiseMin(low, sample)
        high = pointwiseMax(high, sample)
        samples += 1
    }
}
