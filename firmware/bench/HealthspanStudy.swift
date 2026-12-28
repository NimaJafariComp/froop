import Foundation

// B269 · F55/F56. An independent, additive research index. No lifetime prediction.
// Rebuild from one reconciled Sunday snapshot after any correction.
struct HealthspanStudy {
    enum Metric: CaseIterable {
        case sleepHours, consistencyPercent, steps, zone1To3Minutes, zone4To5Minutes, strengthMinutes
        case restingBPM, aerobicMLPerKgMin, leanMassPercent

        // Activity inputs are daily minutes. The model and display use minutes per week.
        var scale: Double {
            switch self {
            case .zone1To3Minutes, .zone4To5Minutes, .strengthMinutes: 7
            default: 1
            }
        }

        func accepts(_ value: Double, dayMinutes: Double) -> Bool {
            guard value.isFinite, value >= 0 else { return false }
            switch self {
            case .sleepHours: return value <= dayMinutes / 60
            case .consistencyPercent: return value <= 100
            case .steps: return value.rounded() == value
            case .zone1To3Minutes, .zone4To5Minutes, .strengthMinutes: return value <= dayMinutes
            case .restingBPM: return (30...220).contains(value)
            case .aerobicMLPerKgMin: return value > 0
            case .leanMassPercent: return value > 0 && value <= 100
            }
        }
    }

    // Coefficients must be reviewed jointly for correlated factors and the exact profile.
    // No default target, coefficient, coverage threshold or optional-factor substitution.
    struct Factor {
        let domain: ClosedRange<Double>
        let target, yearsPerUnit, minimumCoverage: Double
        let maximumAgeDays: Int
    }

    struct Model {
        let scope, revision: UUID // Wearer, selected MG, compatible measurement and profile definitions.
        var reviewed: Bool
        let frozenAt, expires: Date
        var factors: [Metric: Factor]
        let ageToleranceYears, changeToleranceYears: Double
    }

    struct Day {
        var scope: UUID
        let date: Date // Local midnight. A missing key means unobserved, never zero.
        var received: Date
        var evidence: CalibrationTimeline.Evidence
        var values: [Metric: Double]
    }

    struct Impact {
        let mean, years: Double
        let observations: Int
        let latest: Date
    }

    struct Change {
        let previous, recent: Double
        let years: Double
    }

    struct Age {
        let label: String
        let chronologicalYears: Int
        let differenceYears: Double
        var indexYears: Double { Double(chronologicalYears) + differenceYears }
        let reviewFirst: Metric? // Largest positive contribution, with the model's reviewed target.
    }

    struct Pace {
        let label: String
        let window: DateInterval
        let changes: [Metric: Change]
        let changeYearsPer30Days: Double
        let recentMinusLongTermYears: Double
    }

    let model: Model
    let asOf: Date
    let horizon: DateInterval
    private(set) var progress: CalibrationTimeline.Progress
    private(set) var impacts = [Metric: Impact]()
    var missing: Set<Metric> { Set(model.factors.keys).subtracting(impacts.keys) }
    private(set) var age: Age?
    private(set) var pace: Pace?

    init?(scope: UUID, asOf: Date, started: Date, calendar: Calendar, nights: [CalibrationTimeline.Night],
          setup: CalibrationTimeline.Setup, days: [Day], model: Model?) {
        guard let model, model.reviewed, model.scope == scope, let years = setup.ageInYears,
              started > .distantPast, started < asOf, asOf < .distantFuture,
              model.frozenAt > .distantPast, model.frozenAt <= asOf, asOf < model.expires,
              calendar.component(.weekday, from: asOf) == 1,
              [model.ageToleranceYears, model.changeToleranceYears].allSatisfy({ $0.isFinite && $0 > 0 }),
              Metric.allCases.allSatisfy({ $0 == .leanMassPercent || model.factors[$0] != nil }),
              model.factors.values.allSatisfy({ $0.domain.lowerBound.isFinite && $0.domain.upperBound.isFinite &&
                  $0.domain.contains($0.target) && $0.yearsPerUnit.isFinite && $0.yearsPerUnit != 0 &&
                  $0.minimumCoverage > 0 && $0.minimumCoverage <= 1 && $0.maximumAgeDays > 0 })
        else { return nil }

        let end = calendar.startOfDay(for: asOf)
        guard let sixMonths = calendar.date(byAdding: .month, value: -6, to: end),
              let opening = calendar.dateInterval(of: .day, for: started) else { return nil }
        let start = max(sixMonths, started == opening.start ? started : opening.end)
        guard start < end, let count = calendar.dateComponents([.day], from: start, to: end).day,
              count > 0 else { return nil }
        self.model = model
        self.asOf = asOf
        horizon = DateInterval(start: start, end: end)
        let timeline = CalibrationTimeline(asOf: asOf, calendar: calendar, nights: nights, started: started)
        progress = timeline.progress(for: .healthspan, evidence: .pending, setup: setup)
        guard progress.phase == .pending else { return }

        var seen = Set<Date>()
        var readings = [Metric: [FactorChange.Reading]]()
        for row in days.sorted(by: { $0.date < $1.date }) where row.date >= start && row.date < end && row.received <= asOf {
            guard row.scope == scope, seen.insert(row.date).inserted,
                  let date = calendar.dateInterval(of: .day, for: row.date),
                  date.start == row.date, row.received >= date.end else { return nil }
            guard row.evidence == .available else { continue }
            let minutes = date.duration / 60
            if let low = row.values[.zone1To3Minutes], let high = row.values[.zone4To5Minutes],
               low + high > minutes { return nil }
            for (metric, value) in row.values where model.factors[metric] != nil {
                guard metric.accepts(value, dayMinutes: minutes) else { return nil }
                readings[metric, default: []].append(.init(day: row.date, definition: scope.uuidString,
                                                          unit: String(describing: metric), value: value * metric.scale))
            }
        }

        var changes = [Metric: Change]()
        var sum = 0.0, recentSum = 0.0, delta = 0.0, largest = 0.0
        var focus: Metric?
        for metric in Metric.allCases {
            guard let factor = model.factors[metric], let series = readings[metric] else { continue }
            func average(_ values: [FactorChange.Reading], ending: Date, length: Int) -> Double? {
                guard let latest = values.last,
                      Double(values.count) / Double(length) >= factor.minimumCoverage,
                      let age = calendar.dateComponents([.day], from: latest.day, to: ending).day,
                      age <= factor.maximumAgeDays else { return nil }
                let mean = values.reduce(0.0) { $0 + $1.value } / Double(values.count)
                return factor.domain.contains(mean) ? mean : nil
            }
            guard let mean = average(series, ending: end, length: count), let latest = series.last else { continue }
            let years = (mean - factor.target) * factor.yearsPerUnit
            guard years.isFinite else { return nil }
            impacts[metric] = Impact(mean: mean, years: years, observations: series.count, latest: latest.day)
            sum += years
            if years > largest { largest = years; focus = metric }

            guard count >= 60, let middle = calendar.date(byAdding: .day, value: -30, to: end),
                  let prior = calendar.date(byAdding: .day, value: -60, to: end) else { continue }
            let previous, recent: Double
            if metric == .aerobicMLPerKgMin || metric == .leanMassPercent {
                // Periodic tests retain their actual dates. Never repeat a value across unmeasured days.
                guard let a = average(series.filter { $0.day >= prior && $0.day < middle }, ending: middle, length: 30),
                      let b = average(series.filter { $0.day >= middle }, ending: end, length: 30) else { continue }
                (previous, recent) = (a, b)
            } else {
                guard let change = FactorChange(readings: series, endingBefore: end, calendar: calendar, baselineDays: 30),
                      factor.domain.contains(change.baseline), factor.domain.contains(change.recent) else { continue }
                (previous, recent) = (change.baseline, change.recent)
            }
            let difference = (recent - previous) * factor.yearsPerUnit
            changes[metric] = Change(previous: previous, recent: recent, years: difference)
            delta += difference
            recentSum += (recent - factor.target) * factor.yearsPerUnit
        }
        guard missing.isEmpty, sum.isFinite, Double(years) + sum > 0 else {
            progress = timeline.progress(for: .healthspan, evidence: .missingSignal, setup: setup)
            return
        }
        progress = timeline.progress(for: .healthspan, evidence: .accuracyPending, setup: setup)
        guard let label = progress.experimentalLabel else { return }
        age = Age(label: label, chronologicalYears: years, differenceYears: sum, reviewFirst: focus)
        guard changes.count == impacts.count, delta.isFinite, (recentSum - sum).isFinite,
              let comparisonStart = calendar.date(byAdding: .day, value: -60, to: end),
              let paceLabel = timeline.progress(for: .paceOfAging, evidence: .accuracyPending,
                                                 setup: setup).experimentalLabel else { return }
        pace = Pace(label: paceLabel, window: DateInterval(start: comparisonStart, end: end),
                    changes: changes, changeYearsPer30Days: delta,
                    recentMinusLongTermYears: recentSum - sum)
    }

    struct Reference {
        enum Measure { case indexYears, changeYearsPer30Days }
        let scope, revision: UUID
        let asOf, revealed: Date
        let window: DateInterval
        let measure: Measure
        let value: Double
        let heldOut: Bool
    }

    // Compare only independent endpoints with matching units and windows.
    func compare(_ reference: Reference, through: Date) -> (error: Double, withinLimit: Bool)? {
        guard reference.heldOut, reference.scope == model.scope, reference.revision == model.revision,
              model.frozenAt <= horizon.start, reference.asOf == asOf, reference.revealed > asOf,
              reference.revealed <= through, through < .distantFuture, reference.value.isFinite else { return nil }
        let error, limit: Double
        switch reference.measure {
        case .indexYears:
            guard let age, reference.window == horizon, reference.value > 0 else { return nil }
            (error, limit) = (age.indexYears - reference.value, model.ageToleranceYears)
        case .changeYearsPer30Days:
            guard let pace, reference.window == pace.window else { return nil }
            (error, limit) = (pace.changeYearsPer30Days - reference.value, model.changeToleranceYears)
        }
        guard error.isFinite else { return nil }
        return (error, abs(error) <= limit)
    }
}
