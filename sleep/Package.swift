// swift-tools-version:5.9
// Only for the engine tests (`swift test`). The app itself is built from project.yml.
import PackageDescription

let package = Package(
    name: "SleepEngine",
    targets: [
        .target(name: "SleepEngine", path: "Watch", exclude: ["NapSession.swift", "WatchApp.swift", "MotionMeter.swift", "WorkoutKeeper.swift", "RunLog.swift", "Assets.xcassets"], sources: ["SleepEngine.swift"]),
        .testTarget(name: "SleepEngineTests", dependencies: ["SleepEngine"], path: "Tests"),
    ]
)
