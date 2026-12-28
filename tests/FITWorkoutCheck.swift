import Foundation

@main struct FITWorkoutCheck {
    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = LiveDatabase(folder: folder)
        let log = RunLog(folder: folder)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        func time(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }
        func insert(_ id: Int64, _ ordinal: Int64, _ seconds: Double, _ elapsed: Double, _ bpm: Int,
                    split: Bool = false) async throws {
            try await db.insert(.init(recording: id, id: ordinal, received: time(seconds), elapsed: elapsed,
                                      bpm: bpm, startsSegment: split, rrBytes: Data([0x85, 0x03])))
        }
        func reject(_ run: RunRecord) async throws {
            do {
                _ = try await db.fitWorkout(run, log: log)
                preconditionFailure("Exported an unverified workout")
            } catch FITWorkout.Failure.unavailable {} catch FITWorkout.Failure.unrepresentable {}
        }
        // Both edges are excluded. The first reading per second wins, empty seconds stay empty.
        try await insert(80, 1, 0, 0, 19)
        try await insert(80, 2, 0.5, 0.5, 100)
        try await insert(80, 3, 1.1, 1.1, 105)
        try await insert(80, 4, 1.9, 1.9, 111)
        try await insert(90, 1, 5.3, 0, 120)
        try await insert(90, 2, 6.4, 1.1, 125)
        try await insert(90, 3, 8.5, 3.2, 88)
        let sample = try await db.recordedRun(start: time(0.5), end: time(8.5), zones: nil)!
        var bandSummary = sample
        bandSummary.storedBand = true
        precondition(bandSummary.valid && !bandSummary.canEditTimes && !bandSummary.hasLinkedReadings)
        precondition(!bandSummary.canExportFIT && !bandSummary.canExportToHealth && !bandSummary.eligibleForSharing)
        let decodedBand = try JSONDecoder().decode(RunRecord.self, from: JSONEncoder().encode(bandSummary))
        precondition(decodedBand == bandSummary && decodedBand.snapshot == nil)
        let separate = RunLog(folder: folder.appending(path: "band"))
        bandSummary.movementPerMinute = 120
        let confirmed = try separate.save(bandSummary.labeled(.hike))[0]
        let readBack = try separate.read()
        precondition(readBack == [confirmed] && confirmed.storedBand == true)
        try await reject(confirmed)
        var second = RunRecord(start: time(10), end: time(18), seconds: 8, source: .recording,
                               effort: confirmed.effort, recordingIDs: [81], storedBand: true, movementPerMinute: 118)
        second = second.labeled(.hike)
        let matched = try separate.save(second)
        func guess(_ rate: Double, _ items: [RunRecord], before: Date = .now) -> WorkoutSport? {
            WorkoutSport.suggestion(movementPerMinute: rate, bpm: confirmed.effort!.average!, before: before, history: items)
        }
        precondition(guess(120, matched) == .hike && guess(120, matched, before: time(9)) == .walk)
        precondition(guess(120, [confirmed, second.labeled(.walk)]) == nil)
        precondition(guess(160, []) == .run && guess(137, []) == nil)
        try await reject(sample)
        var run = try log.save(sample)[0]
        var firstData: Data?
        for sport in WorkoutSport.allCases {
            if sport != run.sport {
                let prior = run
                run = try log.changeSport(prior, to: sport)[0]
                try await reject(prior)
            }
            let file = try await db.fitWorkout(run, log: log)
            precondition(file.points.map(\.bpm) == [100, 105, 120, 125] && file.received == 5)
            precondition(file.points.map(\.time) == [1_068_934_400, 1_068_934_401, 1_068_934_405, 1_068_934_406])
            let bytes = file.encoded
            precondition(bytes.prefix(4) == Data([14, 32, 231, 82]) && bytes[8..<12] == Data(".FIT".utf8))
            precondition(crc(bytes.prefix(14)) == 0 && crc(bytes) == 0)
            precondition(crc(Data("123456789".utf8)) == 0xbb3d)
            let size = bytes[4..<8].reversed().reduce(0) { $0 * 256 + Int($1) }
            precondition(size == bytes.count - 16 && bytes.count < 512)
            if let firstData { precondition(firstData != bytes) } else { firstData = bytes }
            if CommandLine.arguments.count == 2 {
                let destination = URL(filePath: CommandLine.arguments[1]).appending(path: sport.rawValue + ".fit")
                try bytes.write(to: destination)
            }
        }
        let edited = try await db.correctedRun(run, start: time(1), end: time(6))!
        let saved = try log.save(edited, replacing: run)[0]
        try await reject(run)
        let changed = try await db.fitWorkout(saved, log: log)
        precondition(changed.points.map(\.bpm) == [105, 120])
        try await db.delete(90)
        try await reject(saved)
        try await insert(91, 1, 5.3, 0, 120)
        try await reject(saved)

        // The reserved invalid value must reject a file even when it would be skipped in a collision.
        try await insert(92, 1, 10, 0, 80)
        try await insert(92, 2, 10.1, 0.1, 255)
        try await insert(92, 3, 11, 1, 85)
        let invalid = try await db.recordedRun(start: time(10), end: time(12), zones: nil)!
        try await reject(log.save(invalid)[0])
        let tooShort = try await db.recordedRun(start: time(0.5), end: time(1.5), zones: nil)!
        let other = RunLog(folder: folder.appending(path: "short"))
        let atBoundary = try await db.fitWorkout(other.save(tooShort)[0], log: other)
        precondition(atBoundary.points.count == 2)
        // A pause on a stale signal ends at the final accepted callback. A later row in
        // the same wall-clock second belongs to the archive, outside this workout.
        let clock = ContinuousClock.now
        var timer = RunTimer(date: time(20), at: clock)
        try await insert(94, 1, 19, 0, 58)
        for n in 1...3 {
            let bpm = 90 + n
            let source = RunRecord.TimerArchive(recording: 94, firstOrdinal: Int64(n + 1))
            timer.receive(bpm: bpm, at: clock + .seconds(n), startsSegment: false, archive: source)
            try await insert(94, Int64(n + 1), 20.001 + Double(n), 1 + Double(n), bpm)
        }
        timer.pause(at: clock + .seconds(9), freshSignal: false)
        let linked = try log.save(timer.summary!)[0]
        try await insert(94, 5, 23.2, 4.2, 240)
        let timed = try await db.fitWorkout(linked, log: log)
        precondition(timed.points.map(\.bpm) == [91, 92, 93])
        _ = try log.remove(linked)
        var withRoute = linked
        var route = WorkoutRoute()
        route.add(elapsed: 0, latitude: 0, longitude: 0, horizontalAccuracy: 2, receivedElapsed: 0)
        route.add(elapsed: 2, latitude: 0, longitude: 0.0001, horizontalAccuracy: 2, receivedElapsed: 2)
        withRoute.route = route
        let local = try await db.fitWorkout(log.save(withRoute)[0], log: log)
        precondition(local.encoded == timed.encoded)
        _ = try log.remove(withRoute)
        var wrong = linked
        wrong.timerArchive = .init(recording: 94, firstOrdinal: 3)
        try await reject(log.save(wrong)[0])
        _ = try log.remove(wrong)
        wrong.timerArchive = nil
        try await reject(log.save(wrong)[0])
        // Resume from the exact ordinal after a page boundary. Outside rows must stay local.
        var long = RunTimer(date: time(100), at: clock, sport: .cycling)
        for i in 0...503 {
            let bpm = i == 0 || i == 503 ? 211 : i == 500 ? 180 : i == 502 ? 120 : 80 + (i % 10)
            let offset = Double(i) + 0.4
            try await insert(95, Int64(i + 1), 99.8 + offset, Double(i), bpm)
            if (1...502).contains(i) {
                long.receive(bpm: bpm, at: clock + .seconds(offset), startsSegment: false,
                             archive: .init(recording: 95, firstOrdinal: Int64(i + 1)))
            }
        }
        long.pause(at: clock + .seconds(503))
        let full = try log.save(long.summary!)[0]
        let many = try await db.fitWorkout(full, log: log)
        let acrossPages = try await db.aerobicLoad(full, log: log, maximum: 200)
        let profile = try await db.workoutLoadProfile(full, log: log, maximum: 200)
        precondition(profile.lastReceipt == 501 && profile.slots.count == 9 && profile.slots[8]?.seconds == 21)
        precondition(profile.slots[8]?.weightedSeconds == 5 && profile.slots[0]?.weightedSeconds == 0)
        precondition(profile.secondsByWeight == [500, 0, 0, 0, 0, 1] && profile.load == acrossPages)
        precondition(abs(acrossPages - 5.0 / 60) < 0.000001)
        precondition(many.received == 502 && many.points.count == 502 && many.points.last?.bpm == 120)
        precondition(!many.points.contains { $0.bpm == 211 })
        try await db.delete(95)
        try await reject(full)
        let missing = try? await db.aerobicLoad(full, log: log, maximum: 200)
        precondition(missing == nil)
        // Two source readings in a single second cannot produce two FIT records.
        try await insert(96, 1, 610.1, 0, 77)
        try await insert(96, 2, 610.8, 0.7, 78)
        let collision = try await db.recordedRun(start: time(610), end: time(611), zones: nil)!
        try await reject(log.save(collision)[0])
        for n in 0...60 {
            let t = min(Double(n), 59.5)
            let rate = n >= 59 ? 200 : [99, 100, 120, 140, 160, 180][n / 10]
            try await insert(97, Int64(n+1), 750+t, t, rate, split: n == 20)
        }
        let rated = try await db.recordedRun(start: time(750), end: time(810), zones: nil)!
        let stored = try log.save(rated)[0]
        let points = try await db.aerobicLoad(stored, log: log, maximum: 200)
        let recorded = try await db.workoutLoadProfile(stored, log: log, maximum: 200)
        precondition(recorded.secondsByWeight == [10, 9, 10, 10, 10, 9.5])
        precondition(recorded.slots.count == 1 && recorded.slots[0]?.seconds == 58.5)
        // First ten seconds below half. One second lost in the first weighted band.
        precondition(abs(points - (9 + 20 + 30 + 40 + 47.5) / 60) < 0.000001)
        for maximum in [0, 199, 241, Int.max] {
            let result = try? await db.aerobicLoad(stored, log: log, maximum: maximum)
            precondition(result == nil)
        }
        // One second before the first receipt shifts the slot boundary without lowering coverage below 95%.
        let padded = try await db.correctedRun(stored, start: time(749), end: time(810))!
        let shifted = try log.save(padded, replacing: stored)[0]
        let offsetProfile = try await db.workoutLoadProfile(shifted, log: log, maximum: 200)
        precondition(offsetProfile.slots[0]?.seconds == 58 && offsetProfile.slots[1]?.seconds == 0.5)
        precondition(offsetProfile.load == points)
        let longer = try await db.correctedRun(shifted, start: time(750), end: time(815))!
        let sparse = try log.save(longer, replacing: shifted)[0]
        for record in [stored, sparse] {
            let result = try? await db.aerobicLoad(record, log: log, maximum: 200)
            precondition(result == nil)
        }
        print("FIT and aerobic load checks passed for eight FIT sports, timer pages, thresholds, edits, missing sources and invalid readings")
    }

    // Independent remainder check over the entire message, including the transmitted CRC.
    private static func crc(_ data: Data) -> UInt16 {
        var value: UInt16 = 0
        for byte in data {
            for bit in 0..<8 {
                let odd = (value & 1) != UInt16((byte >> bit) & 1)
                value >>= 1
                if odd { value ^= 0xa001 }
            }
        }
        return value
    }
}
