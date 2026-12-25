import Foundation

/// Decides from wrist movement when the wearer is asleep, and counts only the time asleep.
/// It gets one block of movement at a time: `activeSeconds` = seconds in the block with movement.
struct SleepEngine {
    struct Rules {
        var block: TimeInterval = 30
        var activeSecondsToMove = 2  // fewer than this in a block is a twitch, not movement
        var stillBlocksToSleep = 12  // 6 minutes with no movement = asleep, counted back to the first still block
        var movingBlocksToWake = 2  // this many moving blocks in the last `wakeWindow` = awake
        var wakeWindow = 4
    }

    enum Change: Equatable {
        case fellAsleep(at: Date)
        case wokeUp(at: Date)
    }

    let rules: Rules
    private(set) var asleepSince: Date?
    private var finishedSleep: TimeInterval = 0
    private var stillSince: Date?
    private var stillBlocks = 0
    private var recentMoves: [(start: Date, moved: Bool)] = []

    init(rules: Rules = Rules()) { self.rules = rules }

    var isAsleep: Bool { asleepSince != nil }

    func slept(at now: Date) -> TimeInterval {
        finishedSleep + (asleepSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    mutating func add(blockStart: Date, activeSeconds: Int) -> Change? {
        let moved = activeSeconds >= rules.activeSecondsToMove
        if let since = asleepSince {
            recentMoves.append((blockStart, moved))
            if recentMoves.count > rules.wakeWindow { recentMoves.removeFirst() }
            let moves = recentMoves.filter(\.moved)
            guard moves.count >= rules.movingBlocksToWake, let first = moves.first else { return nil }
            finishedSleep += max(0, first.start.timeIntervalSince(since))
            asleepSince = nil
            stillSince = nil
            stillBlocks = 0
            return .wokeUp(at: first.start)
        }
        if moved {
            stillSince = nil
            stillBlocks = 0
            return nil
        }
        let start = stillSince ?? blockStart
        stillSince = start
        stillBlocks += 1
        guard stillBlocks >= rules.stillBlocksToSleep else { return nil }
        asleepSince = start
        recentMoves = []
        return .fellAsleep(at: start)
    }
}

/// When the alarm rings: at the sleep goal, or at the latest time if the goal is not reached.
struct WakeRule {
    enum Reason: String { case goal, latest }
    let goal: TimeInterval
    let latest: Date

    func due(slept: TimeInterval, now: Date) -> Reason? {
        if slept >= goal { return .goal }
        if now >= latest { return .latest }
        return nil
    }
}
