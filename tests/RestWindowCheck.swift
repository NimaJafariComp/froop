import Foundation

@main
struct RestWindowCheck {
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = RunLog(folder: folder)
        let zone = "America/Los_Angeles"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        func date(_ month: Int, _ day: Int, _ hour: Int) -> Date {
            calendar.date(from: DateComponents(year: 2025, month: month, day: day, hour: hour))!
        }
        let bed = date(3, 8, 22), wake = date(3, 9, 7)
        let spring = RestWindow(kind: .main, start: bed, onset: date(3, 9, 3), end: wake, zoneID: zone)
        let fall = RestWindow(kind: .main, start: date(11, 1, 22), onset: nil, end: date(11, 2, 7), zoneID: zone)
        precondition(spring.latency == 4 * 3600 && spring.interval.duration == 8 * 3600)
        precondition(fall.latency == nil && fall.interval.duration == 10 * 3600)
        precondition(spring.endDay == DateComponents(year: 2025, month: 3, day: 9))
        let earlier = RestWindow.napEnding(on: wake, now: date(3, 11, 13), calendar: calendar)
        precondition(earlier.end == date(3, 9, 13) && earlier.interval.duration == 1800)
        precondition(earlier.zoneID == zone && earlier.kind == .nap && earlier.onset == nil)
        let preview = try log.reviewRest(spring, replacing: nil)
        precondition(preview == [spring] && (try? log.restWindows()) == [])
        _ = try log.saveRest(spring, replacing: nil)
        _ = try log.saveRest(fall, replacing: nil)
        precondition((try? RunLog(folder: folder).restWindows()) == [fall, spring])
        try checkDiary(log, spring: spring, fall: fall)

        // The same end instant is March 9 in California and March 10 in UTC.
        let late = RestWindow(kind: .main, start: date(3, 9, 20), onset: nil, end: date(3, 9, 22), zoneID: zone)
        try rejects(.mainExists) { _ = try log.saveRest(late, replacing: nil) }
        let utc = RestWindow(kind: .main, start: late.start, onset: nil, end: late.end, zoneID: "UTC")
        let allowed = try log.reviewRest(utc, replacing: nil)
        precondition(allowed == [fall, utc, spring])
        let nap = RestWindow(id: spring.id, kind: .nap, start: bed, onset: bed, end: wake, zoneID: zone)
        _ = try log.saveRest(nap, replacing: spring)
        precondition(nap.latency == 0 && (try? log.restWindows()) == [fall, nap])
        try rejects(.stale) { _ = try log.removeRest(spring) }
        try rejects(.stale) { _ = try log.saveRest(nap, replacing: spring) }
        try rejects(.stale) { _ = try log.saveRest(late, replacing: nap) }
        try rejects(.stale) { _ = try log.saveRest(nap, replacing: nil) }
        _ = try log.saveRest(late, replacing: nil)
        try rejects(.mainExists) { _ = try log.saveRest(spring, replacing: nap) }
        _ = try log.removeRest(late)
        _ = try log.saveRest(spring, replacing: nap)
        let trimmed = RestWindow(id: fall.id, kind: .main, start: fall.start.addingTimeInterval(600),
                                 onset: nil, end: fall.end, zoneID: zone)
        _ = try log.saveRest(trimmed, replacing: fall)
        let early = RestWindow(kind: .nap, start: bed.addingTimeInterval(-60), onset: nil, end: bed, zoneID: zone)
        _ = try log.saveRest(early, replacing: nil)
        let extended = RestWindow(id: early.id, kind: .nap, start: early.start, onset: nil,
                                  end: bed.addingTimeInterval(1), zoneID: zone)
        try rejects(.overlap) { _ = try log.saveRest(extended, replacing: early) }
        precondition((try? log.restWindows()) == [trimmed, spring, early])
        try checkConflicts(log, wake)
        try checkInvalid(log, bed)
        print("Rest checks passed for DST, diary estimates, latency, edits, conflicts and malformed data")
    }

    private static func checkDiary(_ log: RunLog, spring: RestWindow, fall: RestWindow) throws {
        let oldFile = try Data(contentsOf: log.folder.appending(path: "mg-rest-v1.json"))
        precondition(!String(decoding: oldFile, as: UTF8.self).contains("awakeMinutes"))
        let old = try log.restWindows()
        precondition(old.allSatisfy { $0.awakeMinutes == nil && $0.estimatedSleep == nil && $0.estimatedEfficiency == nil })
        func edited(_ minutes: Int) -> RestWindow {
            RestWindow(id: spring.id, kind: .main, start: spring.start, onset: spring.onset,
                       end: spring.end, zoneID: spring.zoneID, awakeMinutes: minutes)
        }
        // Spring has eight elapsed hours in bed and four hours after reported onset.
        let zero = edited(0)
        precondition(zero.estimatedSleep == 4 * 3600 && zero.estimatedEfficiency == 0.5)
        _ = try log.saveRest(zero, replacing: spring)
        precondition((try? log.restWindows()) == [fall, zero])
        let changed = edited(30)
        precondition(changed.estimatedSleep == 12_600 && changed.estimatedEfficiency == 0.4375)
        _ = try log.saveRest(changed, replacing: zero)
        precondition((try? RunLog(folder: log.folder).restWindows()) == [fall, changed])
        try rejects(.stale) { _ = try log.saveRest(spring, replacing: zero) }
        _ = try log.saveRest(spring, replacing: changed)
        precondition((try? log.restWindows()) == old)
        precondition(edited(240).estimatedSleep == 0 && edited(240).estimatedEfficiency == 0)
        let repeated = RestWindow(kind: .main, start: fall.start, onset: fall.start,
                                  end: fall.end, zoneID: fall.zoneID, awakeMinutes: 60)
        precondition(repeated.estimatedSleep == 9 * 3600 && repeated.estimatedEfficiency == 0.9)
    }

    private static func checkConflicts(_ log: RunLog, _ wake: Date) throws {
        var effort = RunEffort(zones: nil)
        effort.receive(bpm: 85, elapsed: 0, startsSegment: true)
        effort.receive(bpm: 90, elapsed: 1, startsSegment: false)
        func workout(_ start: Double) -> RunRecord {
            RunRecord(start: wake.addingTimeInterval(start), end: wake.addingTimeInterval(start + 60),
                      seconds: 60, source: .recording, effort: effort, recordingIDs: [1])
        }
        let timer = RunRecord(start: wake.addingTimeInterval(-60), end: wake,
                              seconds: 60, source: .timer, effort: effort)
        try rejects(.overlap) { _ = try log.save(timer) }
        try rejects(.overlap) { _ = try log.save(workout(-1)) }
        let saved = try log.save(workout(0))[0]
        try rejects(.overlap) { _ = try log.save(workout(-1), replacing: saved) }
        let conflict = RestWindow(kind: .nap, start: wake.addingTimeInterval(59), onset: nil,
                                  end: wake.addingTimeInterval(120), zoneID: "UTC")
        try rejects(.workout) { _ = try log.saveRest(conflict, replacing: nil) }
        let after = RestWindow(kind: .nap, start: saved.end, onset: nil, end: conflict.end, zoneID: "UTC")
        _ = try log.saveRest(after, replacing: nil)
        precondition((try? log.read()) == [saved])
        _ = try log.removeRest(after)
        try rejects(.stale) { _ = try log.removeRest(after) }
    }

    private static func checkInvalid(_ log: RunLog, _ base: Date) throws {
        let start = base.addingTimeInterval(-7 * 86400)
        func nap(_ seconds: Double, onset: Date? = nil, zone: String = "UTC", awake: Int? = nil) -> RestWindow {
            RestWindow(kind: .nap, start: start, onset: onset, end: start.addingTimeInterval(seconds),
                       zoneID: zone, awakeMinutes: awake)
        }
        let now = Date.now
        let future = RestWindow(kind: .main, start: now, onset: now, end: now.addingTimeInterval(3600),
                                zoneID: "UTC", awakeMinutes: 0)
        precondition(future.estimatedSleep == nil && future.estimatedEfficiency == nil)
        precondition(nap(-1).interval.duration == 0)
        _ = try log.reviewRest(nap(26 * 3600), replacing: nil)
        for bad in [future, nap(-1), nap(0), nap(26 * 3600 + 1), nap(30, zone: "Invalid/Zone"),
                    nap(30, onset: start.addingTimeInterval(-1)), nap(30, onset: start.addingTimeInterval(30))] {
            try rejects(.invalid) { _ = try log.saveRest(bad, replacing: nil) }
        }
        for bad in [nap(60, awake: 0), nap(60, onset: start, awake: -1), nap(60, onset: start, awake: .min),
                    nap(60, onset: start, awake: .max), nap(120, onset: start + 1, awake: 2),
                    nap(60, onset: start - 1, awake: 0), nap(26 * 3600 + 1, onset: start, awake: 0)] {
            precondition(bad.endDay == nil && bad.estimatedSleep == nil && bad.estimatedEfficiency == nil)
            try rejects(.invalid) { _ = try log.saveRest(bad, replacing: nil) }
        }
        let file = log.folder.appending(path: "mg-rest-v1.json")
        // A clock adjustment can put an already-saved entry in the future.
        try JSONEncoder().encode([future]).write(to: file)
        var effort = RunEffort(zones: nil)
        effort.receive(bpm: 70, elapsed: 0, startsSegment: true)
        let timer = RunRecord(start: start.addingTimeInterval(-60), end: start, seconds: 60, source: .timer, effort: effort)
        precondition(timer.valid)
        _ = try log.save(timer)
        let removed = try log.removeRest(future)
        precondition(removed.isEmpty)
        try rejects(.invalid) { _ = try log.saveRest(future, replacing: nil) }
        let valid = nap(30)
        for data in [Data("[".utf8), try JSONEncoder().encode([nap(-1)]), try JSONEncoder().encode([valid, valid]),
                     try JSONEncoder().encode([nap(60, onset: start, awake: .max)])] {
            try data.write(to: file)
            try rejects(.invalid) { _ = try log.saveRest(valid, replacing: nil) }
            precondition((try? Data(contentsOf: file)) == data)
        }
    }

    private static func rejects(_ expected: RestWindow.Failure, _ action: () throws -> Void) throws {
        do {
            try action()
            preconditionFailure("Unexpectedly accepted rest or workout")
        } catch let error as RestWindow.Failure {
            precondition(error == expected)
        }
    }
}
