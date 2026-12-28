import Foundation

@main
struct RecordedRunCheck {
    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = LiveDatabase(folder: folder)
        let log = RunLog(folder: folder)
        let base = Date(timeIntervalSince1970: 1_700_006_398)
        func time(_ t: Double) -> Date { base.addingTimeInterval(t) }
        func insert(_ recording: Int64, _ ordinal: Int64, _ stamp: Double, _ elapsed: Double,
                    _ bpm: Int = 80, split: Bool = false) async throws {
            try await db.insert(PhoneReceipt(recording: recording, id: ordinal, received: time(stamp),
                                             elapsed: elapsed, bpm: bpm, startsSegment: split, rrBytes: Data()))
        }
        func run(_ start: Double, _ end: Double, _ zones: HeartZones? = nil) async throws -> RunRecord? {
            try await db.recordedRun(start: time(start), end: time(end), zones: zones)
        }
        func rejected(_ start: Double, _ end: Double) async throws {
            do {
                _ = try await run(start, end)
                preconditionFailure("Accepted invalid times or ambiguous recording")
            } catch LiveDatabase.RunError.bounds {} catch LiveDatabase.RunError.inconsistent {}
        }
        try await rejected(5, 4)
        try await rejected(5, 5)
        try await rejected(0, 26 * 3600 + 1)
        let future = Date.now.timeIntervalSince(base) + 60
        try await rejected(future - 120, future)
        let empty = try await run(0, 60)
        precondition(empty == nil)
        try await insert(1, 1, 0, 0, 140)
        try await insert(1, 2, 1, 1, 70)
        try await insert(1, 3, 2, 2, 120)
        try await insert(1, 4, 4, 4, 99)
        try await insert(1, 5, 5, 5, 110, split: true)
        try await insert(1, 6, 8, 8, 100)
        try await insert(2, 1, 9, 0, 80)
        try await insert(2, 2, 10, 1, 90)
        try await insert(2, 3, 11, 2, 180)
        let isolated = try await run(4, 10)
        precondition(isolated == nil)
        let zones = HeartZones(cutoffs: [80, 100, 120, 140], effective: time(1))
        var item = try await run(1, 11, zones)!
        let effort = item.effort!
        precondition(item.valid && item.source == .recording && item.recordingIDs == [1, 2])
        precondition(item.seconds == 10 && effort.tracked == 4 && effort.count == 7)
        precondition(effort.low == 70 && effort.high == 120 && effort.average == 97.5)
        precondition(effort.times == [1, 1, 0, 2, 0])
        let beforeZones = try await run(0, 11, zones)
        precondition(beforeZones?.effort?.zones == nil)
        let first = try log.save(item)
        item.syncKey = first.first?.syncKey
        precondition(item.syncKey != nil && item.healthSyncVersion == 1)
        precondition(!FileManager.default.fileExists(atPath: log.file.path))
        let restored = try RunLog(folder: folder).read()
        precondition(first == [item] && restored == first && item.canExportToHealth)
        do {
            _ = try log.save(beforeZones!)
            preconditionFailure("Overlapping run accepted")
        } catch RunLog.Failure.overlap {}
        let edits = RunLog(folder: folder.appending(path: "edits"))
        let draft = try await run(1, 11, zones)!
        let initial = try edits.save(draft)[0]
        precondition(initial.healthSyncID != item.healthSyncID)
        let trimmed = try await db.correctedRun(initial, start: time(2), end: time(9))!
        precondition(trimmed.recordingIDs == [1] && trimmed.effort?.tracked == 2 && trimmed.effort?.average == 120)
        let revised = try edits.save(trimmed, replacing: initial)[0]
        precondition(revised.revisions == [initial.snapshot!] && revised.healthSyncVersion == 2)
        precondition(revised.healthSyncID == initial.healthSyncID && revised.canExportToHealth)
        let editedDay = ActivityDay(date: time(2), records: try edits.read())
        precondition(editedDay.runs.count == 1 && editedDay.seconds == 2)
        let drift = RunLog(folder: folder.appending(path: "drift"))
        let short = try drift.save(trimmed)[0]
        let extended = try await db.correctedRun(short, start: time(2), end: time(11))!
        let longer = try drift.save(extended, replacing: short)[0]
        do {
            _ = try await db.correctedRun(longer, start: time(9), end: time(11))
            preconditionFailure("Repeated edits moved beyond the original run")
        } catch LiveDatabase.RunError.separate {}
        do {
            _ = try edits.save(trimmed, replacing: initial)
            preconditionFailure("Stale original accepted")
        } catch RunLog.Failure.stale {}
        do {
            _ = try await db.correctedRun(revised, start: time(4), end: time(11))
            preconditionFailure("Shared time with no measured pairs accepted")
        } catch LiveDatabase.RunError.separate {}
        let expanded = try await db.correctedRun(revised, start: time(0), end: time(11))!
        precondition(expanded.effort?.zones == nil)
        let earlier = try edits.save(expanded, replacing: revised)[0]
        let reset = try await db.correctedRun(earlier, start: initial.start, end: initial.end)!
        precondition(reset.snapshot == initial.snapshot && reset.effort?.zones == zones)
        let restoredTimes = try edits.save(reset, replacing: earlier)[0]
        precondition(restoredTimes.healthSyncVersion == 4 && restoredTimes.healthSyncID == initial.healthSyncID)
        do {
            try edits.mark(initial, as: .pending)
            preconditionFailure("Older revision shared after restoring its times")
        } catch RunLog.Failure.invalid {}
        _ = try edits.remove(restoredTimes)
        let recreated = try edits.save(draft)[0]
        precondition(recreated.healthSyncVersion == 1 && recreated.healthSyncID != initial.healthSyncID)
        let withoutFirst = try await db.correctedRun(recreated, start: time(9), end: time(11))!
        let lastPart = try edits.save(withoutFirst, replacing: recreated)[0]
        let legacy = RunLog(folder: folder.appending(path: "legacy"))
        try FileManager.default.createDirectory(at: legacy.folder, withIntermediateDirectories: true)
        try JSONEncoder().encode([draft]).write(to: legacy.folder.appending(path: "mg-recorded-runs-v1.json"))
        let legacyEdit = try legacy.save(trimmed, replacing: draft)[0]
        precondition(legacyEdit.healthSyncID == draft.healthSyncID && legacyEdit.healthSyncVersion == 2)
        let lifts = RunLog(folder: folder.appending(path: "lifts"))
        let clean = try lifts.save(draft.labeled(.strength))[0]
        let press = StrengthSet(exercise: "Press", reps: "8", unit: .kg, weight: "20")!
        let entered = try lifts.setStrengthSets([press], for: clean)
        let shorter = try await db.correctedRun(entered, start: time(2), end: time(9))!
        precondition((try? lifts.save(shorter, replacing: clean)) == nil)
        let cropped = try lifts.save(shorter, replacing: entered)[0]
        precondition(cropped.strengthSets == [press] && cropped.healthSyncVersion == 2)
        let full = try await db.correctedRun(cropped, start: clean.start, end: clean.end)!
        let restoredLift = try lifts.save(full, replacing: cropped)[0]
        precondition(restoredLift.strengthSets == [press] && restoredLift.healthSyncID == clean.healthSyncID)
        precondition(restoredLift.effort == clean.effort && (try? lifts.read()) == [restoredLift])
        let sports = RunLog(folder: folder.appending(path: "sports"))
        let ride = try sports.save(draft.labeled(.cycling))[0]
        let hike = try sports.changeSport(ride, to: .hike)[0]
        precondition(hike.healthSyncVersion == 2 && hike.snapshot == ride.snapshot)
        let crop = try await db.correctedRun(hike, start: time(2), end: time(9))!
        precondition(crop.sport == .hike && crop.effort == trimmed.effort)
        precondition((try? sports.save(crop.labeled(.walk), replacing: hike)) == nil)
        let revisedHike = try sports.save(crop, replacing: hike)[0]
        let restoredHike = try sports.read()[0]
        precondition(restoredHike == revisedHike && restoredHike.healthSyncVersion == 3)
        precondition(restoredHike.sportHistory == [.cycling, .hike] && restoredHike.revisions == [ride.snapshot!])
        let swim = try sports.changeSport(restoredHike, to: .swim)[0]
        precondition(swim.healthSyncID == ride.healthSyncID && swim.healthSyncVersion == 4)
        precondition(swim.recordingIDs == [1] && swim.effort == trimmed.effort && swim.canExportToHealth)
        // A Date exactly on the selected start can round down when stored as Unix seconds.
        let edge = time(64).timeIntervalSinceReferenceDate.nextUp
        let start = Date(timeIntervalSinceReferenceDate: edge)
        precondition(Date(timeIntervalSince1970: start.timeIntervalSince1970) < start)
        let offset = start.timeIntervalSince(base)
        try await insert(12, 1, offset, 0)
        try await insert(12, 2, offset + 1, 1)
        let pair = try await run(offset, offset + 2)
        precondition(pair?.effort?.count == 2 && pair?.effort?.tracked == 1)
        try await insert(3, 1, 6, 0)
        try await rejected(1, 11)
        try await db.delete(3)
        try await db.delete(1)
        for original in [item, lastPart] {
            do {
                _ = try await db.correctedRun(original, start: time(1), end: time(11))
                preconditionFailure("Missing historical source went unnoticed")
            } catch LiveDatabase.RunError.sourceChanged {}
        }
        let changed = try await run(1, 11, zones)
        let retained = try log.read()
        precondition(changed != item && changed?.recordingIDs == [2] && retained == first)
        try await insert(4, 1, 15, 0)
        try await insert(4, 3, 16, 1)
        try await rejected(15, 17)
        try await insert(5, 1, 20, 0)
        try await insert(5, 2, 20, 1)
        try await rejected(20, 22)
        try await insert(6, 1, 25, 0)
        try await insert(6, 2, 26, 4)
        try await rejected(25, 27)
        try await insert(7, 1, 30, 0)
        try await insert(7, 2, 31.5, 2.1)
        try await insert(7, 3, 33.6, 3.6)
        let broken = try await run(30, 34)
        precondition(broken == nil)
        // The visible pair alone looks valid. The clock reversed across the selection edge.
        try await insert(8, 1, 40, 0)
        try await insert(8, 2, 51, 10.2)
        try await insert(8, 3, 50.2, 10.4)
        try await insert(8, 4, 50.8, 11)
        try await rejected(50, 51)
        try await insert(9, 1, 55, 0)
        try await insert(9, 2, 60.2, 4.6)
        try await insert(9, 3, 60.8, 4.9)
        try await insert(9, 4, 59.9, 5.1)
        try await rejected(60, 61)
        var replaced = item
        replaced.recordingIDs = [1, 3]
        do {
            try log.mark(replaced, as: .pending)
            preconditionFailure("Export state moved between recordings")
        } catch RunLog.Failure.invalid {}
        var invalid = item
        invalid.recordingIDs = [1, 1]
        precondition(!invalid.valid)
        invalid.recordingIDs = nil
        precondition(!invalid.eligibleForSharing)
        let adjacent = RunRecord(start: time(11), end: time(21), seconds: 10, source: .timer, effort: effort)
        let mixed = try log.save(adjacent)
        let original = try Data(contentsOf: log.file)
        precondition(mixed == [adjacent, item])
        precondition(!adjacent.canEditTimes)
        let extra = try await run(9, 12)!
        do {
            _ = try log.save(extra, replacing: item)
            preconditionFailure("Edit overlaps a timer")
        } catch RunLog.Failure.overlap {}
        let overlap = RunRecord(start: time(2), end: time(10), seconds: 8, source: .timer, effort: effort)
        do {
            _ = try log.save(overlap)
            preconditionFailure("Overlapping timed run accepted")
        } catch RunLog.Failure.overlap {}
        try log.mark(item, as: .pending)
        let pending = try log.read().last!
        precondition(!pending.canEditTimes)
        do {
            _ = try log.save(withoutFirst, replacing: pending)
            preconditionFailure("Edit accepted during upload")
        } catch RunLog.Failure.stale {}
        try log.mark(item, as: .sent)
        let marked = try log.read()
        precondition(marked.last?.strava == .sent && marked.first?.strava == nil)
        precondition(marked.last?.canEditTimes == false)
        let remaining = try log.remove(marked.last!)
        let untouched = try Data(contentsOf: log.file)
        precondition(remaining == [adjacent] && original == untouched)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let fall = calendar.date(from: DateComponents(year: 2025, month: 11, day: 2))!
        let repeatHour = fall.addingTimeInterval(90 * 60).timeIntervalSince(base)
        try await insert(10, 1, repeatHour, 0)
        try await insert(10, 2, repeatHour + 1, 1)
        try await insert(10, 3, repeatHour + 3600, 3600)
        try await insert(10, 4, repeatHour + 3601, 3601)
        let repeated = try await run(repeatHour, repeatHour + 3600)!
        precondition(calendar.component(.hour, from: repeated.start) == calendar.component(.hour, from: repeated.end))
        precondition(repeated.seconds == 3600 && repeated.effort?.tracked == 1 && repeated.effort?.count == 2)
        let folded = DateInterval(start: repeated.start, end: repeated.end)
        precondition(folded.spansClockChange(in: calendar.timeZone))
        precondition(!folded.spansClockChange(in: TimeZone(secondsFromGMT: 0)!))
        let bothHours = try await db.correctedRun(repeated, start: repeated.start, end: time(repeatHour + 3602))!
        precondition(bothHours.seconds == 3602 && bothHours.effort?.tracked == 2)
        let midnight = fall.timeIntervalSince(base)
        try await insert(11, 1, midnight - 1, 0)
        try await insert(11, 2, midnight, 1)
        let across = try await run(midnight - 60, midnight + 60)!
        let today = ActivityDay(date: fall, records: [across, repeated], calendar: calendar)
        precondition(today.runs == [repeated] && today.seconds == 1)
        let yesterday = ActivityDay(date: fall.addingTimeInterval(-1), records: [across, repeated], calendar: calendar)
        precondition(yesterday.runs == [across] && yesterday.seconds == 1)
        print("MG recorded runs passed for interval boundaries, weighted coverage, source changes, overlap and clock errors")
    }
}
