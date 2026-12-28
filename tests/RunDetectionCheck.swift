import Foundation

@main
struct RunDetectionCheck {
    static func main() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let window = start...start.addingTimeInterval(3600)
        func change(_ seconds: TimeInterval, running: Bool = true, confident: Bool = true,
                    unknown: Bool = false, other: [Bool] = []) -> MotionChange {
            MotionChange(at: start.addingTimeInterval(seconds), confident: confident,
                         unknown: unknown, running: running, other: other)
        }
        func stop(_ seconds: TimeInterval) -> MotionChange {
            change(seconds, running: false, other: [true])
        }
        func detect(_ changes: [MotionChange]) -> [RunCandidate]? {
            RunCandidate.detect(changes, in: window)
        }

        let first = RunCandidate(start: start, end: start.addingTimeInterval(300))
        var refresh = MotionRefresh()
        precondition(!refresh.beginIfNeeded(enabled: false, authorized: true))
        precondition(!refresh.beginIfNeeded(enabled: true, authorized: false))
        precondition(refresh.beginIfNeeded(enabled: true, authorized: true))
        precondition(!refresh.beginIfNeeded(enabled: true, authorized: true))
        refresh = MotionRefresh()
        precondition(refresh.beginIfNeeded(enabled: true, authorized: true))
        let last = RunCandidate(start: start.addingTimeInterval(390), end: window.upperBound)
        precondition(detect([change(0), change(220), stop(300), change(390), stop(3600)]) == [last, first])
        precondition(detect([]) == [])
        precondition(detect([change(0), stop(299)]) == [])
        precondition(detect([change(0), change(600)]) == [])
        precondition(detect([change(-1), stop(300), change(500), stop(3601)]) == [])
        precondition(detect([change(0), stop(300), change(100)]) == nil)
        precondition(detect([change(0), stop(300), change(300)]) == nil)
        for invalid in [change(400, confident: false), change(400, unknown: true),
                        change(400, other: [true]), change(400, running: false),
                        change(400, running: false, other: [true, true])] {
            precondition(detect([change(0), invalid, change(420), stop(430)]) == [])
        }
        print("Run duration, boundaries, ambiguity and ordering checks passed")
    }
}
