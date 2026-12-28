import Foundation

struct MotionRefresh {
    private var checked = false

    mutating func beginIfNeeded(enabled: Bool, authorized: Bool) -> Bool {
        guard enabled, authorized, !checked else { return false }
        checked = true
        return true
    }
}

struct MotionChange {
    let time: Date
    let running: Bool?

    init(at time: Date, confident: Bool, unknown: Bool, running: Bool, other: [Bool]) {
        self.time = time
        let exclusive = other.filter { $0 }.count + (running ? 1 : 0) == 1
        self.running = confident && !unknown && exclusive ? running : nil
    }
}

struct RunCandidate: Identifiable, Equatable {
    let start: Date
    let end: Date
    var id: Date { start }

    static func detect(_ changes: [MotionChange], in window: ClosedRange<Date>) -> [Self]? {
        var candidates: [Self] = []
        var start: Date?
        var previous: Date?
        for change in changes {
            if let previous, change.time <= previous { return nil }
            previous = change.time
            guard window.contains(change.time) else { continue }
            if change.running == true {
                if start == nil { start = change.time }
            } else {
                // Only a definite change to another activity closes a candidate.
                if change.running == false, let start, change.time.timeIntervalSince(start) >= 300 {
                    candidates.append(Self(start: start, end: change.time))
                }
                start = nil
            }
        }
        return candidates.reversed()
    }
}
