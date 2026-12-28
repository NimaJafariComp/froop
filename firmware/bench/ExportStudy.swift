import Foundation

/// B275 · F77. One selected recorded workout per file. Imported rows stay in
/// this archive and never become live readings, intervals or workout credit.
struct ExportStudy {
    enum Failure: Error { case unavailable, schema, invalidRow, conflict }

    struct Receipt: Equatable {
        let unixSeconds: Double
        let bpm: Int
        let startsSegment: Bool
    }

    struct Workout: Equatable {
        static let version = "1", source = "pulse_recording"
        let startUnixSeconds, endUnixSeconds: Double
        let sport: WorkoutSport
        let receipts: [Receipt]?
    }

    private static let summary = ["version", "source", "sport", "start_unix_s", "end_unix_s"]
    private static let heart = ["receipt_count", "received_unix_s", "heart_bpm", "starts_segment"]
    private(set) var workouts = [Double: Workout]()

    static func csv(_ run: RunRecord, folder: URL, includeHeart: Bool) async throws -> Data {
        // A matching summary alone cannot establish which store supplied the individual readings.
        let log = RunLog(folder: folder.appending(path: "Runs"))
        guard run.eligibleForSharing, let snapshot = run.snapshot, try log.read().contains(run)
        else { throw Failure.unavailable }
        let database = LiveDatabase(folder: folder.appending(path: "Live"))
        let header = summary + (includeHeart ? heart : [])
        let fields = [Workout.version, Workout.source, run.sport.rawValue,
                      String(run.start.timeIntervalSince1970), String(run.end.timeIntervalSince1970)]
        var lines = [header.joined(separator: ",")]
        let current = try await database.recordedRun(start: run.start, end: run.end, zones: snapshot.effort.zones) {
            date, bpm, covered in
            guard includeHeart else { return }
            let point = [String(snapshot.effort.count), String(date.timeIntervalSince1970),
                         String(bpm), covered > 0 ? "0" : "1"]
            lines.append((fields + point).joined(separator: ","))
        }
        guard current?.snapshot == snapshot, try log.read().contains(run) else { throw Failure.unavailable }
        if !includeHeart { lines.append(fields.joined(separator: ",")) }
        return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    // v1 allows only numeric fields and fixed tokens. Unknown fields, free text,
    // quotes and formulas are outside this local schema.
    mutating func read(_ data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else { throw Failure.schema }
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.count >= 3, lines.removeLast().isEmpty else { throw Failure.invalidRow }
        let columns = lines.removeFirst().components(separatedBy: ",")
        let withHeart = columns.count > Self.summary.count
        let required = Self.summary + (withHeart ? Self.heart : [])
        guard columns.sorted() == required.sorted() else { throw Failure.schema }
        let order = required.map { columns.firstIndex(of: $0)! }
        let rows = try lines.map { line in
            let values = line.components(separatedBy: ",")
            guard values.count == columns.count else { throw Failure.invalidRow }
            return order.map { values[$0] }
        }
        let first = rows[0]
        guard first[0] == Workout.version, first[1] == Workout.source, let sport = WorkoutSport(rawValue: first[2]),
              let start = Double(first[3]), let end = Double(first[4]), start.isFinite, end.isFinite,
              start >= Date.distantPast.timeIntervalSince1970, end <= Date.now.timeIntervalSince1970,
              String(start) == first[3], String(end) == first[4], (1...26 * 3600).contains(end - start)
        else { throw Failure.invalidRow }
        var receipts = [Receipt]()
        if withHeart {
            var effort = RunEffort(zones: nil)
            for row in rows {
                guard row.prefix(Self.summary.count) == first.prefix(Self.summary.count),
                      row[5] == String(rows.count), let time = Double(row[6]), String(time) == row[6],
                      time >= start, time < end, let bpm = Int(row[7]), String(bpm) == row[7],
                      (1...65535).contains(bpm), row[8] == "0" || row[8] == "1" else { throw Failure.invalidRow }
                let split = row[8] == "1"
                if let previous = receipts.last {
                    let delta = time - previous.unixSeconds
                    guard delta > 0, split || delta <= LiveSession.maximumCoverageGap else { throw Failure.invalidRow }
                } else if !split { throw Failure.invalidRow }
                effort.receive(bpm: bpm, elapsed: time - start, startsSegment: split)
                receipts.append(.init(unixSeconds: time, bpm: bpm, startsSegment: split))
            }
            guard effort.tracked > 0, effort.valid(active: end - start) else { throw Failure.invalidRow }
        } else if rows.count != 1 { throw Failure.invalidRow }
        let workout = Workout(startUnixSeconds: start, endUnixSeconds: end, sport: sport,
                              receipts: withHeart ? receipts : nil)
        if let prior = workouts[start], prior != workout { throw Failure.conflict }
        workouts[start] = workout
    }
}
