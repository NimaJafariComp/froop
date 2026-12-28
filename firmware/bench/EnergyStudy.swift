import Foundation

/// B264 · F32. Individual FLEX comparison (PMID 2706223) with an independent
/// motion gate. Reviewed per-kg rates, no population or vendor coefficients.
struct EnergyStudy {
    struct Profile: Equatable {
        let scope: UUID // Wearer, consented profile revision, selected MG and compatible calibration.
        var kilograms: Double
    }

    struct Point {
        var bpm, grossKcalPerKgMinute: Double
    }

    struct Rule {
        var reviewedVersion: String
        var profile: Profile
        var valid: DateInterval
        var calibrationRecordings: Set<Int>
        var lowestBPM, highestRestBPM: Double
        var quietG, maximumG: Double
        var basalKcalPerKgMinute, sedentaryKcalPerKgMinute: Double
        var exercise: [Point] // Lightest exercise first. Never extrapolate beyond the measured curve.

        fileprivate var applicable: Bool {
            guard !reviewedVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  profile.kilograms.isFinite, profile.kilograms > 0, valid.duration > 0,
                  valid.start >= .distantPast, valid.end <= .distantFuture,
                  !calibrationRecordings.isEmpty, calibrationRecordings.allSatisfy({ $0 > 0 }),
                  lowestBPM >= 25, lowestBPM <= highestRestBPM, quietG > 0, quietG < maximumG, maximumG <= 16,
                  basalKcalPerKgMinute * profile.kilograms > 0, sedentaryKcalPerKgMinute >= basalKcalPerKgMinute,
                  exercise.count >= 2 else { return false }
            var previous = Point(bpm: highestRestBPM, grossKcalPerKgMinute: sedentaryKcalPerKgMinute)
            for point in exercise {
                guard point.bpm > previous.bpm, point.bpm <= 250,
                      point.grossKcalPerKgMinute > previous.grossKcalPerKgMinute,
                      (point.grossKcalPerKgMinute * profile.kilograms).isFinite else { return false }
                previous = point
            }
            return true
        }

        fileprivate func estimate(_ minute: Minute) -> Energy? {
            let bins = minute.epochs
            guard bins.count == 12, bins.first?.start == minute.start, DetectionEpoch.continuous(bins),
                  minute.context != .unknown else { return nil }
            let bpm = bins.reduce(0) { $0 + $1.bpm } / 12
            let motion = bins.reduce(0) { $0 + $1.accelerationG } / 12
            guard bpm >= lowestBPM, motion <= maximumG else { return nil }
            let basal = basalKcalPerKgMinute * profile.kilograms
            let flex = (highestRestBPM + exercise[0].bpm) / 2
            if bpm <= flex {
                guard motion <= quietG else { return nil }
                let rest = minute.context == .sleep ? basal : sedentaryKcalPerKgMinute * profile.kilograms
                return Energy(basal: basal, resting: rest, active: 0)
            }
            guard minute.context == .awake, motion > quietG else { return nil }
            for (a, b) in zip(exercise, exercise.dropFirst()) where a.bpm <= bpm && bpm <= b.bpm {
                let fraction = (bpm - a.bpm) / (b.bpm - a.bpm)
                let gross = a.grossKcalPerKgMinute + fraction * (b.grossKcalPerKgMinute - a.grossKcalPerKgMinute)
                return Energy(basal: basal, resting: basal, active: gross * profile.kilograms - basal)
            }
            return nil
        }
    }

    struct Minute {
        enum Context { case sleep, awake, unknown } // Independently qualified, never inferred from inactivity.
        var start: Date
        var context: Context
        var epochs: [DetectionEpoch]
    }

    struct Energy {
        // kcal. Resting includes basal. Only activity above basal is added to it.
        let basal, resting, active: Double
        var total: Double { resting + active }
    }

    struct Calorimetry {
        enum Intensity { case rest, light, moderate, vigorous, mixed }
        var recordingID: Int
        var interval: DateInterval
        var intensity: Intensity
        var independent: Bool
        var grossKcal: Double
    }

    let rule: Rule
    let recordingID: Int
    let day: DateInterval
    let progress: CalibrationTimeline.Progress
    private let ledger: [Date: Energy]
    var coveredSeconds: TimeInterval { Double(ledger.count) * 60 }
    var missingSeconds: TimeInterval { elapsed.duration - coveredSeconds }
    let elapsed: DateInterval
    var daily: Energy? { energy(in: day) }

    init?(day date: Date, asOf: Date, calendar: Calendar, nights: [CalibrationTimeline.Night],
          profile: Profile, rule: Rule, recordingID: Int, minutes: [Minute], inputs: CalibrationTimeline.Evidence) {
        guard inputs == .available, rule.applicable, rule.profile == profile,
              recordingID > 0, !rule.calibrationRecordings.contains(recordingID),
              date >= .distantPast, date < .distantFuture, asOf < .distantFuture,
              let day = calendar.dateInterval(of: .day, for: date), asOf > day.start else { return nil }
        let end = min(asOf, day.end)
        let progress = CalibrationTimeline(asOf: end, calendar: calendar, nights: nights)
            .progress(for: .calories, evidence: .accuracyPending)
        guard progress.experimentalLabel != nil else { return nil }

        var ledger = [Date: Energy]()
        var cursor = day.start
        for minute in minutes {
            let start = minute.start
            guard start >= cursor, start.addingTimeInterval(60) <= end,
                  start.timeIntervalSince(day.start).truncatingRemainder(dividingBy: 60) == 0,
                  minute.epochs.allSatisfy({ $0.recordingID == recordingID }) else { return nil }
            cursor = start.addingTimeInterval(60)
            guard start >= rule.valid.start, cursor <= rule.valid.end else { continue }
            ledger[start] = rule.estimate(minute)
        }
        guard !ledger.isEmpty else { return nil }
        self.rule = rule
        self.recordingID = recordingID
        self.day = day
        self.elapsed = DateInterval(start: day.start, end: end)
        self.progress = progress
        self.ledger = ledger
    }

    // Activities are views of the same minutes. No workout totals are added back to a day.
    func energy(in interval: DateInterval) -> Energy? {
        guard interval.start >= elapsed.start, interval.end <= elapsed.end, interval.duration > 0,
              interval.duration.truncatingRemainder(dividingBy: 60) == 0 else { return nil }
        var basal = 0.0, resting = 0.0, active = 0.0
        var start = interval.start
        while start < interval.end {
            guard let row = ledger[start] else { return nil }
            basal += row.basal
            resting += row.resting
            active += row.active
            start.addTimeInterval(60)
        }
        guard (resting + active).isFinite else { return nil }
        return Energy(basal: basal, resting: resting, active: active)
    }

    func error(against reference: Calorimetry)
        -> (intensity: Calorimetry.Intensity, signedKcal: Double, absoluteFraction: Double)? {
        guard reference.independent, reference.recordingID == recordingID,
              reference.grossKcal.isFinite, reference.grossKcal > 0,
              let estimate = energy(in: reference.interval) else { return nil }
        let error = estimate.total - reference.grossKcal
        let fraction = abs(error) / reference.grossKcal
        return fraction.isFinite ? (reference.intensity, error, fraction) : nil
    }
}
