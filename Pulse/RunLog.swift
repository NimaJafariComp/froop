import Foundation

enum WorkoutSport: String, Codable, CaseIterable {
    case run, walk, hike, cycling, strength, rowing, swim, yoga

    // A missing label is the legacy encoding for an unedited run.
    fileprivate var initialHistory: [WorkoutSport]? { self == .run ? nil : [self] }
    var supportsRoute: Bool { self != .strength && self != .yoga }

    var title: String {
        switch self {
        case .strength: "Weight training"
        default: rawValue.capitalized
        }
    }

    var symbol: String {
        switch self {
        case .run: "figure.run"
        case .walk: "figure.walk"
        case .hike: "figure.hiking"
        case .cycling: "figure.outdoor.cycle"
        case .strength: "dumbbell.fill"
        case .rowing: "figure.rower"
        case .swim: "figure.pool.swim"
        case .yoga: "figure.yoga"
        }
    }
}

struct RunRecord: Identifiable, Codable, Equatable {
    // A timer measures duration independently from the wall-clock dates stored with it.
    static func fitsElapsedTime(active: TimeInterval, elapsed: TimeInterval) -> Bool {
        active.isFinite && elapsed.isFinite && elapsed > 0 && active > 0 && active <= elapsed + 0.001
    }
    enum Source: String, Codable { case timer, recording, motion, health }
    let start: Date
    let end: Date
    let seconds: TimeInterval
    let source: Source
    enum StravaState: String, Codable { case pending, sent }
    var strava: StravaState?
    var effort: RunEffort?
    var recordingIDs: [Int64]?
    // Stored transfers share the recording log, but have no phone HR receipt chain.
    var storedBand: Bool?
    var movementPerMinute: Double?
    struct Revision: Codable, Equatable {
        let start: Date
        let end: Date
        let effort: RunEffort
        let recordingIDs: [Int64]

        var summary: RunRecord {
            RunRecord(start: start, end: end, seconds: end.timeIntervalSince(start),
                      source: .recording, effort: effort, recordingIDs: recordingIDs)
        }
    }
    var revisions: [Revision]?
    var syncKey: UUID?
    // Original entries were runs. Keep sport edits independent of time revisions and pauses.
    var sportHistory: [WorkoutSport]?
    var strengthSets: [StrengthSet]?
    // Only a locator. Export must recheck the persisted rows against the summary.
    struct TimerArchive: Codable, Equatable {
        let recording: Int64
        let firstOrdinal: Int64
    }
    var timerArchive: TimerArchive?
    var route: WorkoutRoute?
    var sport: WorkoutSport { sportHistory?.last ?? .run }
    var canEditSport: Bool { strava == nil && strengthSets == nil && valid }

    func labeled(_ type: WorkoutSport) -> Self {
        var item = self
        item.sportHistory = type.initialHistory
        return item
    }
    var snapshot: Revision? {
        guard source == .recording, storedBand != true, let effort, let recordingIDs else { return nil }
        return Revision(start: start, end: end, effort: effort, recordingIDs: recordingIDs)
    }
    var canEditTimes: Bool { source == .recording && storedBand != true && strava == nil && valid }
    var id: Date { start }

    var valid: Bool {
        if let route {
            guard source == .timer, (sportHistory?.first ?? .run).supportsRoute,
                  route.coveredSeconds > 0, route.coveredSeconds <= seconds + 0.000001,
                  route.valid(elapsed: end.timeIntervalSince(start) + 0.000001) else { return false }
        }
        if let strengthSets {
            guard sport == .strength, !strengthSets.isEmpty, StrengthSet.valid(strengthSets) else { return false }
        }
        if let sportHistory {
            guard !sportHistory.isEmpty, zip(sportHistory, sportHistory.dropFirst()).allSatisfy({ $0 != $1 })
            else { return false }
        }
        guard let effort, effort.count > 0, effort.valid(active: seconds),
              (effort.zones?.effective ?? start) <= start else { return false }
        if let movementPerMinute {
            guard storedBand == true, (0...240).contains(movementPerMinute) else { return false }
        }
        if storedBand == true {
            guard source == .recording, revisions == nil, strava == nil else { return false }
        }
        if let timerArchive {
            guard source == .timer, start.addingTimeInterval(seconds) == end,
                  timerArchive.recording > 0, timerArchive.firstOrdinal > 0,
                  Int64(effort.count - 1) <= Int64.max - timerArchive.firstOrdinal else { return false }
        }
        switch source {
        case .timer:
            guard recordingIDs == nil, revisions == nil, syncKey == nil else { return false }
        case .recording:
            guard let recordingIDs, !recordingIDs.isEmpty, recordingIDs.count <= effort.count,
                  recordingIDs.allSatisfy({ $0 > 0 }), Set(recordingIDs).count == recordingIDs.count,
                  seconds == end.timeIntervalSince(start), seconds <= 26 * 3600, effort.tracked > 0 else { return false }
            if let revisions {
                guard let first = revisions.first, var next = snapshot else { return false }
                for previous in revisions.reversed() {
                    guard previous.summary.valid, previous.start != next.start || previous.end != next.end,
                          previous.start < next.end, next.start < previous.end,
                          first.start < next.end, next.start < first.end,
                          !Set(next.recordingIDs).isDisjoint(with: first.recordingIDs) else { return false }
                    next = previous
                }
            }
        case .motion, .health:
            return false
        }
        return start >= .distantPast && end <= .distantFuture && end.timeIntervalSince(start) >= 1 &&
            seconds >= 1 && Self.fitsElapsedTime(active: seconds, elapsed: end.timeIntervalSince(start))
    }
}

// The stored counter is provisional. Suggest a label for review, never auto-save.
extension WorkoutSport {
    static func suggestion(movementPerMinute rate: Double, bpm: Double, before start: Date,
                           history: [RunRecord]) -> Self? {
        guard (0...240).contains(rate), (30...220).contains(bpm) else { return nil }
        let matches = history.compactMap { run -> Self? in
            guard run.end <= start, run.storedBand == true, run.valid,
                  let prior = run.movementPerMinute, abs(rate - prior) <= 18,
                  let average = run.effort?.average, abs(bpm - average) <= 15 else { return nil }
            return run.sport
        }
        guard Set(matches).count <= 1 else { return nil }
        if matches.count >= 2 { return matches.first }
        if (72...132).contains(rate) { return .walk }
        if (144...204).contains(rate) { return .run }
        return nil
    }
}

struct RunTimer {
    let start: Date
    let sport: WorkoutSport
    private let origin: ContinuousClock.Instant
    private var runningSince: ContinuousClock.Instant?
    private var pausedAt: ContinuousClock.Instant?
    private var accumulated = Duration.zero

    private(set) var strengthSets: [StrengthSet] = []
    private(set) var route: WorkoutRoute?
    private(set) var effort: RunEffort
    private(set) var tracking = true
    private var lastSample: ContinuousClock.Instant?
    private var timerArchive: RunRecord.TimerArchive?

    init(date: Date = .now, at now: ContinuousClock.Instant = .now,
         zones: HeartZones? = nil, sport: WorkoutSport = .run, trackRoute: Bool = false) {
        effort = RunEffort(zones: zones)
        if trackRoute && sport.supportsRoute { route = WorkoutRoute() }
        self.sport = sport
        start = date
        origin = now
        runningSince = now
    }

    var paused: Bool { runningSince == nil }

    mutating func receivePosition(latitude: Double, longitude: Double, accuracy: Double,
                                  timestamp: Date, received: Date = .now, at time: ContinuousClock.Instant = .now) {
        guard tracking, route != nil, let runningSince else { return }
        let elapsed = (time - origin) / .seconds(1)
        let fix = elapsed - received.timeIntervalSince(timestamp)
        guard abs(received.timeIntervalSince(start) - elapsed) <= 1,
              fix >= (runningSince - origin) / .seconds(1) else { return endRouteSegment() }
        route?.add(elapsed: fix, latitude: latitude, longitude: longitude, horizontalAccuracy: accuracy,
                   receivedElapsed: elapsed)
    }

    mutating func endRouteSegment() { route?.endSegment() }

    func elapsed(at time: ContinuousClock.Instant) -> Duration {
        accumulated + (runningSince.map { max(.zero, time - $0) } ?? .zero)
    }

    mutating func receive(bpm: Int, at time: ContinuousClock.Instant, startsSegment: Bool,
                          archive: RunRecord.TimerArchive? = nil) {
        guard tracking, let runningSince, time >= runningSince else { return }
        let seconds = elapsed(at: time) / .seconds(1)
        let prior = effort.count
        effort.receive(bpm: bpm, elapsed: seconds, startsSegment: startsSegment)
        lastSample = time
        // Segment breaks affect measured time, but each included callback still needs its own row.
        guard pausedAt == nil, effort.count > prior, let archive,
              archive.recording > 0, archive.firstOrdinal > 0 else { return endArchive() }
        if prior == 0 {
            timerArchive = archive
        } else if let first = timerArchive,
                  first.recording != archive.recording || archive.firstOrdinal - first.firstOrdinal != Int64(prior) {
            endArchive()
        }
    }

    mutating func endArchive() {
        timerArchive = nil
    }

    mutating func endHeartRate() {
        pause(freshSignal: false)
        endArchive()
        tracking = false
    }

    mutating func pause(at time: ContinuousClock.Instant = .now, freshSignal: Bool = true) {
        guard let runningSince else { return }
        let end = freshSignal ? time : lastSample ?? pausedAt ?? runningSince
        accumulated = elapsed(at: end)
        self.runningSince = nil
        pausedAt = end
        let cutoff = (end - origin) / .seconds(1)
        route?.trim(to: cutoff)
        effort.endSegment()
    }

    mutating func resume(at time: ContinuousClock.Instant = .now) {
        guard paused, tracking else { return }
        endArchive()
        runningSince = time
        lastSample = nil
    }

    mutating func setStrengthSets(_ sets: [StrengthSet]) throws {
        guard sport == .strength, StrengthSet.valid(sets) else { throw RunLog.Failure.invalid }
        strengthSets = sets
    }

    var summary: RunRecord? {
        guard paused, let pausedAt else { return nil }
        return RunRecord(start: start, end: start.addingTimeInterval((pausedAt - origin) / .seconds(1)),
                         seconds: accumulated / .seconds(1), source: .timer, effort: effort,
                         strengthSets: strengthSets.isEmpty ? nil : strengthSets, timerArchive: timerArchive,
                         route: (route?.coveredSeconds ?? 0) > 0 ? route : nil).labeled(sport)
    }
}

struct RunLog {
    enum Failure: Error { case invalid, overlap, stale }
    // A run-only build must reject a mixed log instead of exporting every activity as a run.
    private struct SportLog: Codable {
        let workouts: [RunRecord]?
        // Use a different key so a pre-strength app cannot silently strip the sets on rewrite.
        let workoutsWithSets: [RunRecord]?
        let workoutsWithRoutes: [RunRecord]?
    }
    let folder: URL
    // Older mixed-source logs remain untouched. No automatic migration into the MG log.
    var file: URL { folder.appending(path: "mg-runs-v1.json") }
    // Older builds only understand timed runs. Keep that log readable on rollback.
    private var recordedFile: URL { folder.appending(path: "mg-recorded-runs-v1.json") }

    init(folder: URL = LiveSession.storage().appending(path: "Runs")) {
        self.folder = folder
    }

    private var profile: URL { folder.appending(path: "zones-v1.json") }

    func zones() throws -> HeartZones? {
        let data: Data
        do { data = try Data(contentsOf: profile) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        let zones = try JSONDecoder().decode(HeartZones.self, from: data)
        guard zones.valid, zones.effective <= .now else { throw Failure.invalid }
        return zones
    }

    func setZones(_ zones: HeartZones?) throws {
        if let zones {
            guard zones.valid, zones.effective <= .now else { throw Failure.invalid }
            if try self.zones()?.cutoffs == zones.cutoffs { return }
            try store(zones, at: profile)
        } else {
            try FileManager.default.removeItem(at: profile)
        }
    }

    func read() throws -> [RunRecord] {
        let timers = try read(file, source: .timer)
        let recorded = try read(recordedFile, source: .recording)
        if recorded.isEmpty { return timers }
        let records = (timers + recorded).sorted { $0.start > $1.start }
        guard zip(records, records.dropFirst()).allSatisfy({ $0.start >= $1.end }),
              Set(records.map(\.healthSyncID)).count == records.count else { throw Failure.invalid }
        return records
    }

    private func read(_ url: URL, source: RunRecord.Source) throws -> [RunRecord] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        let decoder = JSONDecoder()
        let records: [RunRecord]
        if let log = try? decoder.decode(SportLog.self, from: data) {
            let groups = [log.workouts, log.workoutsWithSets, log.workoutsWithRoutes].compactMap { $0 }
            guard groups.count == 1, let entries = groups.first,
                  entries.allSatisfy({ $0.sportHistory != nil }),
                  entries.contains(where: { $0.route != nil }) == (log.workoutsWithRoutes != nil),
                  log.workoutsWithRoutes != nil ||
                  entries.contains(where: { $0.strengthSets != nil }) == (log.workoutsWithSets != nil)
            else { throw Failure.invalid }
            records = entries.map { $0.sportHistory == [.run] ? $0.labeled(.run) : $0 }
        } else {
            records = try decoder.decode([RunRecord].self, from: data)
            guard records.allSatisfy({ $0.sportHistory == nil && $0.route == nil }) else { throw Failure.invalid }
        }
        guard records.allSatisfy({ $0.source == source && $0.valid }),
              zip(records, records.dropFirst()).allSatisfy({ $0.start >= $1.end }) else {
            throw Failure.invalid
        }
        return records
    }

    // Preview and commit both check the full log, including a possibly newer timer or export.
    func reviewing(_ record: RunRecord, replacing original: RunRecord?) throws -> [RunRecord] {
        guard record.valid, record.sportHistory == record.sport.initialHistory,
              record.source != .recording || record.end <= .now,
              record.revisions == nil, record.syncKey == nil, record.strava == nil else { throw Failure.invalid }
        var items = try read()
        var revised = record
        if let original {
            guard original.canEditTimes, record.canEditTimes, original.sport == record.sport,
                  record.strengthSets == nil,
                  let earlier = original.snapshot,
                  let index = items.firstIndex(of: original)
            else { throw Failure.stale }
            items.remove(at: index)
            revised.revisions = (original.revisions ?? []) + [earlier]
            revised.syncKey = original.syncKey
            revised.sportHistory = original.sportHistory
            revised.strengthSets = original.strengthSets
            guard revised.valid else { throw Failure.invalid }
        } else if record.source == .recording {
            // Two different runs may be assigned the same minute after a deletion or trim.
            revised.syncKey = UUID()
        }
        guard !items.contains(where: { $0.start < revised.end && revised.start < $0.end }) else {
            throw Failure.overlap
        }
        guard try !restWindows().contains(where: { $0.start < revised.end && revised.start < $0.end }) else {
            throw RestWindow.Failure.overlap
        }
        guard !items.contains(where: { $0.healthSyncID == revised.healthSyncID }) else { throw Failure.invalid }
        items.append(revised)
        return items.sorted { $0.start > $1.start }
    }

    func save(_ record: RunRecord, replacing original: RunRecord? = nil) throws -> [RunRecord] {
        try write(reviewing(record, replacing: original), source: record.source)
    }

    func setStrengthSets(_ sets: [StrengthSet], for record: RunRecord) throws -> RunRecord {
        guard record.sport == .strength, StrengthSet.valid(sets) else { throw Failure.invalid }
        var items = try read()
        guard record.strava != .pending, let i = items.firstIndex(of: record) else { throw Failure.stale }
        items[i].strengthSets = sets.isEmpty ? nil : sets
        _ = try write(items, source: record.source)
        return items[i]
    }

    func changeSport(_ record: RunRecord, to sport: WorkoutSport) throws -> [RunRecord] {
        var records = try read()
        guard record.canEditSport, record.sport != sport,
              let index = records.firstIndex(of: record) else { throw Failure.stale }
        records[index].sportHistory = (record.sportHistory ?? [.run]) + [sport]
        return try write(records, source: record.source)
    }

    func removeRoute(_ record: RunRecord) throws -> [RunRecord] {
        var records = try read()
        guard record.route != nil,
              let index = records.firstIndex(of: record) else { throw Failure.stale }
        records[index].route = nil
        return try write(records, source: record.source)
    }

    func remove(_ record: RunRecord) throws -> [RunRecord] {
        guard record.valid else { throw Failure.invalid }
        return try write(read().filter { $0 != record }, source: record.source)
    }

    func mark(_ record: RunRecord, as state: RunRecord.StravaState?) throws {
        var items = try read()
        guard record.eligibleForSharing, let i = items.firstIndex(where: { $0.id == record.id }) else {
            throw Failure.invalid
        }
        var expected = record
        expected.strava = items[i].strava
        guard items[i] == expected else { throw Failure.invalid }
        switch (items[i].strava, state) {
        case (nil, .pending), (.pending, .sent), (.pending, nil):
            items[i].strava = state
            _ = try write(items, source: record.source)
        default: throw Failure.invalid
        }
    }

    private func write(_ records: [RunRecord], source: RunRecord.Source) throws -> [RunRecord] {
        let entries = records.filter { $0.source == source }
        let destination = source == .timer ? file : recordedFile
        let hasRoutes = entries.contains { $0.route != nil }
        if hasRoutes || entries.contains(where: { $0.sportHistory != nil }) {
            var explicit = entries
            for i in explicit.indices where explicit[i].sportHistory == nil { explicit[i].sportHistory = [.run] }
            let hasSets = explicit.contains { $0.strengthSets != nil }
            try store(SportLog(workouts: hasSets || hasRoutes ? nil : explicit,
                               workoutsWithSets: hasSets && !hasRoutes ? explicit : nil,
                               workoutsWithRoutes: hasRoutes ? explicit : nil),
                      at: destination)
        } else {
            try store(entries, at: destination)
        }
        return records
    }

    func store(_ value: some Encodable, at destination: URL) throws {
        var directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try JSONEncoder().encode(value).write(to: destination, options: [.atomic, .completeFileProtection])
    }
}

extension RunRecord {
    var eligibleForSharing: Bool {
        storedBand != true && valid && (effort?.tracked ?? 0) > 0 && end <= .now
    }

    var canExportToHealth: Bool {
        // The log lacks pause boundaries, so only a continuous interval can be represented faithfully.
        eligibleForSharing && start.addingTimeInterval(seconds) == end
    }

    var healthSyncID: String {
        if let syncKey { return "local.research.Pulse.run.\(syncKey.uuidString)" }
        // Existing runs retain the key older builds used before time editing.
        let first = revisions?.first?.start ?? start
        return "local.research.Pulse.run.\(first.timeIntervalSinceReferenceDate.bitPattern)"
    }

    var healthSyncVersion: Int { (revisions?.count ?? 0) + (sportHistory?.count ?? 1) }
}
