import Foundation
import HealthKit
import SQLite3

@main
struct LiveDatabaseCheck {
    @MainActor
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = LiveDatabase(folder: root)
        let recorder = LiveRecorder(database: database)
        let first = ContinuousClock.now
        let normal = HeartRate(Data([0, 70]))!
        let intervals = HeartRate(Data([22, 75, 0, 4, 127, 3]))!
        recorder.receive(normal, at: first, startsSegment: false)
        precondition(!FileManager.default.fileExists(atPath: root.path))
        recorder.start()
        recorder.receive(normal, at: first, startsSegment: false)
        recorder.receive(intervals, at: first + .seconds(7), startsSegment: true)
        await recorder.finish()?.value
        precondition(!recorder.recording && !recorder.saving && recorder.saved == 2)
        let reopened = LiveDatabase(folder: root)
        let list = try await reopened.recordings()
        precondition(list.count == 1)
        let capture = list[0]
        precondition(capture.count == 2 && capture.low == 70 && capture.high == 75)
        precondition(capture.elapsed == 7 && capture.breaks == 1 && capture.withRR == 1)
        let rr = try await reopened.intervalQuality(for: capture)
        precondition(rr.withRR == 1 && rr.missingRR == 1 && rr.intervals == 2 && rr.coveredSeconds == 0)
        let points = try await reopened.recent(in: capture.id)
        precondition(points.map(\.id) == [2, 1])
        precondition(points[0].contactConfirmed && !points[1].contactConfirmed)
        let samples = LiveDatabase(folder: root.appending(path: "coach"))
        let start = Date(timeIntervalSince1970: 1710000000)
        for id in 1...2 {
            try await samples.insert(PhoneReceipt(recording: 1, id: Int64(id), received: start.addingTimeInterval(Double(id)),
                elapsed: Double(id), bpm: id == 1 ? 70 : 75, startsSegment: id == 2, rrBytes: id == 1 ? Data() : Data([0, 4, 127, 3])))
        }
        let range = DateInterval(start: start, duration: 3)
        let evidence = try await samples.coachEvidence(in: range)
        precondition(evidence?.mean == 72.5 && evidence?.beats == 2 && evidence?.breaks == 1)
        let partial = try await samples.coachEvidence(in: DateInterval(start: start, duration: 2))
        precondition(partial?.mean == 70 && partial?.beats == 0)
        try await samples.delete(1)
        let removed = try await samples.coachEvidence(in: range)
        precondition(removed == nil)
        let batch = try await reopened.exportBatch(in: capture.id, after: 0)
        precondition(batch.map(\.contactConfirmed) == [false, true])
        precondition(points[0].rrBytes == Data([0, 4, 127, 3]) && points[1].rrBytes.isEmpty)
        precondition(points[0].intervalTicks == "1024 · 895" && points[1].intervalTicks.isEmpty)
        do {
            try await reopened.insert(points[0])
            preconditionFailure("Duplicate receipt replaced the original")
        } catch LiveDatabase.Failure.storage {}
        recorder.start()
        recorder.receive(normal, at: first, startsSegment: true)
        for _ in 0..<200 where recorder.saved == 0 && recorder.saving {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(recorder.saved == 1)
        let previousOnly = try await recorder.completed()
        precondition(previousOnly.count == 1 && previousOnly.first?.id == capture.id)
        await recorder.finish()?.value
        let again = try await database.recordings()
        precondition(again.count == 2 && again.first(where: { $0.id != capture.id })?.breaks == 0)
        try await reopened.delete(capture.id)
        let after = try await database.recordings()
        let deleted = try await database.recent(in: capture.id)
        precondition(after.count == 1 && deleted.isEmpty)
        recorder.start()
        for i in 0..<35 {
            recorder.receive(normal, at: first + .seconds(i), startsSegment: false)
        }
        await recorder.finish()?.value
        precondition(recorder.saved == 32 && recorder.failure != nil && !recorder.recording)
        let bounded = try await database.recordings()
        precondition(bounded.count == 2 && bounded.contains { $0.count == 32 })
        let full = root.appending(path: "receipts-v1.sqlite")
        let copy = root.appending(path: "copy")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: copy.appending(path: "receipts-v1.sqlite"), withDestinationURL: full)
        do {
            _ = try await LiveDatabase(folder: copy).recordings()
            preconditionFailure("unexpected symbolic link followed")
        } catch LiveDatabase.Failure.storage {}
        let blocked = root.appending(path: "blocked")
        try Data("occupied".utf8).write(to: blocked)
        let unavailable = LiveRecorder(database: LiveDatabase(folder: blocked))
        unavailable.start()
        unavailable.receive(normal, at: first, startsSegment: false)
        await unavailable.finish()?.value
        precondition(!unavailable.recording && unavailable.saved == 0 && unavailable.failure != nil)
        recorder.start()
        recorder.receive(normal, at: first, startsSegment: false)
        let draining = recorder.finish()
        recorder.start()
        await draining?.value
        precondition(recorder.recording && recorder.saved == 0)
        let stopping = recorder.finish()
        recorder.start()
        recorder.finish()
        await stopping?.value
        precondition(!recorder.recording && !recorder.saving)
        try await checkRapidRestart(in: root.appending(path: "restart"))
        try await checkSensors(in: root.appending(path: "sensors"))
        try await checkBackground(in: root.appending(path: "locked"))
        try await checkDays(in: root.appending(path: "days"))
        try await checkExport(in: root.appending(path: "export"))
        print("Live archive opt-in, ordering, raw ticks, sensor replay and recovery, deletion, failure and export paging passed")
    }

    @MainActor
    static func checkSensors(in folder: URL) async throws {
        let db = LiveDatabase(folder: folder)
        let live = LiveRecorder(database: db)
        let t = ContinuousClock.now
        let rate = HeartRate(Data([0, 70]))!
        let revision = "50.44.1.0"
        let frame = Data(repeating: 9, count: 2140)
        func packet(_ second: Int, on route: UInt8 = 3, bytes: Data) -> SensorReceipt? {
            live.receiveSensor(route: route, revision: revision, frame: bytes, at: t + .seconds(second))
        }
        live.enableBackground(true)
        live.start()
        precondition(packet(0, bytes: frame) == nil)
        live.receive(rate, at: t, startsSegment: false)
        precondition(packet(-1, bytes: frame) == nil && packet(1, on: 2, bytes: frame) == nil)
        precondition(packet(1, bytes: Data(count: 8193)) == nil)
        let first = packet(1, bytes: frame)!
        precondition(first.id == 1 && first.anchor == 1)
        for _ in 0..<200 where live.saved == 0 { try await Task.sleep(for: .milliseconds(5)) }
        precondition(live.saved == 1)
        // Staged sensor #2 references the first heart receipt in the other file.
        live.enteredBackground()
        precondition(packet(2, on: 4, bytes: Data())?.anchor == 1)
        live.receive(rate, at: t + .seconds(3), startsSegment: true)
        precondition(packet(3, on: 5, bytes: frame)?.anchor == 2)
        await live.finish()?.value
        precondition(packet(4, bytes: frame) == nil)
        precondition(live.saved == 1 && live.pending == 1 && live.failure == nil)

        let id = first.recording
        let restored = LiveDatabase(folder: folder)
        let rows = try await restored.recentSensors(in: id)
        precondition(rows.map(\.id) == [1, 2, 3] && rows.map(\.anchor) == [1, 1, 2])
        precondition(rows.map(\.frame) == [frame, Data(), frame] && rows.map(\.route) == [3, 4, 5])
        precondition(rows.map(\.elapsed) == [1, 2, 3] && rows.allSatisfy { $0.revision == revision })
        precondition(abs(rows[0].received.timeIntervalSince(first.received)) < 0.000001)
        let tail = try await restored.recentSensors(in: id, limit: 2)
        let page = try await restored.sensors(in: id, after: 1, limit: 1)
        precondition(tail == Array(rows.suffix(2)) && page == [rows[1]])
        let recordings = try await restored.recordings()
        precondition(recordings.count == 1 && recordings[0].count == 2 && recordings[0].breaks == 1)
        try await restored.prepareBackground()
        try await restored.insert(first, background: true)
        try await restored.recover()
        try await restored.delete(id)
        let removed = try await restored.recentSensors(in: id)
        precondition(removed.isEmpty)
        do {
            try await restored.insert(first)
            preconditionFailure("Accepted frame after its recording was deleted")
        } catch LiveDatabase.Failure.storage {}

        // Reopen a pre-sensor archive with unmerged heart receipts.
        let legacy = folder.appending(path: "legacy")
        let old = LiveDatabase(folder: legacy)
        let heart = PhoneReceipt(recording: id, id: 1, received: first.received, elapsed: 0,
                                 bpm: 70, startsSegment: false, rrBytes: Data())
        try await old.prepareBackground()
        try await old.insert(heart, background: true)
        await old.closeBackground()
        for name in ["receipts", "pending"] {
            var handle: OpaquePointer?
            precondition(sqlite3_open(legacy.appending(path: name + "-v1.sqlite").path, &handle) == SQLITE_OK)
            defer { sqlite3_close(handle) }
            precondition(sqlite3_exec(handle, "DROP TABLE sensors; ALTER TABLE receipts DROP COLUMN contact_confirmed", nil, nil, nil) == SQLITE_OK)
        }
        let upgraded = LiveDatabase(folder: legacy)
        let kept = try await upgraded.recent(in: id)
        precondition(kept.count == 1 && kept[0].bpm == 70 && !kept[0].contactConfirmed)
        try await upgraded.insert(first)
        try await upgraded.prepareBackground()
        let conflict = SensorReceipt(recording: id, id: 1, anchor: 1, received: first.received,
                                     elapsed: 1, route: 3, revision: revision, frame: Data())
        try await upgraded.insert(conflict, background: true)
        for _ in 0..<2 {
            do {
                try await upgraded.delete(id)
                preconditionFailure("Conflicting staged sensor silently discarded")
            } catch LiveDatabase.Failure.storage {}
        }
    }

    @MainActor
    static func checkRapidRestart(in folder: URL) async throws {
        let recorder = LiveRecorder(database: LiveDatabase(folder: folder))
        let first = ContinuousClock.now
        let sample = HeartRate(Data([0, 70]))!
        // No suspension until both sessions have ended. The first writer cannot
        // drain before the second session's initial notifications arrive.
        recorder.start()
        recorder.receive(sample, at: first, startsSegment: false)
        recorder.finish()
        recorder.start()
        recorder.receive(HeartRate(Data([0, 75]))!, at: first + .seconds(3), startsSegment: true)
        recorder.receive(sample, at: first + .seconds(4), startsSegment: false)
        let stopped = recorder.finish()
        recorder.receive(sample, at: first + .seconds(5), startsSegment: false)
        await stopped?.value
        precondition(!recorder.recording && !recorder.saving && recorder.failure == nil)
        let sessions = try await recorder.completed()
        precondition(sessions.map(\.count).sorted() == [1, 2])
        let second = sessions.first { $0.count == 2 }!
        let rows = try await recorder.database.recent(in: second.id)
        precondition(rows.map(\.id) == [2, 1] && rows.map(\.elapsed) == [1, 0])
        precondition(rows.map(\.bpm) == [70, 75] && second.breaks == 0)
    }

    @MainActor
    static func checkBackground(in folder: URL) async throws {
        let live = LiveRecorder(database: LiveDatabase(folder: folder.appending(path: "flow")))
        let t = ContinuousClock.now
        let sample = HeartRate(Data([16, 70, 0, 4]))!
        live.start()
        live.receive(sample, at: t, startsSegment: false)
        live.enableBackground(true)
        live.enteredBackground()
        live.receive(sample, at: t + .seconds(1), startsSegment: false)
        live.receive(sample, at: t + .seconds(2), startsSegment: true)
        for _ in 0..<200 where live.pending != 2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(live.prepared && live.saved == 1 && live.pending == 2)
        live.enteredForeground()
        live.receive(sample, at: t + .seconds(3), startsSegment: false)
        live.enteredBackground()
        for _ in 0..<200 where live.pending != 3 {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(live.pending == 3 && live.saved == 1 && live.prepared)
        live.enteredForeground()
        live.enableBackground(false)
        await live.finish()?.value
        precondition(live.failure == nil && live.saved == 4 && live.pending == 0 && !live.prepared)
        let records = try await live.completed()
        precondition(records.count == 1 && records[0].withRR == 4 && records[0].breaks == 1)
        live.enableBackground(true)
        live.start()
        live.enteredBackground()
        live.receive(sample, at: t + .seconds(4), startsSegment: false)
        live.finish()
        live.enableBackground(false)
        await live.enteredForeground()?.value
        precondition(live.saved == 1 && live.pending == 0 && live.failure == nil)
        let db = LiveDatabase(folder: folder)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        func item(_ id: Int64, rate: Int = 75) -> PhoneReceipt {
            PhoneReceipt(recording: 21, id: id, received: start.addingTimeInterval(Double(id - 1)),
                         elapsed: Double(id - 1), bpm: rate, startsSegment: id == 3, rrBytes: Data([0, 4]))
        }
        do {
            try await db.insert(item(1), background: true)
            preconditionFailure("Background storage without opt-in")
        } catch LiveDatabase.Failure.storage {}
        try await db.insert(item(1))
        try await db.prepareBackground()
        try await db.insert(item(1), background: true)
        var positive = item(2)
        positive.contactConfirmed = true
        try await db.insert(positive, background: true)
        try await db.insert(item(3), background: true)
        try await db.recover()
        let transfer = await db.lastTransfer
        precondition(transfer?.added == 2 && transfer?.alreadySaved == 1)
        try await db.recover()
        let repeated = await db.lastTransfer
        precondition(repeated == transfer)
        let first = try await db.recent(in: 21)
        precondition(first.map(\.id) == [3, 2, 1])
        precondition(first.map(\.contactConfirmed) == [false, true, false])
        precondition(first[0].startsSegment && first[1].rrBytes == Data([0, 4]))
        try await db.insert(item(4))
        try await db.insert(item(5), background: true)
        await db.closeBackground()
        let reopened = LiveDatabase(folder: folder)
        let groups = try await reopened.recordings()
        precondition(groups.count == 1 && groups[0].count == 5 && groups[0].breaks == 1)
        let restored = await reopened.lastTransfer
        precondition(restored?.added == 1 && restored?.alreadySaved == 0)
        try await reopened.prepareBackground()
        try await reopened.insert(item(5), background: true)
        try await reopened.recover()
        let duplicate = await reopened.lastTransfer
        precondition(duplicate?.added == 0 && duplicate?.alreadySaved == 1)
        try await reopened.delete(21)
        let removed = await reopened.lastTransfer
        precondition(removed == nil)
        let after = try await LiveDatabase(folder: folder).recordings()
        precondition(after.isEmpty)

        let incomplete = folder.appending(path: "incomplete")
        let original = LiveDatabase(folder: incomplete)
        try await original.insert(item(1))
        try Data().write(to: incomplete.appending(path: "pending-v1.sqlite"))
        let surviving = try await LiveDatabase(folder: incomplete).recordings()
        precondition(surviving.count == 1 && surviving[0].count == 1)
        try Data("not sqlite".utf8).write(to: incomplete.appending(path: "pending-v1.sqlite"))
        do {
            _ = try await LiveDatabase(folder: incomplete).recordings()
            preconditionFailure("Corrupt staging file ignored")
        } catch LiveDatabase.Failure.storage {}

        // Simulate a write which returns SQLITE_DONE without changing the intended row.
        for table in ["receipts", "pending"] {
            let root = folder.appending(path: "skip-" + table)
            let writer = LiveDatabase(folder: root)
            try await writer.insert(item(1))
            try await writer.prepareBackground()
            try await writer.insert(item(2), background: true)
            await writer.closeBackground()
            var handle: OpaquePointer?
            precondition(sqlite3_open(root.appending(path: table + "-v1.sqlite").path, &handle) == SQLITE_OK)
            defer { sqlite3_close(handle) }
            let operation = table == "receipts" ? "INSERT" : "DELETE"
            let skip = "CREATE TRIGGER skip BEFORE \(operation) ON receipts BEGIN SELECT RAISE(IGNORE); END;"
            precondition(sqlite3_exec(handle, skip, nil, nil, nil) == SQLITE_OK)
            do {
                try await writer.recover()
                preconditionFailure("Reported an incomplete transfer as saved")
            } catch LiveDatabase.Failure.storage {}
            let failed = await writer.lastTransfer
            precondition(failed == nil)
            precondition(sqlite3_exec(handle, "DROP TRIGGER skip", nil, nil, nil) == SQLITE_OK)
            let retry = LiveDatabase(folder: root)
            let preserved = try await retry.recent(in: 21)
            let retried = await retry.lastTransfer
            precondition(preserved.map(\.id) == [2, 1] && retried?.added == 1 && retried?.alreadySaved == 0)
            if table == "receipts" {
                precondition(sqlite3_exec(handle, skip, nil, nil, nil) == SQLITE_OK)
                do {
                    try await retry.insert(item(3))
                    preconditionFailure("Counted a skipped write as saved")
                } catch LiveDatabase.Failure.storage {}
            }
        }

        let invalid = LiveDatabase(folder: folder.appending(path: "conflict"))
        try await invalid.insert(item(1))
        try await invalid.prepareBackground()
        try await invalid.insert(item(1, rate: 80), background: true)
        try await invalid.insert(item(2), background: true)
        for _ in 0..<2 {
            do {
                try await invalid.delete(21)
                preconditionFailure("Conflicting pending session allowed deletion")
            } catch LiveDatabase.Failure.storage {}
        }
        let mismatch = LiveDatabase(folder: folder.appending(path: "contact-conflict"))
        try await mismatch.insert(item(1))
        try await mismatch.prepareBackground()
        var different = item(1)
        different.contactConfirmed = true
        try await mismatch.insert(different, background: true)
        for _ in 0..<2 {
            do {
                try await mismatch.recover()
                preconditionFailure("Conflicting contact flags merged")
            } catch LiveDatabase.Failure.storage {}
        }
        let gap = LiveDatabase(folder: folder.appending(path: "hole"))
        try await gap.prepareBackground()
        try await gap.insert(item(2), background: true)
        do {
            _ = try await gap.recordings()
            preconditionFailure("Missing prefix ignored during recovery")
        } catch LiveDatabase.Failure.storage {}
        func diskCount(_ name: String) -> Int64 {
            var handle, query: OpaquePointer?
            let path = folder.appending(path: "hole/\(name)-v1.sqlite").path
            precondition(sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
            defer { sqlite3_close(handle) }
            precondition(sqlite3_prepare_v2(handle, "SELECT count(*) FROM receipts", -1, &query, nil) == SQLITE_OK)
            defer { sqlite3_finalize(query) }
            precondition(sqlite3_step(query) == SQLITE_ROW)
            return sqlite3_column_int64(query, 0)
        }
        precondition(diskCount("receipts") == 0 && diskCount("pending") == 1)
        let lost = LiveDatabase(folder: folder.appending(path: "lost"))
        try await lost.prepareBackground()
        try await lost.insert(item(1), background: true)
        await lost.closeBackground()
        let pendingFile = folder.appending(path: "lost/pending-v1.sqlite")
        try FileManager.default.removeItem(at: pendingFile)
        for emptyFile in [false, true] {
            if emptyFile { try Data().write(to: pendingFile) }
            do {
                try await lost.recover()
                preconditionFailure("Missing committed staging data reported as recovered")
            } catch LiveDatabase.Failure.storage {}
        }
        let linked = folder.appending(path: "link")
        try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linked.appending(path: "pending-v1.sqlite"),
            withDestinationURL: folder.appending(path: "pending-v1.sqlite"))
        do {
            try await LiveDatabase(folder: linked).prepareBackground()
            preconditionFailure("Pending file symlink accepted")
        } catch LiveDatabase.Failure.storage {}
    }

    private typealias Span = RateTrend.Span

    static func checkSpans(in db: LiveDatabase, calendar: Calendar) async throws {
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day))!
        }
        let cutoff = date(2024, 3, 31).addingTimeInterval(3600)
        let fullYear = Span.year.interval(through: cutoff, calendar: calendar)!
        precondition(fullYear == DateInterval(start: date(2023, 4, 1), end: date(2024, 4, 1)))
        precondition(Span.quarter.interval(through: cutoff, calendar: calendar)?.start == date(2024, 1, 1))
        precondition(Span.halfYear.interval(through: cutoff, calendar: calendar)?.start == date(2023, 10, 1))
        precondition(Span.week.interval(through: cutoff, calendar: calendar)?.start == date(2024, 3, 25))
        precondition(Span.month.interval(through: cutoff, calendar: calendar)?.start == date(2024, 3, 2))
        func custom(_ first: Date, _ last: Date) -> DateInterval? {
            Span.custom.interval(through: cutoff, from: first, to: last, calendar: calendar)
        }
        precondition(custom(fullYear.start, cutoff) == fullYear)
        precondition(custom(fullYear.start - 1, cutoff) == nil)
        precondition(custom(cutoff, fullYear.start) == nil)
        precondition(custom(cutoff, fullYear.end) == nil)
        let annual = try await RateTrend.read(from: db, period: fullYear, through: cutoff, calendar: calendar)
        let bins = RateBins(windows: annual.days, period: annual.period, daily: true, through: cutoff, calendar: calendar)
        precondition(annual.dayCount == 366 && bins.bins.count == 366 && bins.bins.last?.partial == true)
        precondition(bins.index(at: date(2024, 2, 29)) != nil && bins.move(from: 365, by: 1) == nil)
        do {
            _ = try await RateTrend.read(from: db, period: DateInterval(start: date(2023, 3, 31), end: fullYear.end),
                                         through: cutoff, calendar: calendar)
            preconditionFailure("Unbounded history request accepted")
        } catch LiveDatabase.Failure.storage {}
    }

    static func checkDays(in folder: URL) async throws {
        let db = LiveDatabase(folder: folder)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        try await checkSpans(in: db, calendar: calendar)
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25)] {
            let date = calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
            let interval = calendar.dateInterval(of: .day, for: date)!
            precondition(interval.duration == Double(hours * 3600))
            let samples: [(Double, Int)] = [(-1, 60), (0, 77), (899.9, 75), (900, 80),
                                           (interval.duration - 1, 98), (interval.duration, 99)]
            for (i, pair) in samples.enumerated() {
                try await db.insert(PhoneReceipt(recording: Int64(month), id: Int64(i + 1),
                    received: date.addingTimeInterval(pair.0), elapsed: pair.0 + 1, bpm: pair.1,
                    startsSegment: false, rrBytes: Data()))
            }
            let bars = try await db.dailyRates(in: interval)
            let night = RateWindow.overnight(endingOn: date, calendar: calendar)!
            precondition(night.duration == Double(hours - 14) * 3600)
            precondition(calendar.component(.hour, from: night.start) == 22)
            precondition(calendar.component(.hour, from: night.end) == 8)
            let overnight = try await db.dailyRates(in: night)
            precondition(overnight.map(\.count) == [1, 2, 1])
            precondition(overnight.first?.low == 60 && overnight.last?.high == 80)
            precondition(bars.count == 3 && bars.map(\.count) == [2, 1, 1])
            precondition(bars[0].low == 75 && bars[0].high == 77 && bars[1].low == 80)
            precondition(bars[2].high == 98 && bars[2].start == interval.end.addingTimeInterval(-900))
            let quarter = date.addingTimeInterval(900)
            let today = Span.today.interval(through: quarter, calendar: calendar)!
            let yesterday = Span.yesterday.interval(through: interval.end, calendar: calendar)!
            precondition(today == interval && yesterday == today)
            let customDay = Span.custom.interval(through: interval.end, from: quarter, to: date, calendar: calendar)
            precondition(customDay == interval)
            let partial = try await RateTrend.read(from: db, period: today, through: quarter, calendar: calendar)
            precondition(partial.dayCount == 1 && partial.quarters.map(\.count) == [2])
            precondition(partial.days.first?.low == 75 && partial.days.first?.high == 77)
            let complete = try await RateTrend.read(from: db, period: yesterday, through: interval.end + 1, calendar: calendar)
            precondition(complete.days.map(\.count) == [4] && complete.quarters.map(\.count) == [2, 1, 1])
            let trend = try await RateTrend.read(from: db, days: 7, through: date.addingTimeInterval(901), calendar: calendar)
            precondition(trend.days.map(\.count) == [1, 3] && trend.days[1].start == date)
            precondition(trend.days[1].low == 75 && trend.days[1].high == 80)
            precondition(trend.period.duration == Double((6 * 24 + hours) * 3600))
            let nights = try await RateTrend.read(from: db, period: trend.period, through: interval.end,
                                                  overnight: true, calendar: calendar)
            precondition(nights.days.count == 1 && nights.days.first?.start == date)
            precondition(nights.days.first?.count == 4 && nights.days.first?.low == 60 && nights.days.first?.high == 80)
            let partialNight = try await RateTrend.read(from: db, period: trend.period, through: date,
                                                        overnight: true, calendar: calendar)
            precondition(partialNight.days.count == 1 && partialNight.days.first?.count == 1)
            precondition(partialNight.days.first?.start == date && partialNight.days.first?.high == 60)
            let next = try await RateTrend.read(from: db, days: 30, through: interval.end.addingTimeInterval(1), calendar: calendar)
            precondition(next.days.map(\.count) == [1, 4, 1])
            precondition(next.days[2].start == interval.end && next.days[2].low == 99)
            let midnight = try await RecordingStreak.read(from: db, through: interval.end, calendar: calendar)
            precondition(midnight.week.last?.date == date && midnight.count == 2)
            let after = try await RecordingStreak.read(from: db, through: interval.end + 0.25, calendar: calendar)
            precondition(after.count == 3 && after.week[5].date == date && after.week.last?.date == interval.end)
            let marked = try await db.recordedDays(before: interval.end, calendar: calendar)
            precondition(marked == [calendar.startOfDay(for: date - 1), date])
            let nextDay = try await db.recordedDays(before: interval.end + 1, calendar: calendar)
            precondition(nextDay == marked.union([interval.end]))
            try await db.delete(Int64(month))
            let cleared = try await db.recordedDays(before: interval.end + 1, calendar: calendar)
            precondition(cleared.isEmpty)
            let empty = try await db.dailyRates(in: interval)
            precondition(empty.isEmpty)
            let long = try await RateTrend.read(from: db, days: 180, through: interval.end, calendar: calendar)
            precondition(long.days.isEmpty)
        }

        // Each day has just one receipt, except for a gap and a receipt at today's cutoff.
        let first = calendar.date(from: DateComponents(year: 2026, month: 9, day: 25))!
        let dates = (0..<10).map { calendar.date(byAdding: .day, value: $0, to: first)! }
        func add(_ index: Int) async throws {
            try await db.insert(PhoneReceipt(recording: Int64(index + 1), id: 1,
                received: dates[index] + 3600, elapsed: 0, bpm: 80, startsSegment: false, rrBytes: Data()))
        }
        for index in dates.indices where index != 6 { try await add(index) }
        let cutoff = dates[9] + 3600
        let before = try await RecordingStreak.read(from: db, through: cutoff, calendar: calendar)
        precondition(before.count == 0 && before.week.map(\.date) == Array(dates.suffix(7)))
        precondition(before.week.map(\.recorded) == [true, true, true, false, true, true, false])
        let partial = try await RecordingStreak.read(from: db, through: cutoff + 1, calendar: calendar)
        precondition(partial.count == 3 && partial.week.last?.recorded == true)
        try await add(6)
        let filled = try await RecordingStreak.read(from: db, through: cutoff + 1, calendar: calendar)
        precondition(filled.count == 10 && filled.week.count == 7 && filled.week.allSatisfy(\.recorded))
        try await db.delete(9)
        let deleted = try await RecordingStreak.read(from: db, through: cutoff + 1, calendar: calendar)
        precondition(deleted.count == 1 && !deleted.week[5].recorded)
    }

    @MainActor
    static func checkExport(in folder: URL) async throws {
        let database = LiveDatabase(folder: folder)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func row(_ recording: Int64, _ id: Int64, elapsed: Double? = nil, date: Date? = nil) -> PhoneReceipt {
            let offset = Double(id - 1)
            return PhoneReceipt(recording: recording, id: id, received: date ?? start.addingTimeInterval(offset),
                                elapsed: elapsed ?? offset, bpm: 75 + Int(id % 10), startsSegment: false,
                                rrBytes: Data([0, 4]))
        }
        for id in (1...Int64(503)).reversed() {
            try await database.insert(row(1, id))
        }
        try await database.insert(row(2, 1))
        let first = try await database.exportBatch(in: 1, after: 0)
        let second = try await database.exportBatch(in: 1, after: first.last!.id)
        let end = try await database.exportBatch(in: 1, after: second.last!.id)
        precondition(first.count == 500 && second.count == 3 && end.isEmpty)
        for (index, sample) in (first + second).enumerated() {
            let expected = row(1, Int64(index + 1))
            precondition(sample.id == expected.id && sample.received == expected.received &&
                         sample.elapsed == expected.elapsed && sample.bpm == expected.bpm)
        }
        let session = try await database.recordings().first { $0.id == 1 }!
        let audit = try await database.intervalQuality(for: session)
        precondition(audit.intervals == 503 && audit.coveredSeconds == 502 && audit.breaks == 0)
        let now = start.addingTimeInterval(600)
        let fullCoverage = try await session.checkHeartRate(in: database, now: now)
        precondition(fullCoverage.seconds == 502 && fullCoverage.gaps == 0 && fullCoverage.recentGaps.isEmpty)
        precondition(fullCoverage.bars.allSatisfy { abs($0 - 1) < 0.000001 })
        precondition(fullCoverage.rateRanges.count == 60 && fullCoverage.rateRanges.allSatisfy { $0 != nil })
        precondition(fullCoverage.rateRanges[0] == 76...84 && fullCoverage.rateRanges[59] == 75...84)
        precondition(fullCoverage.peak?.id == 9 && fullCoverage.peak?.bpm == 84 && fullCoverage.peak?.elapsed == 8)
        precondition(fullCoverage.rateBucket(at: 31, span: 62) == 30)
        precondition(fullCoverage.rateBucket(at: 62, span: 62) == 59)
        let singleton = try await database.recordings().first { $0.id == 2 }!
        let oneReading = try await singleton.checkHeartRate(in: database, now: now)
        precondition(oneReading.rateRanges.count == 60 && oneReading.rateRanges[0] == 76...76)
        precondition(oneReading.rateRanges.dropFirst().allSatisfy { $0 == nil } && oneReading.peak?.id == 1)
        // R271. A trailing gap spans all empty bins through the chart endpoint.
        precondition(oneReading.rateSpan(at: 0) == 0..<1)
        precondition(oneReading.rateSpan(at: 1) == 1..<60 && oneReading.rateSpan(at: 59) == 1..<60)
        let offsets = [0.0, 1, 2, 7, 9]
        let pulse = [76, 80, 80, 75, 80]
        for (i, elapsed) in offsets.enumerated() {
            try await database.insert(PhoneReceipt(recording: 11, id: Int64(i + 1),
                received: start.addingTimeInterval(elapsed), elapsed: elapsed, bpm: pulse[i],
                startsSegment: i == 2, rrBytes: Data()))
        }
        let mixed = try await database.recordings().first { $0.id == 11 }!
        let coverage = try await mixed.checkHeartRate(in: database, now: now)
        precondition(coverage.gaps == 2 && coverage.longest == 5 && coverage.seconds == 3)
        precondition(coverage.recentGaps.map(\.id) == [3, 4] && coverage.recentGaps.map(\.seconds) == [1, 5])
        precondition(coverage.recentGaps.last?.before == start.addingTimeInterval(2))
        precondition(coverage.recentGaps.last?.after == start.addingTimeInterval(7))
        precondition(abs(coverage.bars.reduce(0, +) - 20) < 0.000001 && coverage.bars[20] == 0)
        // Only actual samples populate the chart, including the first sample after a gap.
        precondition(coverage.rateRanges.indices.filter { coverage.rateRanges[$0] != nil } == [0, 6, 13, 46, 59])
        precondition(coverage.rateRanges[0] == 76...76 && coverage.rateRanges[46] == 75...75 && coverage.rateRanges[59] == 80...80)
        precondition(coverage.peak?.id == 2 && coverage.peak?.received == start.addingTimeInterval(1))
        let peakBucket = coverage.rateBucket(at: coverage.peak!.elapsed, span: mixed.elapsed)
        precondition(coverage.rateSpan(at: peakBucket) == 6..<7)
        precondition(coverage.rateSpan(at: 14) == 14..<46 && coverage.rateSpan(at: 45) == 14..<46)
        precondition(coverage.rateSpan(at: 46) == 46..<47)
        precondition(coverage.rateSpan(at: coverage.rateBucket(at: mixed.elapsed, span: mixed.elapsed)) == 59..<60)
        // The wall clock can cross the two-second limit while elapsed time stays inside.
        try await database.insert(row(12, 1))
        try await database.insert(row(12, 2, elapsed: 2, date: start.addingTimeInterval(2.25)))
        let jitter = try await database.recordings().first { $0.id == 12 }!
        let unsampled = try await jitter.checkHeartRate(in: database, now: now)
        precondition(unsampled.gaps == 1 && unsampled.seconds == 0, "Counted time across a receipt gap")
        let interrupted = try await database.intervalQuality(for: jitter)
        precondition(interrupted.coveredSeconds == 0 && interrupted.segments == 2, "Intervals bridged an HR gap")
        try await database.insert(row(15, 1))
        try await database.insert(PhoneReceipt(recording: 15, id: 2, received: start.addingTimeInterval(3),
            elapsed: 3, bpm: 80, startsSegment: true, rrBytes: Data(repeating: 1, count: 514)))
        let oversized = try await database.recordings().first { $0.id == 15 }!
        let rateOnly = try await oversized.checkHeartRate(in: database, now: now)
        let invalidIntervals = try? await database.intervalQuality(for: oversized)
        precondition(rateOnly.gaps == 1 && invalidIntervals == nil)
        try await database.insert(row(13, 1))
        try await database.insert(row(13, 2, elapsed: 2, date: start.addingTimeInterval(1.25)))
        try await database.insert(row(13, 3, elapsed: 3, date: start.addingTimeInterval(3.75)))
        let shifted = try await database.recordings().first { $0.id == 13 }!
        do {
            try await shifted.checkHeartRate(in: database, now: now)
            preconditionFailure("Accepted conflicting adjacent clocks")
        } catch Recording.ExportError.inconsistent {}
        // A split at the batch boundary must survive even though the endpoints load separately.
        for id in 1...Int64(501) {
            let elapsed = Double(id - 1)
            try await database.insert(PhoneReceipt(recording: 14, id: id,
                received: start.addingTimeInterval(elapsed), elapsed: elapsed, bpm: id == 501 ? 95 : 80,
                startsSegment: id >= 496, rrBytes: Data()))
        }
        let many = try await database.recordings().first { $0.id == 14 }!
        let paged = try await many.checkHeartRate(in: database, now: now)
        precondition(paged.gaps == 6 && paged.seconds == 494 && paged.recentGaps.map(\.id) == [497, 498, 499, 500, 501])
        precondition(paged.rateRanges[59] == 80...95)
        precondition(paged.peak?.id == 501 && paged.peak?.bpm == 95 && paged.peak?.elapsed == 500)
        // The gap is on page 1 and the cluster extends into page 2.
        for id in 1...Int64(507) {
            let elapsed = id <= 498 ? Double(id - 1) : [504, 504.001, 504.002, 504.003, 505, 505.05, 510, 510.01, 510.02][Int(id - 499)]
            let wall = id == 506 ? 510.15 : id == 507 ? 510.16 : elapsed
            try await database.insert(PhoneReceipt(recording: 16, id: id, received: start.addingTimeInterval(wall),
                elapsed: elapsed, bpm: 70, startsSegment: id == 499, rrBytes: Data()))
        }
        let clustered = try await database.recordings().first { $0.id == 16 }!
        let timing = try await clustered.checkHeartRate(in: database, now: now)
        precondition(timing.gaps == 2 && timing.recentGaps.map(\.clusterCount) == [4, 0])
        precondition(abs(timing.seconds - 498.07) < 0.0001)
        var sizes = [Int]()
        try await session.checkHeartRate(in: database, now: now) { sizes.append($0.count) }
        precondition(sizes == [500, 3])
        let sample = session.heartRateSample(first[0])
        let unit = HKUnit.count().unitDivided(by: .minute())
        precondition(sample.startDate == start && sample.endDate == start)
        precondition(sample.quantity.doubleValue(for: unit) == Double(first[0].bpm))
        let key = HKMetadataKeySyncIdentifier
        let sync = sample.metadata?[key] as? String
        precondition(sync != nil && sync == session.heartRateSample(first[0]).metadata?[key] as? String)
        precondition(sync != session.heartRateSample(first[1]).metadata?[key] as? String)
        precondition((sample.metadata?[HKMetadataKeySyncVersion] as? NSNumber)?.intValue == 1)
        precondition(sample.metadata?.count == 2)
        do {
            try await session.checkHeartRate(in: database, now: start)
            preconditionFailure("Future receipt accepted")
        } catch Recording.ExportError.inconsistent {}
        for id in 1...Int64(501) {
            try await database.insert(row(9, id, date: id == 501 ? start.addingTimeInterval(499) : nil))
        }
        try await database.insert(row(10, 1))
        try await database.insert(row(10, 2, elapsed: 5))
        try await database.insert(row(1, 504))
        let summaries = try await database.recordings().filter { $0.id == 9 || $0.id == 10 }
        precondition(summaries.count == 2)
        for invalid in summaries + [session] {
            do {
                try await invalid.checkHeartRate(in: database, now: now)
                preconditionFailure("Invalid clock, boundary or stale summary accepted")
            } catch Recording.ExportError.inconsistent {}
        }
        try await database.insert(row(2, 3))
        try await database.insert(row(3, 2))
        try await database.insert(row(4, 1, elapsed: 1))
        try await database.insert(row(5, 1))
        try await database.insert(row(5, 2, date: start))
        try await database.insert(row(6, 1, date: .distantFuture))
        try await database.insert(row(7, 1))
        try await database.insert(row(7, 2, elapsed: 0))
        // Recording 8 is absent. An empty first page cannot represent a saved session.
        for recording in 2...Int64(8) {
            do {
                _ = try await database.exportBatch(in: recording, after: 0)
                preconditionFailure("Invalid recording accepted for export")
            } catch LiveDatabase.Failure.storage {}
        }
        do {
            _ = try await database.exportBatch(in: 2, after: 1)
            preconditionFailure("Missing receipt at page boundary accepted for export")
        } catch LiveDatabase.Failure.storage {}
    }
}
