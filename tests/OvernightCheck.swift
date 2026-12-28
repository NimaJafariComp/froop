import Foundation

/// Accelerated persistence fixture. No radio, device lock, sleep inference or Health store.
@main
struct OvernightCheck {
    private static let midnight = Date(timeIntervalSinceReferenceDate: 86_400)
    private static let start = midnight.addingTimeInterval(-2 * 3600)
    private static let duration = 8 * 3600
    private static let restart = 4 * 3600
    private static let missing = (7200 - 60)..<(7200 + 60)
    private enum Failure: Error { case recovery, counts, daily, intervals, coverage }

    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let began = ContinuousClock.now
        try await stage(0..<restart, in: folder)
        try await stage(restart..<duration, in: folder)
        try await verify(in: folder)
        try await verify(in: folder)
        print("Synthetic 8-hour persistence passed for \(duration) receipts with two final reopens in \(ContinuousClock.now - began)")
    }

    private static func stage(_ seconds: Range<Int>, in folder: URL) async throws {
        let db = LiveDatabase(folder: folder)
        if seconds.lowerBound == restart {
            try await db.recover()
            let partial = try await db.recordings()
            guard partial.count == 1, partial[0].count == restart,
                  partial[0].withRR == restart - missing.count else { throw Failure.recovery }
        }
        for second in seconds {
            let row = PhoneReceipt(recording: 1, id: Int64(second + 1),
                                   received: start.addingTimeInterval(Double(second)),
                                   elapsed: Double(second), bpm: 72, startsSegment: second == restart,
                                   rrBytes: missing.contains(second) ? Data() : Data([0, 4]))
            if second == 1 || second == restart { try await db.prepareBackground() }
            try await db.insert(row, background: second > 0)
        }
        // Leave committed staging rows for a fresh database actor to recover.
        await db.closeBackground()
    }

    private static func verify(in folder: URL) async throws {
        let db = LiveDatabase(folder: folder)
        let sessions = try await db.recordings()
        guard sessions.count == 1, let session = sessions.first, session.start == start,
              session.count == duration, session.elapsed == Double(duration - 1),
              session.breaks == 1, session.withRR == duration - missing.count else { throw Failure.counts }
        let evening = try await db.dailyRates(in: DateInterval(start: midnight.addingTimeInterval(-86_400), end: midnight))
        let morning = try await db.dailyRates(in: DateInterval(start: midnight, duration: 86_400))
        guard evening.count == 8, morning.count == 24, morning.first?.start == midnight else { throw Failure.daily }
        for (index, slot) in (evening + morning).enumerated() {
            guard slot.count == 900, slot.start == start.addingTimeInterval(Double(index * 900)) else {
                throw Failure.daily
            }
        }
        let quality = try await db.intervalQuality(for: session)
        // At 1 Hz the three RR runs each need a first receipt before time can accrue.
        guard quality.missingRR == missing.count, quality.withRR == session.withRR,
              quality.intervals == session.withRR, quality.segments == 3,
              quality.coveredSeconds == Double(session.withRR - 3) else { throw Failure.intervals }
        let coverage = try await session.checkHeartRate(in: db, now: start.addingTimeInterval(Double(duration)))
        guard coverage.gaps == 1, coverage.longest == 1,
              coverage.seconds == Double(duration - 2) else { throw Failure.coverage }
        let night = try await db.windowCoverage(in: DateInterval(start: start, duration: Double(duration)))
        guard let night, night.seconds == Double(duration - 2), night.missing == 2,
              night.longestStretch == DateInterval(start: start, duration: Double(restart - 1)),
              night.longestGap == DateInterval(start: start.addingTimeInterval(Double(restart - 1)), duration: 1),
              night.gapCount == 1,
              night.intervalSeconds == quality.coveredSeconds, night.average == 72,
              night.quarters.count == 32,
              night.quarters.values.reduce(0, { $0 + $1.heart }) == night.seconds,
              night.quarters.values.reduce(0, { $0 + $1.intervals }) == night.intervalSeconds,
              night.quarters[midnight]?.intervals == 840, quality.longestStretch == 14_399
        else { throw Failure.coverage }
        let selection = try await db.recordedRun(start: start, end: start.addingTimeInterval(Double(duration)), zones: nil)
        guard selection?.effort?.tracked == night.seconds, selection?.effort?.count == duration,
              selection?.effort?.average == 72 else { throw Failure.coverage }
    }
}
