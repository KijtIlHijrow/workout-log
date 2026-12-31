// swift-tools-version:5.9
// Only for the tests of the engine and the log reader (`swift test`). The app itself is built from project.yml.
import PackageDescription

let package = Package(
    name: "SleepEngine",
    targets: [
        .target(name: "SleepEngine", path: "Watch", exclude: ["NapSession.swift", "WatchApp.swift", "MotionMeter.swift", "WorkoutKeeper.swift", "RunLog.swift", "Assets.xcassets"], sources: ["SleepEngine.swift"]),
        .target(name: "SleepJournal", path: "Phone", exclude: ["PhoneApp.swift", "JournalView.swift", "CalendarSync.swift", "Assets.xcassets"], sources: ["NightLog.swift", "CalendarEntry.swift"]),
        .testTarget(name: "SleepEngineTests", dependencies: ["SleepEngine", "SleepJournal"], path: "Tests", exclude: ["demo-logs.py"]),
    ]
)
