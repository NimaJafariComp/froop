import Foundation
import SQLite3

struct PhoneReceipt: Identifiable, Sendable {
    let recording: Int64
    let id: Int64
    let received: Date
    let elapsed: Double
    let bpm: Int
    let startsSegment: Bool
    let rrBytes: Data
    var contactConfirmed = false // False includes missing flags and legacy receipts.

    var intervalTicks: String {
        stride(from: 0, to: rrBytes.count - 1, by: 2).map { offset in
            let i = rrBytes.startIndex + offset
            return String(UInt16(rrBytes[i]) | UInt16(rrBytes[i + 1]) << 8)
        }.joined(separator: " · ")
    }
}

struct SensorReceipt: Equatable, Sendable {
    let recording: Int64
    let id: Int64
    let anchor: Int64 // Last accepted heart receipt, not a device-clock alignment.
    let received: Date
    let elapsed: TimeInterval
    let route: UInt8
    let revision: String
    let frame: Data // Empty marks a break on this route.

    var valid: Bool {
        recording > 0 && id > 0 && anchor > 0 && received.timeIntervalSince1970.isFinite &&
        elapsed.isFinite && elapsed >= 0 && (3...5).contains(route) &&
        (1...32).contains(revision.utf8.count) && revision.utf8.allSatisfy { (33...126).contains($0) } &&
        frame.count <= 8192
    }
}

struct HeartReceipt: Sendable {
    let id: Int64
    let received: Date
    let bpm: Int
    let startsSegment: Bool
    let elapsed: Double
    var contactConfirmed = false
    // Only read for compact pulse comparisons. Empty and unreadable are distinct.
    var intervalBytes: Data? = nil
}

struct RateWindow: Sendable {
    static let quarterHour: TimeInterval = 900
    let start: Date
    let low: Int
    let high: Int
    let count: Int

    static func overnight(endingOn date: Date, calendar: Calendar = .current) -> DateInterval? {
        guard let evening = calendar.date(byAdding: .day, value: -1, to: date),
              let start = calendar.date(bySettingHour: 22, minute: 0, second: 0, of: evening),
              let end = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: date),
              calendar.isDate(start, inSameDayAs: evening), calendar.isDate(end, inSameDayAs: date),
              start < end else { return nil }
        return DateInterval(start: start, end: end)
    }
}

enum BandReceiptPeriod {
    static func interval(day: Date, now: Date, overnight: Bool, calendar: Calendar = .current) -> DateInterval? {
        guard let date = calendar.dateInterval(of: .day, for: day), date.start <= now else { return nil }
        if overnight {
            guard let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: date.start).day,
                  let window = NightWindow(offset: offset, through: now, calendar: calendar),
                  calendar.isDate(window.period.end, inSameDayAs: day) else { return nil }
            return window.observed
        }
        return observed(date, through: now)
    }

    static func observed(_ period: DateInterval, through now: Date) -> DateInterval {
        // Keep the minute query key open for a final pair straddling midnight or 08:00.
        let minute = Date(timeIntervalSinceReferenceDate: floor(now.timeIntervalSinceReferenceDate / 60) * 60)
        let closing = minute == period.end && now.timeIntervalSince(period.end) < LiveSession.maximumCoverageGap
        let end = closing ? minute.addingTimeInterval(-60) : min(period.end, minute)
        return DateInterval(start: period.start, end: max(period.start, end))
    }
}

/// Offsets refer to the morning on Home. A current night can still be in progress.
struct NightWindow: Equatable, Sendable {
    let offset: Int
    let period: DateInterval
    let observed: DateInterval

    init?(offset: Int, through now: Date, calendar: Calendar = .current) {
        guard offset <= 0,
              let morning = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
              morning >= .distantPast,
              let night = RateWindow.overnight(endingOn: morning, calendar: calendar),
              night.start < now else { return nil }
        self.offset = offset
        period = night
        observed = BandReceiptPeriod.observed(night, through: now)
    }

    /// Seven-day pages ending today, a week ago, and so on. A tap keeps the same page.
    static func offsets(including selected: Int) -> ClosedRange<Int> {
        let end = max(Int.min + 6, min(0, selected)) / 7 * 7
        return (end - 6)...end
    }

    static func week(through now: Date, including offset: Int = 0, calendar: Calendar = .current) -> [Self] {
        offsets(including: offset).compactMap { Self(offset: $0, through: now, calendar: calendar) }
    }

    /// Match the diary's saved wake date even after travel. Naps cannot supply the main estimate.
    func mainRest(in entries: [RestWindow], zone: TimeZone = .current) -> RestWindow? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = calendar.dateComponents([.year, .month, .day], from: period.end)
        return entries.first { $0.kind == .main && $0.endDay == day }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        if seconds == 0 { return "0 min" }
        if seconds < 60 { return "<1 min" }
        return Duration.seconds(Int(seconds / 60) * 60).formatted(.units(allowed: [.hours, .minutes]))
    }

    static func displayTime(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return duration(seconds) }
        return Duration.seconds(Int(seconds / 60) * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    func coveredSeconds(from database: LiveDatabase) async throws -> TimeInterval? {
        try await database.windowCoverage(in: observed, includeIntervals: false)?.seconds
    }
}

/// A rolling week ending on the selected morning, independent of the Sleep tab’s paged weeks.
struct NightRecording: Identifiable, Sendable {
    let id: Date
    let observed: DateInterval
    let signal: WindowCoverage.Summary?

    static func week(ending day: Date, through now: Date, database: LiveDatabase,
                     previous: [Self] = [], calendar: Calendar = .current) async throws -> [Self] {
        let end = calendar.startOfDay(for: day)
        var result = [Self]()
        for offset in -6...0 {
            try Task.checkCancellation()
            guard let morning = calendar.date(byAdding: .day, value: offset, to: end),
                  let window = BandReceiptPeriod.interval(day: morning, now: now, overnight: true, calendar: calendar)
            else { throw LiveDatabase.Failure.storage }
            if let saved = previous.first(where: { $0.id == morning && $0.observed == window && $0.signal != nil }) {
                result.append(saved)
            } else {
                let signal = try await database.overnightCoverage(in: window)
                result.append(Self(id: morning, observed: window, signal: signal))
            }
        }
        return result
    }
}

/// Chart slots include unobserved periods. The cutoff belongs to the query that produced the values.
struct RateBins: Sendable {
    // One reading or the entire contiguous gap around the selected slot.
    static func selection<Value>(in values: [Value?], at index: Int) -> Range<Int> {
        var start = index
        var end = index + 1
        if values[index] == nil {
            while start > 0 && values[start - 1] == nil { start -= 1 }
            while end < values.count && values[end] == nil { end += 1 }
        }
        return start..<end
    }

    struct Bin: Identifiable, Sendable {
        let start: Date
        let end: Date
        let through: Date
        let value: RateWindow?
        var id: Date { start }
        var center: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }
        var future: Bool { through == start }
        var partial: Bool { !future && through < end }
    }

    let bins: [Bin]

    init(windows: [RateWindow], period: DateInterval, daily: Bool, through: Date, calendar: Calendar = .current) {
        let values = Dictionary(grouping: windows, by: \.start)
        var slots: [Bin] = []
        var start = period.start
        while start < period.end {
            // Match the local calendar day or the elapsed 900-second slots used by dailyRates.
            let boundary = daily ? calendar.dateInterval(of: .day, for: start)?.end : start.addingTimeInterval(RateWindow.quarterHour)
            guard let boundary, boundary > start, slots.count < (daily ? RateTrend.maximumDays : 180) else {
                bins = []
                return
            }
            let end = min(boundary, period.end)
            let cutoff = min(end, max(start, through))
            let rows = values[start]
            let value = cutoff > start && rows?.count == 1 ? rows?.first : nil
            slots.append(Bin(start: start, end: end, through: cutoff, value: value))
            start = end
        }
        bins = slots
    }

    func index(at date: Date) -> Int? {
        bins.firstIndex { $0.start <= date && date < $0.end }
    }

    func move(from index: Int, by step: Int) -> Int? {
        guard bins.indices.contains(index), step == -1 || step == 1 else { return nil }
        let next = index + step
        return bins.indices.contains(next) ? next : nil
    }
}

struct Recording: Identifiable, Sendable {
    let id: Int64
    let start: Date
    let elapsed: Double
    let count: Int
    let low: Int
    let high: Int
    let breaks: Int
    let withRR: Int
}

struct RateTrend: Sendable {
    static let maximumDays = 366

    enum Span: String, CaseIterable {
        case today = "Today", yesterday = "Yesterday", week = "7 days", month = "30 days"
        case quarter = "3 months", halfYear = "6 months", year = "1 year", custom = "Custom"

        func interval(through now: Date, from first: Date? = nil, to last: Date? = nil,
                      calendar: Calendar = .current) -> DateInterval? {
            guard now > .distantPast, now < .distantFuture,
                  let today = calendar.dateInterval(of: .day, for: now) else { return nil }
            let start: Date?
            switch self {
            case .today: return today
            case .yesterday: return calendar.dateInterval(of: .day, for: today.start.addingTimeInterval(-1))
            case .week, .month:
                start = calendar.date(byAdding: .day, value: self == .week ? -6 : -29, to: today.start)
            case .quarter, .halfYear:
                // The exclusive upper boundary keeps today in the rolling calendar span.
                start = calendar.date(byAdding: .month, value: self == .quarter ? -3 : -6, to: today.end)
            case .year:
                start = calendar.date(byAdding: .year, value: -1, to: today.end)
            case .custom:
                guard let first, let last, first > .distantPast, last > .distantPast,
                      first < today.end, last < today.end,
                      let a = calendar.dateInterval(of: .day, for: first),
                      let b = calendar.dateInterval(of: .day, for: last),
                      a.start < b.end,
                      let limit = calendar.date(byAdding: .day, value: RateTrend.maximumDays, to: a.start),
                      b.end <= limit else { return nil }
                return DateInterval(start: a.start, end: b.end)
            }
            guard let start, start < today.end else { return nil }
            return DateInterval(start: calendar.startOfDay(for: start), end: today.end)
        }
    }

    let period: DateInterval
    let days: [RateWindow]
    let dayCount: Int
    let quarters: [RateWindow]

    static func read(from database: LiveDatabase, days count: Int, through now: Date,
                     calendar: Calendar = .current) async throws -> Self {
        guard (1...maximumDays).contains(count), let today = calendar.dateInterval(of: .day, for: now),
              let start = calendar.date(byAdding: .day, value: 1 - count, to: today.start) else {
            throw LiveDatabase.Failure.storage
        }
        return try await read(from: database, period: DateInterval(start: calendar.startOfDay(for: start), end: today.end),
                              through: now, calendar: calendar)
    }

    static func read(from database: LiveDatabase, period: DateInterval, through now: Date,
                     overnight: Bool = false, calendar: Calendar = .current) async throws -> Self {
        guard now > .distantPast, now < .distantFuture, period.duration > 0,
              let today = calendar.dateInterval(of: .day, for: now),
              period.start > .distantPast, period.start <= now, period.end <= today.end,
              period.start == calendar.startOfDay(for: period.start),
              period.end == calendar.startOfDay(for: period.end),
              let limit = calendar.date(byAdding: .day, value: maximumDays, to: period.start),
              period.end <= limit else { throw LiveDatabase.Failure.storage }
        var output: [RateWindow] = []
        var quarters: [RateWindow] = []
        var count = 0
        var date = period.start
        // Yield between indexed days so a long history query cannot starve the live writer.
        while date < period.end {
            try Task.checkCancellation()
            guard let day = calendar.dateInterval(of: .day, for: date), day.end > date, count < maximumDays else {
                throw LiveDatabase.Failure.storage
            }
            // Overnight ranges belong to their morning, even when all readings precede midnight.
            let window: DateInterval
            if overnight {
                guard let night = RateWindow.overnight(endingOn: day.start, calendar: calendar) else {
                    throw LiveDatabase.Failure.storage
                }
                window = night
            } else {
                window = day
            }
            let windows = try await database.dailyRates(in: DateInterval(start: window.start, end: min(window.end, now)))
            if day == period { quarters = windows }
            if let low = windows.map(\.low).min(), let high = windows.map(\.high).max() {
                output.append(RateWindow(start: day.start, low: low, high: high,
                                         count: windows.reduce(0) { $0 + $1.count }))
            }
            count += 1
            date = day.end
        }
        return Self(period: period, days: output, dayCount: count, quarters: quarters)
    }
}

/// A single saved heart rate reading marks the local day. No minimum duration or continuous wear is implied.
struct RecordingStreak: Sendable {
    struct Day: Sendable {
        let date: Date
        let recorded: Bool
        let bandOnly: Bool
    }

    let count: Int
    let week: [Day]

    static func read(from database: LiveDatabase, through cutoff: Date,
                     calendar: Calendar = .current,
                     hasBandReading: @Sendable (DateInterval) async throws -> Bool = { _ in false }) async throws -> Self {
        guard cutoff > .distantPast, cutoff < .distantFuture else { throw LiveDatabase.Failure.storage }
        var end = cutoff
        var week: [Day] = []
        var count = 0
        var consecutive = true
        repeat {
            try Task.checkCancellation()
            // Last whole second before the exclusive cutoff, even a fraction of a second after midnight.
            let point = Date(timeIntervalSinceReferenceDate: ceil(end.timeIntervalSinceReferenceDate) - 1)
            guard let day = calendar.dateInterval(of: .day, for: point),
                  day.start > .distantPast, day.start < end, end <= day.end else { throw LiveDatabase.Failure.storage }
            let phone = try await database.hasReceipt(from: day.start, until: end)
            let bandOnly = phone ? false : try await hasBandReading(DateInterval(start: day.start, end: end))
            let recorded = phone || bandOnly
            if week.count < 7 { week.append(Day(date: day.start, recorded: recorded, bandOnly: bandOnly)) }
            consecutive = consecutive && recorded
            if consecutive { count += 1 }
            end = day.start
        } while week.count < 7 || consecutive
        return Self(count: count, week: week.reversed())
    }
}

actor LiveDatabase {
    enum Failure: Error { case storage }

    struct BackgroundTransfer: Equatable, Sendable {
        let completed: Date
        let added: Int64
        let alreadySaved: Int64
    }
    private(set) var lastTransfer: BackgroundTransfer?

    private let folder: URL
    private var connection: OpaquePointer?
    private var pending: OpaquePointer?
    private var needsRecovery = true
    private var staged = 0
    private var stagedSensors = 0
    private let pendingName = "pending-v1.sqlite"

    init(folder: URL = LiveSession.storage().appending(path: "Live")) {
        self.folder = folder
    }

    deinit {
        sqlite3_close(connection)
        sqlite3_close(pending)
    }

    func prepareBackground() throws {
        try recover()
        if pending == nil { pending = try create(background: true) }
    }

    func closeBackground() {
        sqlite3_close(pending)
        pending = nil
    }

    func recover() throws {
        _ = try open()
    }

    private func open() throws -> OpaquePointer {
        if connection == nil { connection = try create(background: false) }
        guard let handle = connection else { throw Failure.storage }
        if needsRecovery {
            do {
                try mergePending(into: handle)
                needsRecovery = false
            } catch {
                sqlite3_close(handle)
                connection = nil
                throw Failure.storage
            }
        }
        return handle
    }

    private static let sensorColumns = """
        recording INTEGER NOT NULL,
        ordinal INTEGER NOT NULL CHECK(ordinal > 0),
        anchor INTEGER NOT NULL CHECK(anchor > 0),
        received REAL NOT NULL,
        elapsed REAL NOT NULL CHECK(elapsed >= 0),
        route INTEGER NOT NULL CHECK(route BETWEEN 3 AND 5),
        revision TEXT NOT NULL CHECK(length(revision) BETWEEN 1 AND 32),
        frame BLOB NOT NULL CHECK(length(frame) <= 8192),
        PRIMARY KEY (recording, ordinal),
        FOREIGN KEY (recording, anchor) REFERENCES receipts(recording, ordinal) ON DELETE CASCADE
        """

    private func create(background: Bool) throws -> OpaquePointer {
        var directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        var db: OpaquePointer?
        var flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW
        #if os(iOS)
        flags |= background ? SQLITE_OPEN_FILEPROTECTION_COMPLETEUNLESSOPEN : SQLITE_OPEN_FILEPROTECTION_COMPLETE
        #endif
        // Apple container paths may start at /var, a symlink. Keep NOFOLLOW on the database itself.
        guard let parent = realpath(directory.path, nil) else { throw Failure.storage }
        defer { free(parent) }
        let path = String(cString: parent) + "/" + (background ? pendingName : "receipts-v1.sqlite")
        // A staged frame can reference a heart receipt already in the protected archive.
        // Enforce its anchor on the archive connection, including during atomic recovery.
        let schema = """
            PRAGMA foreign_keys = \(background ? "OFF" : "ON");
            PRAGMA journal_mode = DELETE;
            PRAGMA synchronous = FULL;
            PRAGMA secure_delete = ON;
            CREATE TABLE IF NOT EXISTS receipts (
                recording INTEGER NOT NULL,
                ordinal INTEGER NOT NULL CHECK(ordinal > 0),
                received REAL NOT NULL,
                elapsed REAL NOT NULL CHECK(elapsed >= 0),
                bpm INTEGER NOT NULL CHECK(bpm BETWEEN 1 AND 65535),
                interrupted INTEGER NOT NULL CHECK(interrupted IN (0, 1)),
                rr BLOB CHECK(length(rr) % 2 = 0),
                PRIMARY KEY (recording, ordinal)
            ) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS by_receipt ON receipts(received);
            CREATE TABLE IF NOT EXISTS sensors (\(Self.sensorColumns)) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS by_anchor ON sensors(recording, anchor);
            """
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let handle = db,
              sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK,
              Self.ensureContactColumn(handle, database: "main") else {
            sqlite3_close(db)
            throw Failure.storage
        }
        #if os(iOS) && !targetEnvironment(simulator)
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let expected: FileProtectionType = background ? .completeUnlessOpen : .complete
        guard attributes?[.protectionKey] as? FileProtectionType == expected else {
            sqlite3_close(handle)
            throw Failure.storage
        }
        #endif
        return handle
    }

    // Older archives and pending files have no contact field. Never backfill from BPM.
    private static func ensureContactColumn(_ handle: OpaquePointer, database: String) -> Bool {
        if sqlite3_table_column_metadata(handle, database, "receipts", "contact_confirmed",
                                         nil, nil, nil, nil, nil) == SQLITE_OK { return true }
        let sql = """
            ALTER TABLE \(database).receipts ADD COLUMN contact_confirmed INTEGER NOT NULL
            DEFAULT 0 CHECK(contact_confirmed IN (0, 1))
            """
        return sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK
    }

    // Use disk-backed rollback journals on both files so a crash cannot commit just the deletion.
    private func mergePending(into handle: OpaquePointer) throws {
        let url = folder.appending(path: pendingName)
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: url.path) }
        catch CocoaError.fileReadNoSuchFile {
            guard staged == 0, stagedSensors == 0 else { throw Failure.storage }
            return
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let parent = realpath(folder.path, nil) else { throw Failure.storage }
        defer { free(parent) }
        let path = String(cString: parent) + "/" + pendingName
        try path.withCString { bytes in
            var attach: OpaquePointer?
            defer { sqlite3_finalize(attach) }
            guard sqlite3_prepare_v2(handle, "ATTACH DATABASE ? AS incoming", -1, &attach, nil) == SQLITE_OK,
                  sqlite3_bind_text(attach, 1, bytes, -1, nil) == SQLITE_OK,
                  sqlite3_step(attach) == SQLITE_DONE else { throw Failure.storage }
        }
        // First preparation can be interrupted after file creation, before the schema transaction.
        var schema: OpaquePointer?
        let empty: Bool
        do {
            defer { sqlite3_finalize(schema) }
            guard sqlite3_prepare_v2(handle, "SELECT count(*) FROM incoming.sqlite_schema", -1, &schema, nil) == SQLITE_OK,
                  sqlite3_step(schema) == SQLITE_ROW else { throw Failure.storage }
            empty = sqlite3_column_int64(schema, 0) == 0
        }
        if empty {
            guard staged == 0, stagedSensors == 0 else { throw Failure.storage }
            guard sqlite3_exec(handle, "DETACH DATABASE incoming", nil, nil, nil) == SQLITE_OK else { throw Failure.storage }
            return
        }
        for name in ["main", "incoming"] {
            var mode: OpaquePointer?
            defer { sqlite3_finalize(mode) }
            guard sqlite3_prepare_v2(handle, "PRAGMA \(name).journal_mode", -1, &mode, nil) == SQLITE_OK,
                  sqlite3_step(mode) == SQLITE_ROW, let value = sqlite3_column_text(mode, 0),
                  String(cString: value) == "delete" else { throw Failure.storage }
        }
        guard Self.ensureContactColumn(handle, database: "incoming") else { throw Failure.storage }
        let copy = """
            PRAGMA incoming.synchronous = FULL;
            PRAGMA incoming.secure_delete = ON;
            BEGIN IMMEDIATE;
            CREATE TABLE IF NOT EXISTS incoming.sensors (\(Self.sensorColumns)) WITHOUT ROWID;
            INSERT INTO main.receipts (recording, ordinal, received, elapsed, bpm, interrupted, rr, contact_confirmed)
            SELECT p.recording, p.ordinal, p.received, p.elapsed, p.bpm, p.interrupted, p.rr, p.contact_confirmed
            FROM incoming.receipts AS p
            WHERE NOT EXISTS (
                SELECT 1 FROM main.receipts AS a
                WHERE a.recording = p.recording AND a.ordinal = p.ordinal
            );
            """
        let broken = """
            SELECT 1 FROM incoming.receipts AS p
            LEFT JOIN main.receipts AS a ON a.recording = p.recording AND a.ordinal = p.ordinal
            LEFT JOIN main.receipts AS prev ON prev.recording = p.recording AND prev.ordinal = p.ordinal - 1
            WHERE a.ordinal IS NULL OR a.received IS NOT p.received OR a.elapsed IS NOT p.elapsed
               OR a.bpm IS NOT p.bpm OR a.interrupted IS NOT p.interrupted OR a.rr IS NOT p.rr
               OR a.contact_confirmed IS NOT p.contact_confirmed
               OR (p.ordinal = 1 AND p.elapsed != 0)
               OR (p.ordinal > 1 AND (prev.ordinal IS NULL OR p.elapsed <= prev.elapsed))
            LIMIT 1
            """
        guard sqlite3_exec(handle, copy, nil, nil, nil) == SQLITE_OK else { throw Failure.storage }
        let added = sqlite3_changes64(handle)
        let total: Int64
        do {
            var count: OpaquePointer?
            defer { sqlite3_finalize(count) }
            guard sqlite3_prepare_v2(handle, "SELECT count(*) FROM incoming.receipts", -1, &count, nil) == SQLITE_OK,
                  sqlite3_step(count) == SQLITE_ROW else { throw Failure.storage }
            total = sqlite3_column_int64(count, 0)
            guard (staged == 0 || total == staged), added <= total else { throw Failure.storage }
        }
        var check: OpaquePointer?
        do {
            defer { sqlite3_finalize(check) }
            guard sqlite3_prepare_v2(handle, broken, -1, &check, nil) == SQLITE_OK,
                  sqlite3_step(check) == SQLITE_DONE else { throw Failure.storage }
        }
        try mergeSensors(into: handle)
        guard sqlite3_exec(handle, "DELETE FROM incoming.receipts", nil, nil, nil) == SQLITE_OK,
              sqlite3_changes64(handle) == total,
              sqlite3_exec(handle, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw Failure.storage }
        // On relaunch the in-memory staged count is zero. Report only committed rows.
        staged = 0
        stagedSensors = 0
        if total > 0 {
            lastTransfer = BackgroundTransfer(completed: .now, added: added, alreadySaved: total - added)
        }
        guard sqlite3_exec(handle, "DETACH DATABASE incoming", nil, nil, nil) == SQLITE_OK else { throw Failure.storage }
    }

    private func mergeSensors(into handle: OpaquePointer) throws {
        let copy = """
            INSERT INTO main.sensors SELECT * FROM incoming.sensors WHERE true
            ON CONFLICT(recording, ordinal) DO NOTHING
            """
        let check = """
            SELECT COUNT(*), COUNT(*) FILTER (
                WHERE a.ordinal IS NULL OR a.frame IS NOT p.frame OR a.revision IS NOT p.revision
                   OR a.anchor IS NOT p.anchor OR a.received IS NOT p.received
                   OR a.elapsed IS NOT p.elapsed OR a.route IS NOT p.route
                   OR h.ordinal IS NULL OR h.elapsed > p.elapsed
                   OR (p.ordinal > 1 AND (prev.ordinal IS NULL OR p.elapsed < prev.elapsed OR p.anchor < prev.anchor))
            )
            FROM incoming.sensors AS p
            LEFT JOIN main.sensors AS a USING (recording, ordinal)
            LEFT JOIN main.receipts AS h ON h.recording = p.recording AND h.ordinal = p.anchor
            LEFT JOIN main.sensors AS prev ON prev.recording = p.recording AND prev.ordinal = p.ordinal - 1
            """
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_exec(handle, copy, nil, nil, nil) == SQLITE_OK,
              sqlite3_prepare_v2(handle, check, -1, &query, nil) == SQLITE_OK,
              sqlite3_step(query) == SQLITE_ROW,
              sqlite3_column_int64(query, 1) == 0 else { throw Failure.storage }
        let count = sqlite3_column_int64(query, 0)
        guard stagedSensors == 0 || stagedSensors == count,
              sqlite3_step(query) == SQLITE_DONE,
              sqlite3_exec(handle, "DELETE FROM incoming.sensors", nil, nil, nil) == SQLITE_OK,
              sqlite3_changes64(handle) == count else { throw Failure.storage }
    }

    private func statement<T>(_ sql: String, background: Bool = false,
                              _ action: (OpaquePointer) throws -> T) throws -> T {
        let handle: OpaquePointer
        if background {
            guard let pending else { throw Failure.storage }
            if let connection { sqlite3_close(connection); self.connection = nil }
            handle = pending
            needsRecovery = true
        } else {
            handle = try open()
        }
        var query: OpaquePointer?
        do {
            guard sqlite3_prepare_v2(handle, sql, -1, &query, nil) == SQLITE_OK,
                  let query else { throw Failure.storage }
            defer { sqlite3_finalize(query) }
            return try action(query)
        } catch {
            sqlite3_close(handle)
            if background { pending = nil } else { connection = nil }
            throw error
        }
    }

    func insert(_ receipt: PhoneReceipt, background: Bool = false) throws {
        guard receipt.received.timeIntervalSince1970.isFinite, receipt.elapsed.isFinite,
              let size = Int32(exactly: receipt.rrBytes.count) else { throw Failure.storage }
        try receipt.rrBytes.withUnsafeBytes { bytes in
            // SQLite borrows the bytes only until this statement is finalized.
            let sql = """
                INSERT INTO receipts (recording, ordinal, received, elapsed, bpm, interrupted, rr, contact_confirmed)
                VALUES (?,?,?,?,?,?,?,?)
                """
            try statement(sql, background: background) { query in
                guard sqlite3_bind_int64(query, 1, receipt.recording) == SQLITE_OK,
                      sqlite3_bind_int64(query, 2, receipt.id) == SQLITE_OK,
                      sqlite3_bind_double(query, 3, receipt.received.timeIntervalSince1970) == SQLITE_OK,
                      sqlite3_bind_double(query, 4, receipt.elapsed) == SQLITE_OK,
                      sqlite3_bind_int64(query, 5, Int64(receipt.bpm)) == SQLITE_OK,
                      sqlite3_bind_int(query, 6, receipt.startsSegment ? 1 : 0) == SQLITE_OK,
                      sqlite3_bind_blob(query, 7, bytes.baseAddress, size, nil) == SQLITE_OK,
                      sqlite3_bind_int(query, 8, receipt.contactConfirmed ? 1 : 0) == SQLITE_OK,
                      sqlite3_step(query) == SQLITE_DONE,
                      sqlite3_changes64(sqlite3_db_handle(query)) == 1 else { throw Failure.storage }
            }
        }
        if background { staged += 1 }
    }

    func insert(_ sensor: SensorReceipt, background: Bool = false) throws {
        guard sensor.valid else { throw Failure.storage }
        try sensor.revision.withCString { revision in
            try sensor.frame.withUnsafeBytes { bytes in
                try statement("INSERT INTO sensors VALUES (?,?,?,?,?,?,?,?)", background: background) { query in
                    guard sqlite3_bind_int64(query, 1, sensor.recording) == SQLITE_OK,
                          sqlite3_bind_int64(query, 2, sensor.id) == SQLITE_OK,
                          sqlite3_bind_int64(query, 3, sensor.anchor) == SQLITE_OK,
                          sqlite3_bind_double(query, 4, sensor.received.timeIntervalSince1970) == SQLITE_OK,
                          sqlite3_bind_double(query, 5, sensor.elapsed) == SQLITE_OK,
                          sqlite3_bind_int(query, 6, Int32(sensor.route)) == SQLITE_OK,
                          sqlite3_bind_text(query, 7, revision, -1, nil) == SQLITE_OK,
                          (bytes.isEmpty ? sqlite3_bind_zeroblob(query, 8, 0) :
                            sqlite3_bind_blob(query, 8, bytes.baseAddress, Int32(bytes.count), nil)) == SQLITE_OK,
                          sqlite3_step(query) == SQLITE_DONE,
                          sqlite3_changes64(sqlite3_db_handle(query)) == 1 else { throw Failure.storage }
                }
            }
        }
        if background { stagedSensors += 1 }
    }

    func recentSensors(in recording: Int64, limit: Int = 240) throws -> [SensorReceipt] {
        try sensorPage(in: recording, after: nil, limit: limit)
    }

    func sensors(in recording: Int64, after ordinal: Int64, limit: Int = 240) throws -> [SensorReceipt] {
        try sensorPage(in: recording, after: ordinal, limit: limit)
    }

    private func sensorPage(in recording: Int64, after ordinal: Int64?, limit: Int) throws -> [SensorReceipt] {
        guard (1...512).contains(limit), (ordinal ?? 0) >= 0 else { throw Failure.storage }
        let sql = """
            SELECT ordinal, anchor, received, elapsed, route, revision, frame, recording
            FROM sensors WHERE recording = ? AND ordinal > ?
            ORDER BY ordinal \(ordinal == nil ? "DESC" : "ASC") LIMIT ?
            """
        return try statement(sql) { query in
            guard sqlite3_bind_int64(query, 1, recording) == SQLITE_OK,
                  sqlite3_bind_int64(query, 2, ordinal ?? 0) == SQLITE_OK,
                  sqlite3_bind_int(query, 3, Int32(limit)) == SQLITE_OK else { throw Failure.storage }
            var rows = [SensorReceipt]()
            try sensorRows(query) { rows.append($0) }
            return ordinal == nil ? rows.reversed() : rows
        }
    }

    // Group candidate stored frames by the raw sequence and seconds, never rounded wall time.
    // Swift revalidates each frame before comparing bodies. No changes to the archive.
    func forEachReplayCandidate(in interval: DateInterval, _ consume: (SensorReceipt) -> Void) throws {
        guard interval.start > .distantPast, interval.end < .distantFuture,
              interval.duration <= 26 * 3600 else { throw Failure.storage }
        let sql = """
            WITH candidates AS (
                SELECT recording, ordinal, count(*) OVER (
                    PARTITION BY recording, route, revision, substr(frame,10,1), substr(frame,12,8)
                ) AS copies
                FROM sensors
                WHERE received >= ? AND received < ? AND substr(frame,9,1) = X'2F'
            )
            SELECT s.ordinal, s.anchor, s.received, s.elapsed, s.route, s.revision, s.frame, s.recording
            FROM candidates c JOIN sensors s USING (recording, ordinal)
            WHERE c.copies > 1
            ORDER BY s.recording, s.route, s.revision, substr(s.frame,10,1), substr(s.frame,12,8), s.ordinal
            """
        try statement(sql) { query in
            guard sqlite3_bind_double(query, 1, interval.start.timeIntervalSince1970) == SQLITE_OK,
                  sqlite3_bind_double(query, 2, interval.end.timeIntervalSince1970) == SQLITE_OK
            else { throw Failure.storage }
            try sensorRows(query, consume)
        }
    }

    // Filter by envelope shape only. The replay decoder checks revision and CRCs.
    // Stored summaries can arrive long after their source day. Only nominate END
    // markers here. The caller still validates the entire bounded transfer.
    func sourceTransfers(in interval: DateInterval, optical: Bool = false) throws -> [(recording: Int64, end: Int64)] {
        guard let first = UInt32(exactly: interval.start.timeIntervalSince1970),
              let last = UInt32(exactly: interval.end.timeIntervalSince1970.rounded(.down)),
              first <= last, interval.duration <= 26 * 3600 else { return [] }
        let sql = """
            SELECT e.recording, e.ordinal FROM sensors e
            WHERE length(e.frame) = 36 AND substr(e.frame,9,1) = X'31' AND substr(e.frame,11,1) = X'02'
              AND EXISTS (
                SELECT 1 FROM sensors r WHERE r.recording = e.recording
                  AND r.ordinal BETWEEN e.ordinal - 4096 AND e.ordinal - 1
                  AND substr(r.frame,9,2) = CASE ?3 WHEN 1 THEN X'2F14' ELSE X'2F12' END
                  AND (hex(substr(r.frame,19,1)) || hex(substr(r.frame,18,1)) ||
                       hex(substr(r.frame,17,1)) || hex(substr(r.frame,16,1)))
                        BETWEEN printf('%08X', ?1) AND printf('%08X', ?2)
              )
            """
        return try statement(sql) { query in
            guard sqlite3_bind_int64(query, 1, Int64(first)) == SQLITE_OK,
                  sqlite3_bind_int(query, 3, optical ? 1 : 0) == SQLITE_OK,
                  sqlite3_bind_int64(query, 2, Int64(last)) == SQLITE_OK else { throw Failure.storage }
            var ends = [(Int64, Int64)]()
            while true {
                try Task.checkCancellation()
                let result = sqlite3_step(query)
                if result == SQLITE_DONE { return ends }
                guard result == SQLITE_ROW else { throw Failure.storage }
                ends.append((sqlite3_column_int64(query, 0), sqlite3_column_int64(query, 1)))
            }
        }
    }

    // An unfinished transfer must take precedence over an earlier successful one.
    func latestHistoryMarker() throws -> SensorReceipt? {
        let sql = """
            SELECT ordinal, anchor, received, elapsed, route, revision, frame, recording
            FROM sensors WHERE substr(frame,9,1) = X'31' AND
                ((length(frame) = 52 AND substr(frame,11,1) = X'01') OR
                 (length(frame) = 36 AND substr(frame,11,1) = X'02'))
            ORDER BY received DESC, recording DESC, ordinal DESC LIMIT 1
            """
        return try statement(sql) { query in
            var marker: SensorReceipt?
            try sensorRows(query) { marker = $0 }
            return marker
        }
    }

    func forEachHistoryEndCandidate(in recording: Int64?, _ consume: (SensorReceipt) throws -> Void) throws {
        let sql = """
            SELECT ordinal, anchor, received, elapsed, route, revision, frame, recording
            FROM sensors WHERE \(recording == nil ? "" : "recording = ? AND") length(frame) = 36
              AND substr(frame,9,1) = X'31' AND substr(frame,11,1) = X'02'
            ORDER BY recording, ordinal
            """
        try statement(sql) { query in
            if let recording, sqlite3_bind_int64(query, 1, recording) != SQLITE_OK { throw Failure.storage }
            try sensorRows(query, consume)
        }
    }

    // The selected page or time range can begin inside an earlier transfer.
    func precedingHistoryMarker(for row: SensorReceipt) throws -> SensorReceipt? {
        let sql = """
            SELECT ordinal, anchor, received, elapsed, route, revision, frame, recording
            FROM sensors WHERE recording = ? AND ordinal < ? AND route = ?
              AND substr(frame,9,1) = X'31'
            ORDER BY ordinal DESC LIMIT 1
            """
        return try statement(sql) { query in
            guard sqlite3_bind_int64(query, 1, row.recording) == SQLITE_OK,
                  sqlite3_bind_int64(query, 2, row.id) == SQLITE_OK,
                  sqlite3_bind_int(query, 3, Int32(row.route)) == SQLITE_OK else { throw Failure.storage }
            var marker: SensorReceipt?
            try sensorRows(query) { marker = $0 }
            return marker
        }
    }

    // Phone receipt time only. Stream one row at a time even for a long recording.
    func forEachSensor(in interval: DateInterval, stepsOnly: Bool = false,
                       _ consume: (SensorReceipt, HeartReceipt?, HeartReceipt?) throws -> Void) throws {
        guard interval.start > .distantPast, interval.end < .distantFuture,
              interval.duration <= 26 * 3600 else { throw Failure.storage }
        let sql = """
            SELECT s.ordinal, s.anchor, s.received, s.elapsed, s.route, s.revision, s.frame, s.recording,
                   h.received, h.elapsed, h.bpm, h.interrupted, h.contact_confirmed, h.rr,
                   n.received, n.elapsed, n.bpm, n.interrupted, n.contact_confirmed, n.rr
            FROM sensors s LEFT JOIN receipts h ON h.recording = s.recording AND h.ordinal = s.anchor
            LEFT JOIN receipts n ON n.recording = h.recording AND n.ordinal = h.ordinal + 1
                AND substr(s.frame, 9, 2) = X'2802'
            WHERE s.received >= ? AND s.received < ?
                \(stepsOnly ? "AND substr(s.frame, 9, 2) = X'2901'" : "")
            ORDER BY s.recording, s.ordinal
            """
        return try statement(sql) { query in
            guard sqlite3_bind_double(query, 1, interval.start.timeIntervalSince1970) == SQLITE_OK,
                  sqlite3_bind_double(query, 2, interval.end.timeIntervalSince1970) == SQLITE_OK
            else { throw Failure.storage }
            try sensorRows(query) { sensor in
                let compact = sensor.frame.count == 32 && sensor.frame[8] == 40 && sensor.frame[9] == 2
                func heart(_ column: Int32, id: Int64) -> HeartReceipt? {
                    guard sqlite3_column_type(query, column) != SQLITE_NULL else { return nil }
                    return HeartReceipt(id: id,
                        received: Date(timeIntervalSince1970: sqlite3_column_double(query, column)),
                        bpm: Int(sqlite3_column_int64(query, column + 2)),
                        startsSegment: sqlite3_column_int(query, column + 3) != 0,
                        elapsed: sqlite3_column_double(query, column + 1),
                        contactConfirmed: sqlite3_column_int64(query, column + 4) == 1,
                        intervalBytes: compact ? try? Self.intervalBytes(query, column + 5) : nil)
                }
                let next = compact && sensor.anchor < Int64.max ? heart(14, id: sensor.anchor + 1) : nil
                try consume(sensor, heart(8, id: sensor.anchor), next)
            }
        }
    }

    // The anchors bound an indexed scan. Only monotonic times inside the optical span count.
    func addQuietIntervals(recording: Int64, anchors: ClosedRange<Int64>, elapsed: ClosedRange<Double>,
                           in interval: DateInterval, to result: inout QuietIntervals) throws {
        let sql = """
            SELECT ordinal, elapsed, interrupted, rr, received FROM receipts
            WHERE recording = ? AND ordinal BETWEEN ? AND ? ORDER BY ordinal
            """
        try statement(sql) { query in
            guard sqlite3_bind_int64(query, 1, recording) == SQLITE_OK,
                  sqlite3_bind_int64(query, 2, anchors.lowerBound) == SQLITE_OK,
                  sqlite3_bind_int64(query, 3, anchors.upperBound) == SQLITE_OK else { throw Failure.storage }
            defer { result.endSpan() }
            while true {
                let step = sqlite3_step(query)
                if step == SQLITE_DONE { return }
                guard step == SQLITE_ROW else { throw Failure.storage }
                let time = sqlite3_column_double(query, 1)
                let received = sqlite3_column_double(query, 4)
                guard received >= interval.start.timeIntervalSince1970, received < interval.end.timeIntervalSince1970,
                      elapsed.contains(time), sqlite3_column_type(query, 3) == SQLITE_BLOB,
                      sqlite3_column_bytes(query, 3) <= 512 else { result.endSpan(); continue }
                result.receive(id: sqlite3_column_int64(query, 0), elapsed: time,
                               interrupted: sqlite3_column_int(query, 2) != 0, bytes: try Self.intervalBytes(query, 3))
            }
        }
    }

    private func sensorRows(_ query: OpaquePointer, _ consume: (SensorReceipt) throws -> Void) throws {
        while true {
            let step = sqlite3_step(query)
            if step == SQLITE_DONE { return }
            guard step == SQLITE_ROW, let route = UInt8(exactly: sqlite3_column_int64(query, 4)),
                  let text = sqlite3_column_text(query, 5), sqlite3_column_bytes(query, 5) <= 32,
                  sqlite3_column_type(query, 6) == SQLITE_BLOB else { throw Failure.storage }
            let revision = String(cString: text)
            let size = Int(sqlite3_column_bytes(query, 6))
            guard revision.utf8.count == sqlite3_column_bytes(query, 5), size <= 8192 else { throw Failure.storage }
            let bytes = sqlite3_column_blob(query, 6).map { Data(bytes: $0, count: size) } ?? Data()
            let receipt = SensorReceipt(recording: sqlite3_column_int64(query, 7), id: sqlite3_column_int64(query, 0),
                                        anchor: sqlite3_column_int64(query, 1),
                                        received: Date(timeIntervalSince1970: sqlite3_column_double(query, 2)),
                                        elapsed: sqlite3_column_double(query, 3), route: route,
                                        revision: revision, frame: bytes)
            guard receipt.valid, bytes.count == size else { throw Failure.storage }
            try consume(receipt)
        }
    }

    fileprivate func hasReceipt(from start: Date, until end: Date) throws -> Bool {
        try statement("SELECT 1 FROM receipts WHERE received >= ? AND received < ? LIMIT 1") { query in
            guard sqlite3_bind_double(query, 1, start.timeIntervalSince1970) == SQLITE_OK,
                  sqlite3_bind_double(query, 2, end.timeIntervalSince1970) == SQLITE_OK else { throw Failure.storage }
            switch sqlite3_step(query) {
            case SQLITE_ROW: return true
            case SQLITE_DONE: return false
            default: throw Failure.storage
            }
        }
    }

    // Seek once per recorded local day. Long gaps and one-second readings cost no extra scans.
    func recordedDays(before cutoff: Date, calendar: Calendar = .current) throws -> Set<Date> {
        try statement("SELECT received FROM receipts WHERE received >= ? AND received < ? ORDER BY received LIMIT 1") { query in
            var days = Set<Date>()
            var start = Date.distantPast
            while start < cutoff {
                try Task.checkCancellation()
                guard sqlite3_reset(query) == SQLITE_OK,
                      sqlite3_bind_double(query, 1, start.timeIntervalSince1970) == SQLITE_OK,
                      sqlite3_bind_double(query, 2, cutoff.timeIntervalSince1970) == SQLITE_OK else { throw Failure.storage }
                switch sqlite3_step(query) {
                case SQLITE_DONE: return days
                case SQLITE_ROW:
                    let date = Date(timeIntervalSince1970: sqlite3_column_double(query, 0))
                    guard let day = calendar.dateInterval(of: .day, for: date), day.end > start else { throw Failure.storage }
                    days.insert(day.start)
                    start = day.end
                default: throw Failure.storage
                }
            }
            return days
        }
    }

    // Re-read only the selected quarter. Never turn missing receipts into zeroes.
    func coachEvidence(in window: DateInterval) throws -> (mean: Double, beats: Int, breaks: Int)? {
        guard window.duration > 0, window.duration <= RateWindow.quarterHour else { throw Failure.storage }
        let sql = """
            SELECT AVG(bpm), SUM(length(rr)/2), SUM(interrupted)
            FROM receipts WHERE received >= ? AND received < ?
            """
        return try statement(sql) { query in
            guard sqlite3_bind_double(query, 1, window.start.timeIntervalSince1970) == SQLITE_OK,
                  sqlite3_bind_double(query, 2, window.end.timeIntervalSince1970) == SQLITE_OK,
                  sqlite3_step(query) == SQLITE_ROW else { throw Failure.storage }
            guard sqlite3_column_type(query, 0) != SQLITE_NULL else { return nil }
            return (sqlite3_column_double(query, 0), Int(sqlite3_column_int64(query, 1)), Int(sqlite3_column_int64(query, 2)))
        }
    }

    func dailyRates(in day: DateInterval) throws -> [RateWindow] {
        guard day.start > .distantPast, day.end < .distantFuture, day.duration <= 26 * 3600 else {
            throw Failure.storage
        }
        let sql = """
            SELECT CAST((received - ?1) / ?3 AS INTEGER) AS slot, MIN(bpm), MAX(bpm), COUNT(*)
            FROM receipts WHERE received >= ?1 AND received < ?2
            GROUP BY slot ORDER BY slot
            """
        return try statement(sql) { query in
            guard sqlite3_bind_double(query, 1, day.start.timeIntervalSince1970) == SQLITE_OK,
                  sqlite3_bind_double(query, 2, day.end.timeIntervalSince1970) == SQLITE_OK,
                  sqlite3_bind_double(query, 3, RateWindow.quarterHour) == SQLITE_OK else {
                throw Failure.storage
            }
            var windows: [RateWindow] = []
            while true {
                let result = sqlite3_step(query)
                if result == SQLITE_DONE { return windows }
                guard result == SQLITE_ROW else { throw Failure.storage }
                let offset = Double(sqlite3_column_int64(query, 0)) * RateWindow.quarterHour
                let low = Int(sqlite3_column_int64(query, 1))
                let high = Int(sqlite3_column_int64(query, 2))
                guard offset >= 0, offset < day.duration, low > 0, high >= low, high <= 65535 else {
                    throw Failure.storage
                }
                windows.append(RateWindow(start: day.start.addingTimeInterval(offset), low: low, high: high,
                                          count: Int(sqlite3_column_int64(query, 3))))
            }
        }
    }

    enum RunError: Error { case bounds, inconsistent, sourceChanged, separate }

    func correctedRun(_ original: RunRecord, start: Date, end: Date) throws -> RunRecord? {
        guard original.canEditTimes, let current = original.snapshot else { throw RunError.sourceChanged }
        let first = original.revisions?.first ?? current
        let zones = first.effort.zones
        // A deleted or changed recording must not silently erase part of a saved summary.
        guard let prior = try recordedRun(start: current.start, end: current.end, zones: zones),
              prior.snapshot == current
        else { throw RunError.sourceChanged }
        if start == current.start && end == current.end { return prior.labeled(original.sport) }
        // Keep a measured stretch in common even after multiple successive adjustments.
        let sharedStart = max(start, first.start, current.start)
        let sharedEnd = min(end, first.end, current.end)
        guard sharedEnd.timeIntervalSince(sharedStart) >= 1 else { throw RunError.separate }
        let result = try recordedRun(start: start, end: end, zones: zones)
        if let previous = original.revisions?.last(where: { $0.start == start && $0.end == end }),
           result?.snapshot != previous { throw RunError.sourceChanged }
        if start != sharedStart || end != sharedEnd {
            guard try recordedRun(start: sharedStart, end: sharedEnd, zones: nil) != nil else { throw RunError.separate }
        }
        return result?.labeled(original.sport)
    }

    // Only pairs wholly inside the user's interval count, as with starting and stopping a timer.
    func recordedRun(start: Date, end: Date, zones: HeartZones?,
                     onPoint: ((Date, Int, TimeInterval) throws -> Void)? = nil) throws -> RunRecord? {
        let duration = end.timeIntervalSince(start)
        guard start > .distantPast, end <= .now, (1...26 * 3600).contains(duration) else {
            throw RunError.bounds
        }
        let sql = """
            SELECT p.recording, p.ordinal, p.received, p.elapsed, p.bpm, p.interrupted, a.received,
                   b.received, b.elapsed, b.bpm, c.received, c.elapsed, c.bpm
            FROM receipts p LEFT JOIN receipts a ON a.recording = p.recording AND a.ordinal = 1
            LEFT JOIN receipts b ON b.recording = p.recording AND b.ordinal = p.ordinal - 1
            LEFT JOIN receipts c ON c.recording = p.recording AND c.ordinal = p.ordinal + 1
                AND (c.received < ?1 OR c.received >= ?2)
            WHERE p.received >= ?1 AND p.received < ?2 ORDER BY p.received
            """
        return try statement(sql) { query in
            guard sqlite3_bind_double(query, 1, start.timeIntervalSince1970) == SQLITE_OK,
                  sqlite3_bind_double(query, 2, end.timeIntervalSince1970) == SQLITE_OK else {
                throw Failure.storage
            }
            var effort = RunEffort(zones: zones.flatMap { $0.effective <= start ? $0 : nil })
            var sources: [Int64] = []
            var previous: WindowCoverage.Point?
            var ordinal: Int64 = 0
            func sample(_ column: Int32) throws -> WindowCoverage.Point {
                guard sqlite3_column_type(query, column) == SQLITE_FLOAT,
                      sqlite3_column_type(query, column + 1) == SQLITE_FLOAT,
                      sqlite3_column_type(query, column + 2) == SQLITE_INTEGER else { throw RunError.inconsistent }
                return WindowCoverage.Point(received: Date(timeIntervalSince1970: sqlite3_column_double(query, column)),
                                            elapsed: sqlite3_column_double(query, column + 1), hasRR: false,
                                            bpm: Int(sqlite3_column_int64(query, column + 2)))
            }
            while true {
                try Task.checkCancellation()
                let result = sqlite3_step(query)
                if result == SQLITE_DONE { break }
                guard result == SQLITE_ROW else { throw Failure.storage }
                let id = sqlite3_column_int64(query, 0)
                let index = sqlite3_column_int64(query, 1)
                let point = try sample(2)
                let origin = Date(timeIntervalSince1970: sqlite3_column_double(query, 6))
                guard id > 0, index > 0, sqlite3_column_type(query, 0) == SQLITE_INTEGER,
                      sqlite3_column_type(query, 1) == SQLITE_INTEGER,
                      sqlite3_column_type(query, 5) == SQLITE_INTEGER,
                      sqlite3_column_type(query, 6) == SQLITE_FLOAT,
                      point.matches(origin: origin), (index == 1) == (point.elapsed == 0) else {
                    throw RunError.inconsistent
                }
                // A reversed clock can put an adjacent receipt outside the selected time range.
                if previous == nil && index > 1 {
                    let before = try sample(7)
                    guard before.received < start, before.matches(origin: origin), point.follows(before)
                    else { throw RunError.inconsistent }
                }
                if sqlite3_column_type(query, 10) != SQLITE_NULL {
                    let after = try sample(10)
                    guard after.matches(origin: origin), after.follows(point) else { throw RunError.inconsistent }
                }
                var split = sqlite3_column_int(query, 5) != 0
                if let previous, sources.last == id {
                    guard index - 1 == ordinal, point.follows(previous) else { throw RunError.inconsistent }
                    split = split || point.elapsed - previous.elapsed > LiveSession.maximumCoverageGap
                } else {
                    // Any later recording must begin here. Interleaved runs have ambiguous timing.
                    if let previous, index != 1 || point.received <= previous.received { throw RunError.inconsistent }
                    sources.append(id)
                    split = true
                }
                // Match the SQLite bounds' precision so the first included reading cannot round below zero.
                let elapsed = point.received.timeIntervalSince1970 - start.timeIntervalSince1970
                let prior = effort.tracked
                effort.receive(bpm: point.bpm, elapsed: elapsed, startsSegment: split)
                try onPoint?(point.received, point.bpm, effort.tracked - prior)
                previous = point
                ordinal = index
            }
            guard effort.tracked > 0 else { return nil }
            let run = RunRecord(start: start, end: end, seconds: duration, source: .recording,
                                effort: effort, recordingIDs: sources)
            guard run.valid else { throw RunError.inconsistent }
            return run
        }
    }

    func recordings() throws -> [Recording] {
        let sql = """
            SELECT recording, MAX(CASE WHEN ordinal = 1 THEN received END) AS start,
                   MAX(elapsed), COUNT(*), MIN(bpm), MAX(bpm), SUM(interrupted),
                   COUNT(CASE WHEN length(rr) > 0 THEN 1 END)
            FROM receipts GROUP BY recording ORDER BY start DESC
            """
        return try statement(sql) { query in
            var results: [Recording] = []
            while true {
                let result = sqlite3_step(query)
                if result == SQLITE_DONE { return results }
                guard result == SQLITE_ROW, sqlite3_column_type(query, 1) != SQLITE_NULL else {
                    throw Failure.storage
                }
                func number(_ column: Int32) -> Int { Int(sqlite3_column_int64(query, column)) }
                results.append(Recording(id: sqlite3_column_int64(query, 0),
                                         start: Date(timeIntervalSince1970: sqlite3_column_double(query, 1)),
                                         elapsed: sqlite3_column_double(query, 2), count: number(3),
                                         low: number(4), high: number(5), breaks: number(6), withRR: number(7)))
            }
        }
    }

    func recent(in recording: Int64) throws -> [PhoneReceipt] {
        let sql = """
            SELECT ordinal, received, elapsed, bpm, interrupted, rr, contact_confirmed
            FROM receipts WHERE recording = ? ORDER BY ordinal DESC LIMIT 100
            """
        return try statement(sql) { query in
            guard sqlite3_bind_int64(query, 1, recording) == SQLITE_OK else { throw Failure.storage }
            var results: [PhoneReceipt] = []
            while true {
                let result = sqlite3_step(query)
                if result == SQLITE_DONE { return results }
                guard result == SQLITE_ROW else { throw Failure.storage }
                let size = Int(sqlite3_column_bytes(query, 5))
                let bytes = sqlite3_column_blob(query, 5).map { Data(bytes: $0, count: size) } ?? Data()
                guard bytes.count == size else { throw Failure.storage }
                results.append(PhoneReceipt(recording: recording, id: sqlite3_column_int64(query, 0),
                                            received: Date(timeIntervalSince1970: sqlite3_column_double(query, 1)),
                                            elapsed: sqlite3_column_double(query, 2), bpm: Int(sqlite3_column_int(query, 3)),
                                            startsSegment: sqlite3_column_int(query, 4) == 1, rrBytes: bytes,
                                            contactConfirmed: sqlite3_column_int64(query, 6) == 1))
            }
        }
    }

    private static func intervalBytes(_ query: OpaquePointer, _ column: Int32) throws -> Data {
        let size = Int(sqlite3_column_bytes(query, column))
        guard size <= 512 else { throw Failure.storage }
        let bytes = sqlite3_column_blob(query, column).map { Data(bytes: $0, count: size) } ?? Data()
        guard bytes.count == size else { throw Failure.storage }
        return bytes
    }

    /// An unreadable optional field must not hide independently valid HR coverage.
    /// The fallback omits quarter details, so interval-field coverage stays unavailable.
    func overnightCoverage(in window: DateInterval) throws -> WindowCoverage.Summary? {
        do { return try windowCoverage(in: window) }
        catch {
            try Task.checkCancellation()
            return try windowCoverage(in: window, includeIntervals: false)
        }
    }

    func windowCoverage(in window: DateInterval, zones: HeartZones? = nil,
                        includeIntervals: Bool = true, reviewRises: Bool = false,
                        maximum: Int? = nil, storedPairs: [WindowCoverage.StoredPair] = []) throws -> WindowCoverage.Summary? {
        var coverage = WindowCoverage(window: window, zones: zones, quarterHours: includeIntervals,
                                      reviewRises: reviewRises, maximum: maximum)
        guard coverage.result != nil else { return nil }
        // Scan the receipt index, including the pair crossing either boundary.
        let sql = """
            SELECT p.received, p.elapsed, p.rr, c.received, c.elapsed, c.rr, c.interrupted,
                   a.received, b.received, b.elapsed, p.bpm, c.bpm, b.bpm, p.recording,
                   p.contact_confirmed, c.contact_confirmed, p.ordinal
            FROM receipts p LEFT JOIN receipts c ON c.recording=p.recording AND c.ordinal=p.ordinal+1
            LEFT JOIN receipts a ON a.recording=p.recording AND a.ordinal=1
            LEFT JOIN receipts b ON b.recording=p.recording AND b.ordinal=p.ordinal-1
                AND (b.received < ?1 OR b.received >= ?2)
            WHERE p.received >= ?1 AND p.received < ?2 AND (c.received > ?3 OR p.received >= ?3)
            ORDER BY p.received, p.recording, p.ordinal
            """
        return try statement(sql) { query in
            let start = window.start.timeIntervalSince1970
            guard sqlite3_bind_double(query, 1, start - LiveSession.maximumCoverageGap) == SQLITE_OK,
                  sqlite3_bind_double(query, 2, window.end.timeIntervalSince1970) == SQLITE_OK,
                  sqlite3_bind_double(query, 3, start) == SQLITE_OK else { throw Failure.storage }
            func point(_ column: Int32) throws -> WindowCoverage.Point {
                let bytes = includeIntervals ? try Self.intervalBytes(query, column + 2) : Data()
                let hasRR = !bytes.isEmpty && IntervalQuality.tickSum(bytes) != nil
                let contact = sqlite3_column_int64(query, column == 0 ? 14 : 15) == 1
                return .init(received: Date(timeIntervalSince1970: sqlite3_column_double(query, column)),
                             elapsed: sqlite3_column_double(query, column + 1), hasRR: hasRR,
                             bpm: Int(sqlite3_column_int64(query, column == 0 ? 10 : 11)),
                             intervalBytes: hasRR ? bytes : nil, contactConfirmed: contact)
            }
            var index = 0
            func addHistory(through cutoff: Date) {
                while index < storedPairs.count, storedPairs[index].start.addingTimeInterval(1) <= cutoff {
                    coverage.addStored(storedPairs[index])
                    index += 1
                }
            }
            var previous: (recording: Int64, received: Date)?
            while true {
                try Task.checkCancellation()
                let result = sqlite3_step(query)
                if result == SQLITE_DONE {
                    addHistory(through: window.end)
                    return coverage.result
                }
                guard result == SQLITE_ROW else { throw Failure.storage }
                guard sqlite3_column_type(query, 7) != SQLITE_NULL else { return nil }
                let origin = Date(timeIntervalSince1970: sqlite3_column_double(query, 7))
                let first = try point(0)
                let recording = sqlite3_column_int64(query, 13)
                // A repeated timestamp across a missing ordinal can make two disjoint pairs touch.
                if previous?.recording == recording && previous?.received == first.received { return nil }
                previous = (recording, first.received)
                guard first.matches(origin: origin) else { return nil }
                // A jump can put an in-window receipt's predecessor outside the index scan.
                if sqlite3_column_type(query, 8) != SQLITE_NULL {
                    let earlier = WindowCoverage.Point(received: Date(timeIntervalSince1970: sqlite3_column_double(query, 8)),
                                                       elapsed: sqlite3_column_double(query, 9), hasRR: false,
                                                       bpm: Int(sqlite3_column_int64(query, 12)))
                    guard earlier.matches(origin: origin), first.follows(earlier) else { return nil }
                }
                guard sqlite3_column_type(query, 3) != SQLITE_NULL else {
                    coverage.endSegment(at: first.received, bpm: first.bpm, recording: recording)
                    continue
                }
                addHistory(through: first.received)
                try coverage.add(from: first, to: point(3), sessionStart: origin,
                                 startsSegment: sqlite3_column_int(query, 6) == 1,
                                 recording: recording, previousID: sqlite3_column_int64(query, 16))
            }
        }
    }

    // Keep interval fields out of the export path. Return only local quality counts.
    func intervalQuality(for recording: Recording) throws -> IntervalQuality {
        let sql = "SELECT ordinal, elapsed, interrupted, rr, received FROM receipts WHERE recording = ? ORDER BY ordinal"
        return try statement(sql) { query in
            guard sqlite3_bind_int64(query, 1, recording.id) == SQLITE_OK else { throw Failure.storage }
            var quality = IntervalQuality()
            var previous: TimeInterval?
            while true {
                try Task.checkCancellation()
                let result = sqlite3_step(query)
                if result == SQLITE_DONE {
                    guard quality.packets == recording.count else { throw Failure.storage }
                    return quality
                }
                guard result == SQLITE_ROW, sqlite3_column_int64(query, 0) == quality.packets + 1 else {
                    throw Failure.storage
                }
                let bytes = try Self.intervalBytes(query, 3)
                let received = sqlite3_column_double(query, 4)
                let separated = previous.map { received <= $0 || received - $0 > LiveSession.maximumCoverageGap } ?? false
                quality.receive(rrBytes: bytes, elapsed: sqlite3_column_double(query, 1),
                                startsSegment: separated || sqlite3_column_int(query, 2) == 1)
                previous = received
            }
        }
    }

    func exportBatch(in recording: Int64, after ordinal: Int64) throws -> [HeartReceipt] {
        guard ordinal >= 0 else { throw Failure.storage }
        let sql = """
            SELECT ordinal, received, bpm, elapsed, interrupted, contact_confirmed FROM receipts
            WHERE recording = ? AND ordinal > ? ORDER BY ordinal ASC LIMIT 500
            """
        return try statement(sql) { query in
            guard sqlite3_bind_int64(query, 1, recording) == SQLITE_OK,
                  sqlite3_bind_int64(query, 2, ordinal) == SQLITE_OK else { throw Failure.storage }
            var rows: [HeartReceipt] = []
            while true {
                let result = sqlite3_step(query)
                if result == SQLITE_DONE {
                    guard ordinal > 0 || !rows.isEmpty else { throw Failure.storage }
                    return rows
                }
                guard result == SQLITE_ROW,
                      sqlite3_column_type(query, 0) == SQLITE_INTEGER,
                      sqlite3_column_type(query, 1) == SQLITE_FLOAT,
                      sqlite3_column_type(query, 2) == SQLITE_INTEGER,
                      sqlite3_column_type(query, 3) == SQLITE_FLOAT,
                      sqlite3_column_type(query, 4) == SQLITE_INTEGER,
                      (0...1).contains(sqlite3_column_int64(query, 4)) else { throw Failure.storage }
                let id = sqlite3_column_int64(query, 0)
                let received = Date(timeIntervalSince1970: sqlite3_column_double(query, 1))
                let bpm = sqlite3_column_int64(query, 2)
                let elapsed = sqlite3_column_double(query, 3)
                let cursor = rows.last?.id ?? ordinal
                guard id > cursor, id - cursor == 1, (1...65535).contains(bpm),
                      received > .distantPast, received < .distantFuture,
                      elapsed.isFinite, id == 1 ? elapsed == 0 : elapsed > 0 else { throw Failure.storage }
                if let previous = rows.last {
                    guard previous.received < received, previous.elapsed < elapsed else { throw Failure.storage }
                }
                rows.append(HeartReceipt(id: id, received: received, bpm: Int(bpm),
                                         startsSegment: sqlite3_column_int(query, 4) == 1, elapsed: elapsed,
                                         contactConfirmed: sqlite3_column_int64(query, 5) == 1))
            }
        }
    }

    func delete(_ recording: Int64) throws {
        try statement("DELETE FROM receipts WHERE recording = ?") { query in
            guard sqlite3_bind_int64(query, 1, recording) == SQLITE_OK,
                  sqlite3_step(query) == SQLITE_DONE else { throw Failure.storage }
            // A transfer can span recordings. Don't retain their aggregate after deletion.
            if sqlite3_changes64(sqlite3_db_handle(query)) > 0 { lastTransfer = nil }
        }
    }
}
