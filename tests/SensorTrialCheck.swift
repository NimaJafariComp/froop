import Foundation

@main @MainActor
struct SensorTrialCheck {
    private static let origin = ContinuousClock.now
    private static let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private static var writes = [Data]()

    private static func make(_ kind: StreamKind?) -> SensorTrial {
        writes = []
        let trial = SensorTrial(folder: folder)
        trial.send = { writes.append($0) }
        trial.begin(kind, at: origin)
        return trial
    }

    private static func quiet(_ trial: SensorTrial, from start: ContinuousClock.Instant,
                              clear: Bool = true, omit: ClosedRange<Int> = 0...0) {
        for second in 1...17 where !omit.contains(second) {
            trial.heart(at: start + .seconds(second))
        }
        trial.tick(at: start + .milliseconds(17300), clear: clear)
    }

    // Post-StreamFrames fixture. Transport and device responses can arrive in either order.
    private static func response(_ kind: StreamKind, _ sequence: UInt8, result: UInt8 = 1) -> ArraySlice<UInt8> {
        var bytes = [UInt8](repeating: 0, count: 20)
        bytes[8] = 36
        bytes[10] = kind.rawValue
        bytes[11] = sequence
        bytes[12] = result
        return bytes[...]
    }

    private static func pending() throws -> StreamKind? { try SensorTrial.pending(in: folder) }

    private static func expect(_ kind: StreamKind?) throws {
        let saved = try pending()
        precondition(saved == kind)
    }

    private static func recovery(_ kind: StreamKind) throws -> SensorTrial {
        let trial = make(nil)
        precondition(writes == [kind.request(on: false, sequence: 2)])
        trial.wrote(success: true, at: origin)
        trial.frame(response(kind, 2), route: 3, at: origin)
        quiet(trial, from: origin + .milliseconds(1700))
        precondition(trial.canRelease && !trial.isFinished)
        try expect(kind)
        return trial
    }

    static func main() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        precondition(make(nil).isFinished && writes.isEmpty)
        let partial = make(.motion)
        quiet(partial, from: origin, clear: false)
        precondition(partial.isFinished && writes.isEmpty)
        let gap = make(.steps)
        quiet(gap, from: origin, omit: 6...7)
        precondition(gap.isFinished && writes.isEmpty)
        var unsolicited = [UInt8](repeating: 0, count: 36)
        unsolicited[8] = 41
        let busy = make(.optical)
        busy.frame(unsolicited[...], route: 4, at: origin)
        precondition(busy.isFinished && writes.isEmpty)
        try expect(nil)

        let start = origin + .milliseconds(17300)
        for kind in StreamKind.allCases {
            let test = make(kind)
            quiet(test, from: origin)
            try expect(kind)
            precondition(writes == [kind.request(on: true, sequence: 1)])
            test.frame(response(kind, 1, result: 2), route: 3, at: start)
            test.frame(response(kind, 1), route: 3, at: start)
            test.wrote(success: true, at: start)
            let end = start + .seconds(62)
            test.tick(at: end)
            precondition(writes.count == 2 && writes.last == kind.request(on: false, sequence: 2))
            test.wrote(success: true, at: end)
            test.frame(response(kind, 2), route: 3, at: end)
            test.released(at: end)
            try expect(kind)
            quiet(test, from: end + .milliseconds(1700))
            precondition(test.canRelease)
            try expect(kind)
            test.released(at: end + .seconds(20))
            precondition(test.isFinished && !test.canRelease)
            try expect(nil)
        }

        let cancelled = make(.steps)
        quiet(cancelled, from: origin)
        cancelled.stop(at: start)
        cancelled.wrote(success: true, at: start)
        cancelled.frame(response(.steps, 1), route: 3, at: start)
        precondition(writes.count == 1)
        cancelled.tick(at: start + .milliseconds(3500))
        precondition(writes.last == StreamKind.steps.request(on: false, sequence: 2))
        cancelled.disconnect()
        precondition(make(.pulse).isFinished && writes.isEmpty)
        let late = try recovery(.steps)
        late.frame(unsolicited[...], route: 4, at: origin + .seconds(20))
        late.released()
        precondition(late.isFinished && !late.canRelease)
        let timeout = try recovery(.steps)
        timeout.tick(at: origin + .seconds(24))
        timeout.released()
        precondition(timeout.isFinished && !timeout.canRelease)
        let broken = make(nil)
        broken.frame(response(.steps, 2), route: 4, at: origin)
        precondition(broken.isFinished)
        try recovery(.steps).released(at: origin + .seconds(24))
        try expect(.steps)
        try recovery(.steps).released(at: origin + .seconds(20))
        try expect(nil)

        let ambiguous = make(.motion)
        quiet(ambiguous, from: origin)
        let deadline = start + .seconds(5)
        ambiguous.tick(at: deadline)
        precondition(writes.count == 2 && writes.last == StreamKind.motion.request(on: false, sequence: 2))
        ambiguous.wrote(success: true, at: deadline)
        ambiguous.frame(response(.motion, 2), route: 3, at: deadline)
        precondition(ambiguous.isFinished)
        try expect(.motion)
        try recovery(.motion).released(at: origin + .seconds(20))

        try Data([44, 0xff]).write(to: folder.appending(path: "stop-v1"))
        precondition(make(.steps).isFinished && writes.isEmpty)
        precondition(make(nil).isFinished && writes.isEmpty)
        print("Sensor trial checks passed (synthetic, no radio).")
    }
}
