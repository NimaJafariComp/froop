import Foundation

extension RunRecord {
    var hasLinkedReadings: Bool {
        storedBand != true && valid && end <= .now && seconds <= 26 * 3600 && (source == .recording || timerArchive != nil)
    }

    var canExportFIT: Bool {
        eligibleForSharing && hasLinkedReadings
    }
}

extension LiveDatabase {
    func fitWorkout(_ run: RunRecord, log: RunLog) throws -> FITWorkout {
        guard run.canExportFIT else { throw FITWorkout.Failure.unavailable }
        var points: [FITWorkout.Point] = []
        var count = 0
        try verifiedReadings(run, log: log) { date, bpm, _, _ in
            guard (1...254).contains(bpm) else { throw FITWorkout.Failure.unrepresentable }
            let second = try FITWorkout.timestamp(date)
            // FIT records have one-second precision. Keep the first real reading, never shift a later one.
            if points.last?.time != second {
                points.append(.init(time: second, bpm: UInt8(bpm)))
            }
            count += 1
        }
        return try FITWorkout(run: run, points: points, received: count)
    }

    func aerobicLoad(_ run: RunRecord, log: RunLog, maximum: Int) throws -> Double {
        try workoutLoadProfile(run, log: log, maximum: maximum).load
    }

    func workoutLoadProfile(_ run: RunRecord, log: RunLog, maximum: Int) throws -> Edwards.Profile {
        guard Edwards.maximumRange.contains(maximum), run.seconds >= 60, let effort = run.effort,
              effort.tracked >= 0.95 * run.seconds, let high = effort.high, high <= maximum else {
            throw FITWorkout.Failure.unavailable
        }
        var profile = Edwards.Profile(width: run.seconds > 7200 ? 300 : 60)
        var priorWeight = 0
        try verifiedReadings(run, log: log) { _, bpm, covered, elapsed in
            guard let weight = Edwards.weight(bpm: bpm, maximum: maximum) else {
                throw FITWorkout.Failure.unavailable
            }
            profile.add(weight: priorWeight, seconds: covered, through: elapsed)
            priorWeight = weight
        }
        return profile
    }

    // The interval ending at each callback uses the previous rate. Only publish after verification.
    // Elapsed time starts at the review window for recorded runs or the first linked
    // monotonic sample for timers, where the first callback offset isn't stored.
    private func verifiedReadings(_ run: RunRecord, log: RunLog,
                                  consume: @escaping (Date, Int, TimeInterval, TimeInterval) throws -> Void) throws {
        guard run.hasLinkedReadings, let effort = run.effort, try log.read().contains(run) else {
            throw FITWorkout.Failure.unavailable
        }
        if let source = run.timerArchive {
            var count = 0
            // On a stale pause the last included callback defines the end. Its receipt can
            // be a fraction later, so select by exact ordinals instead of a half-open date range.
            var cursor = source.firstOrdinal - 1
            var first: HeartReceipt?
            var last: HeartReceipt?
            var replay = RunEffort(zones: effort.zones)
            while count < effort.count {
                try Task.checkCancellation()
                let batch = try exportBatch(in: source.recording, after: cursor)
                guard !batch.isEmpty else { throw FITWorkout.Failure.unavailable }
                for row in batch.prefix(effort.count - count) {
                    let anchor = first ?? row
                    first = anchor
                    let elapsed = row.elapsed - anchor.elapsed
                    guard row.received >= run.start, row.received <= .now,
                          row.received <= run.end || count == effort.count - 1,
                          abs(row.received.timeIntervalSince(anchor.received) - elapsed) <= 1 else {
                        throw FITWorkout.Failure.unavailable
                    }
                    if let last {
                        let wall = row.received.timeIntervalSince(last.received)
                        let delta = row.elapsed - last.elapsed
                        guard wall > 0, delta > 0, abs(wall - delta) <= 1 else { throw FITWorkout.Failure.unavailable }
                    }
                    let prior = replay.tracked
                    replay.receive(bpm: row.bpm, elapsed: elapsed, startsSegment: row.startsSegment)
                    try consume(row.received, row.bpm, replay.tracked - prior, elapsed)
                    count += 1
                    last = row
                    cursor = row.id
                }
            }
            guard replay.count == effort.count, replay.low == effort.low, replay.high == effort.high,
                  let mean = replay.average, let saved = effort.average,
                  abs(mean - saved) < 0.0001, abs(replay.tracked - effort.tracked) < 0.001 else {
                throw FITWorkout.Failure.unavailable
            }
        } else {
            // Use the same ordered query and clock checks as the saved workout editor.
            let current = try recordedRun(start: run.start, end: run.end, zones: effort.zones) { date, bpm, covered in
                try consume(date, bpm, covered, date.timeIntervalSince1970 - run.start.timeIntervalSince1970)
            }
            guard current?.snapshot == run.snapshot else { throw FITWorkout.Failure.unavailable }
        }
    }
}

/// FIT Activity profile 21.223. Only the selected sport, timing and observed pulse leave Pulse.
struct FITWorkout: Sendable {
    enum Failure: Error { case unavailable, unrepresentable }
    struct Point: Sendable {
        let time: UInt32
        let bpm: UInt8
    }

    let points: [Point]
    let received: Int
    private let start, end, durationMS: UInt32
    private let sport: (UInt8, UInt8)

    fileprivate static func timestamp(_ date: Date) throws -> UInt32 {
        let seconds = floor(date.timeIntervalSince1970) - 631_065_600
        guard seconds >= 0x10000000, seconds < Double(UInt32.max) else { throw Failure.unrepresentable }
        return UInt32(seconds)
    }

    fileprivate init(run: RunRecord, points: [Point], received: Int) throws {
        start = try Self.timestamp(run.start)
        end = try Self.timestamp(run.end)
        guard points.count >= 2, let first = points.first, let last = points.last,
              first.time >= start, last.time <= end,
              let ms = UInt32(exactly: (run.seconds * 1000).rounded()) else { throw Failure.unrepresentable }
        durationMS = ms
        self.points = points
        self.received = received
        sport = switch run.sport {
        case .run: (1, 0)
        case .walk: (11, 0)
        case .hike: (17, 0)
        case .cycling: (2, 0)
        case .strength: (10, 20)
        case .rowing: (15, 0)
        case .swim: (5, 0)
        case .yoga: (10, 43)
        }
    }

    var encoded: Data {
        var data = Data()
        // Local message number followed by (field number, byte count, FIT base type) triples.
        func define(_ local: UInt8, _ global: UInt16, _ fields: [UInt8]) {
            data.append(contentsOf: [0x40 | local, 0, 0])
            data.little(global)
            data.append(UInt8(fields.count / 3))
            data.append(contentsOf: fields)
        }
        let enumeration: UInt8 = 0, u8: UInt8 = 2, u16: UInt8 = 0x84, u32: UInt8 = 0x86
        let timestamp: [UInt8] = [253, 4, u32]
        define(0, 0, [0, 1, enumeration, 1, 2, u16, 2, 2, u16, 4, 4, u32])
        data.append(contentsOf: [0, 4]) // File ID, activity
        data.little(UInt16(255)) // Development manufacturer
        data.little(UInt16(1))
        data.little(start)

        define(1, 21, timestamp + [0, 1, enumeration, 1, 1, enumeration])
        data.append(1)
        data.little(start)
        data.append(contentsOf: [0, 0]) // Timer started
        define(2, 20, timestamp + [3, 1, u8])
        for point in points {
            data.append(2)
            data.little(point.time)
            data.append(point.bpm)
        }
        data.append(1)
        data.little(end)
        data.append(contentsOf: [0, 4]) // Timer stopped

        let summary = timestamp + [254, 2, u16, 2, 4, u32, 7, 4, u32, 8, 4, u32]
        func totals(_ local: UInt8) {
            data.append(local)
            data.little(end)
            data.little(UInt16(0))
            data.little(start)
            data.little(durationMS)
            data.little(durationMS)
        }
        define(3, 19, summary) // Lap
        totals(3)
        define(4, 18, summary + [5, 1, enumeration, 6, 1, enumeration, 25, 2, u16, 26, 2, u16])
        totals(4) // Session
        data.append(contentsOf: [sport.0, sport.1])
        data.little(UInt16(0))
        data.little(UInt16(1))
        define(5, 34, timestamp + [0, 4, u32, 1, 2, u16])
        data.append(5) // Activity
        data.little(end)
        data.little(durationMS)
        data.little(UInt16(1))

        var file = Data([14, 0x20])
        file.little(UInt16(21_223))
        file.little(UInt32(data.count))
        file.append(contentsOf: ".FIT".utf8)
        file.little(file.fitCRC)
        file.append(data)
        file.little(file.fitCRC)
        return file
    }
}

private extension Data {
    mutating func little<T: FixedWidthInteger>(_ number: T) {
        Swift.withUnsafeBytes(of: number.littleEndian) { append(contentsOf: $0) }
    }

    var fitCRC: UInt16 {
        var crc: UInt16 = 0
        for byte in self {
            crc ^= UInt16(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0xa001) }
        }
        return crc
    }
}
