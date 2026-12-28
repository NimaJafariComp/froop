import Foundation

@main struct ExportStudyCheck {
    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = LiveDatabase(folder: folder.appending(path: "Live"))
        let log = RunLog(folder: folder.appending(path: "Runs"))
        let otherFolder = folder.appending(path: "Other")
        let other = LiveDatabase(folder: otherFolder.appending(path: "Live"))
        let base = 1_700_000_000.0
        func at(_ second: Double) -> Date { Date(timeIntervalSince1970: base + second) }
        let points: [(Double, Int)] = [(0, 90), (0.5, 100), (1.25, 105), (1.75, 110),
                                      (5, 120), (6, 125), (8.5, 95)]
        for (index, point) in points.enumerated() {
            try await database.insert(.init(recording: 987654, id: Int64(index + 1), received: at(point.0),
                                            elapsed: point.0, bpm: point.1, startsSegment: index == 3,
                                            rrBytes: Data([0x85, 0x03])))
            try await other.insert(.init(recording: 987654, id: Int64(index + 1), received: at(point.0),
                                         elapsed: point.0, bpm: index == 2 ? 106 : point.1,
                                         startsSegment: index == 3, rrBytes: Data([0x85, 0x03])))
        }
        // B398. Exercise the real receipt query against a separate synthetic database.
        let study = LiveDatabase(folder: folder.appending(path: "Strain"))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let midnight = utc.startOfDay(for: at(0))
        func sampleTime(_ offset: Double) -> Date { midnight.addingTimeInterval(offset - 60) }
        for i in 0...121 {
            try await study.insert(.init(recording: 1, id: Int64(i + 1), received: sampleTime(Double(i)),
                                         elapsed: Double(i), bpm: i < 60 ? 90 : 180,
                                         startsSegment: i == 121, rrBytes: Data()))
        }
        func score(_ start: Double, _ end: Double, maximum: Int = 200) async throws -> StrainStudy? {
            try await study.experimentalStrain(in: DateInterval(start: sampleTime(start), end: sampleTime(end)),
                                               measuredMaximum: maximum)
        }
        let short = try await score(60, 119)
        let rest = try await score(0, 60)
        let workout = try await score(60, 120)
        let combined = try await score(0, 120)
        let today = BandReceiptPeriod.interval(day: midnight, now: sampleTime(120), overnight: false, calendar: utc)!
        let dayScore = try await study.experimentalStrain(in: today, measuredMaximum: 200)
        precondition(today.start == midnight && dayScore?.weightedMinutes == 5)
        try await checkCycle(study, calendar: utc, midnight: midnight)
        let gap = try await score(0, 121)
        let invalid = try await score(60, 120, maximum: 179)
        precondition(short == nil && rest?.score == 0 && workout?.weightedMinutes == 5)
        precondition(abs((workout?.score ?? -1) - 4.236326726122371) < 1e-10)
        precondition(combined?.score == workout?.score && combined?.label == "Experimental — accuracy pending")
        precondition(gap == nil && invalid == nil)
        try await study.insert(.init(recording: 2, id: 1, received: sampleTime(65), elapsed: 0,
                                     bpm: 180, startsSegment: false, rrBytes: Data()))
        try await study.insert(.init(recording: 2, id: 2, received: sampleTime(66), elapsed: 1,
                                     bpm: 180, startsSegment: false, rrBytes: Data()))
        let overlap = try await score(0, 120)
        precondition(overlap == nil)

        let run = try await database.recordedRun(start: at(0.5), end: at(8.5), zones: nil)!
        let saved = try log.save(run)[0]
        let summary = try await ExportStudy.csv(saved, folder: folder, includeHeart: false)
        let file = try await ExportStudy.csv(saved, folder: folder, includeHeart: true)

        // Exact schema and rows check the privacy boundary, including implicit and explicit gaps.
        let header = "version,source,sport,start_unix_s,end_unix_s"
        let fields = "1,pulse_recording,run,1700000000.5,1700000008.5"
        precondition(summary == Data("\(header)\r\n\(fields)\r\n".utf8))
        let expected = [
            header + ",receipt_count,received_unix_s,heart_bpm,starts_segment",
            fields + ",5,1700000000.5,100,1",
            fields + ",5,1700000001.25,105,0",
            fields + ",5,1700000001.75,110,1",
            fields + ",5,1700000005.0,120,1",
            fields + ",5,1700000006.0,125,0"
        ]
        let csv = expected.joined(separator: "\r\n") + "\r\n"
        precondition(file == Data(csv.utf8))
        var privateArchive = ExportStudy()
        try privateArchive.read(summary)
        precondition(privateArchive.workouts[base + 0.5]?.receipts == nil)
        var archive = ExportStudy()
        try archive.read(file)
        try archive.read(file)
        let reversed = expected.map { $0.components(separatedBy: ",").reversed().joined(separator: ",") }
        try archive.read(Data((reversed.joined(separator: "\n") + "\n").utf8))
        let restored = archive.workouts[base + 0.5]!
        precondition(archive.workouts.count == 1 && restored.sport == .run && restored.endUnixSeconds == base + 8.5)
        precondition(restored.receipts?.map(\.unixSeconds) == points.dropFirst().dropLast().map { base + $0.0 })
        precondition(restored.receipts?.map(\.bpm) == [100, 105, 110, 120, 125])
        precondition(restored.receipts?.map(\.startsSegment) == [true, false, true, true, false])

        func reject(_ bytes: Data, _ expected: ExportStudy.Failure) {
            let before = archive.workouts
            do {
                try archive.read(bytes)
                preconditionFailure("Unexpected CSV acceptance")
            } catch let reason as ExportStudy.Failure { precondition(reason == expected) }
            catch { preconditionFailure("Unexpected CSV error") }
            precondition(archive.workouts == before)
        }
        reject(Data([0xff]), .schema)
        reject(Data((expected.dropLast().joined(separator: "\n") + "\n").utf8), .invalidRow)
        reject(file.dropLast(), .invalidRow)
        let edits: [(String, String, ExportStudy.Failure)] = [
            ("heart_bpm", "heart_hz", .schema), ("source", "sport", .schema),
            ("version,", "", .schema), ("pulse_recording", "unknown", .invalidRow),
            ("1,pulse_recording", "2,pulse_recording", .invalidRow), ("run", "=1+1", .invalidRow),
            ("1700000001.25", "nan", .invalidRow), ("1700000001.75", "1700000001.25", .invalidRow),
            ("1700000006.0", "1700000008.5", .invalidRow), ("120,1", "120,0", .invalidRow),
            ("125,0", "0,0", .invalidRow), ("125,0", "125,0,private", .invalidRow),
            ("125,0", "126,0", .conflict)
        ]
        for (from, to, reason) in edits {
            reject(Data(csv.replacingOccurrences(of: from, with: to).utf8), reason)
        }

        func unavailable(_ workout: RunRecord, in root: URL) async throws {
            do {
                _ = try await ExportStudy.csv(workout, folder: root, includeHeart: true)
                preconditionFailure("Exported a stale or missing recording")
            } catch ExportStudy.Failure.unavailable {}
        }
        let alternate = try await other.recordedRun(start: saved.start, end: saved.end, zones: nil)
        precondition(alternate?.snapshot == saved.snapshot)
        try await unavailable(saved, in: otherFolder)
        let changed = try log.changeSport(saved, to: .cycling)[0]
        try await unavailable(saved, in: folder)
        try await database.delete(987654)
        try await unavailable(changed, in: folder)
    }
    // B409. Synthetic inputs only, independent of the app's stores and learned rules.
    private static func checkCycle(_ db: LiveDatabase, calendar: Calendar, midnight: Date) async throws {
        let scope = UUID()
        let days: [SleepNeed.Day] = (0..<7).map { i in
            let wake = calendar.date(byAdding: .day, value: i - 6, to: midnight)!
            let bed = DateInterval(start: wake.addingTimeInterval(-28800), end: wake)
            let night = CalibrationTimeline.Night(id: String(i), wake: wake, kind: .recovery)
            let cycle = SleepNeed.Cycle(night: night, revision: 1, bed: bed, zone: calendar.timeZone)
            return .init(cycle: cycle, asleep: 28800, forecast: .init(frozenAt: bed.start,
                         baseline: 28800, activity: 0, naps: []))
        }
        let cycles = days.map(\.cycle)
        let prior = calendar.date(byAdding: .day, value: -7, to: midnight)!
        let current = cycles.last!
        let model = SleepNeed.Model(version: "test", openingDebt: 0, carryFraction: 0)
        let sleepRule = SleepPerformance.Rule(version: "test", adequacy: 0.25, consistency: 0.25,
                                               efficiency: 0.25, lowStress: 0.25)
        let factors = Dictionary(uniqueKeysWithValues: RecoveryStudy.Metric.allCases.map {
            ($0, RecoveryStudy.Rule.Factor(weight: 1.0 / 6, span: 1))
        })
        let rule = RecoveryStudy.Rule(version: "test", baseline: .priorWeek, minimumPrior: 6, factors: factors)
        let observations = cycles.map {
            RecoveryStudy.Observation(scope: scope, cycle: $0, acceptedAt: $0.night.wake, evidence: .available,
                values: [.sleepFraction: 0.8, .restingBPM: 60, .rmssdMS: 60, .breathsPerMinute: 15,
                         .skinCelsius: 33, .oxygenPercent: 98])
        }
        func replay(_ inputs: [RecoveryStudy.Observation], ledger: [SleepNeed.Day], owner: UUID,
                    elapsed: Double = 62) async throws -> CycleStudy? {
            let context = RecoveryStudy(scope: scope, cycles: cycles, calendar: calendar,
                                        asOf: midnight.addingTimeInterval(elapsed))
            return try await db.experimentalCycle(scope: owner, context: context, days: ledger,
                previousWake: prior, model: model, consistency: .init(cycles: Array(cycles.suffix(5)), value: 1),
                stress: .init(cycles: [current], value: 0), sleepRule: sleepRule, observations: inputs,
                recoveryRule: rule, measuredMaximum: 200)
        }
        let complete = try await replay(observations, ledger: days, owner: scope, elapsed: 78)
        precondition(complete?.cycle == current && complete?.sleep.score == 1 && complete?.recovery?.percent == 50)
        precondition(complete?.day == DateInterval(start: midnight, duration: 60) && complete?.strain?.weightedMinutes == 5)
        var missing = observations
        missing[6].values[.sleepFraction] = nil
        let partial = try await replay(missing, ledger: days, owner: scope)
        precondition(partial?.recovery == nil && partial?.sleep.score == 1 && partial?.strain != nil)
        let boundary = try await replay(observations, ledger: days, owner: scope, elapsed: 60)
        precondition(boundary?.day.duration == 0 && boundary?.strain == nil && boundary?.recovery != nil)
        let gap = try await replay(observations, ledger: days, owner: scope, elapsed: 122)
        precondition(gap?.strain == nil && gap?.sleep.score == 1 && gap?.recovery?.percent == 50)
        var edited = days
        edited[6] = .init(cycle: .init(night: current.night, revision: 2, bed: current.bed, zone: current.zone))
        let stale = try await replay(observations, ledger: edited, owner: scope)
        let wrong = try await replay(observations, ledger: days, owner: UUID())
        let tomorrow = try await replay(observations, ledger: days, owner: scope, elapsed: 86400)
        precondition(stale == nil && wrong == nil && tomorrow == nil)
    }

}
