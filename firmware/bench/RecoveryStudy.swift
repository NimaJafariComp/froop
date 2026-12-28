import Foundation

// B254 · F51/F25. Supply reconciled main sleeps in order. Scope binds the wearer,
// selected MG, compatible calibrations, measurement methods and applicable cycle context.
struct RecoveryStudy {
    let scope: UUID
    let cycles: [SleepNeed.Cycle]
    let calendar: Calendar
    let asOf: Date

    enum Metric: CaseIterable {
        case sleepFraction, restingBPM, rmssdMS, breathsPerMinute, skinCelsius, oxygenPercent

        func valid(_ value: Double) -> Bool {
            guard value.isFinite else { return false }
            switch self {
            case .sleepFraction: return (0...1).contains(value)
            case .restingBPM: return (30...220).contains(value)
            case .rmssdMS: return (0...1700).contains(value) // B227 accepts 300...2000 ms intervals.
            case .breathsPerMinute: return value > 0
            case .skinCelsius: return true // Site-specific limits enforced by thermal calibration.
            case .oxygenPercent: return value > 1 && value <= 100
            }
        }

        func direction(_ delta: Double) -> Double {
            switch self {
            case .sleepFraction, .rmssdMS, .oxygenPercent: delta
            case .restingBPM: -delta
            case .breathsPerMinute, .skinCelsius: -abs(delta)
            }
        }
    }

    // A single qualification covers all six inputs on this exact sleep revision.
    struct Observation {
        let scope: UUID
        let cycle: SleepNeed.Cycle
        var acceptedAt: Date
        var evidence: CalibrationTimeline.Evidence
        var values: [Metric: Double]
    }

    struct Rule {
        enum Baseline { case priorWeek, recent28(retentionPerDay: Double) }
        struct Factor {
            let weight: Double
            let span: Double // Absolute change in native units giving maximum influence.
        }
        let version: String
        var baseline: Baseline
        var minimumPrior: Int
        var factors: [Metric: Factor]
    }

    struct Contributor {
        let current, baseline, points: Double
    }

    struct Candidate {
        enum Band { case low, middle, high }
        let label: String
        let rule: Rule
        let current: Observation
        let history: [(observation: Observation, weight: Double)]
        let contributors: [Metric: Contributor]
        let percent: Int
        var band: Band { percent <= 33 ? .low : percent <= 66 ? .middle : .high }
    }

    private func timeline() -> CalibrationTimeline? {
        guard asOf > .distantPast, asOf < .distantFuture, let latest = cycles.last,
              calendar.isDate(latest.night.wake, inSameDayAs: asOf), latest.night.kind == .recovery,
              Set(cycles.map(\.night.id)).count == cycles.count else { return nil }
        var end = Date.distantPast
        for cycle in cycles {
            guard cycle.revision >= 0, cycle.zone == calendar.timeZone, cycle.ordered(after: end),
                  cycle.night.wake == cycle.bed.end, cycle.night.wake <= asOf,
                  cycle.night.timeInBed.map({ $0 == cycle.inBed }) ?? true else { return nil }
            end = cycle.night.wake
        }
        let timeline = CalibrationTimeline(asOf: asOf, calendar: calendar, nights: cycles.map(\.night))
        guard timeline.sleeps == cycles.count else { return nil }
        return timeline
    }

    // Use only prior local dates, with the baseline frozen before the current sleep.
    func recovery(_ observations: [Observation], rule: Rule?) -> Candidate? {
        guard let rule, !rule.version.isEmpty, rule.minimumPrior > 0,
              let timeline = timeline(), let latest = cycles.last,
              let label = timeline.progress(for: .recovery, evidence: .accuracyPending).experimentalLabel
        else { return nil }
        let required: Set<CalibrationTimeline.Feature> = [
            .sleepInsights, .restingHeartRate, .hrv, .respiratoryRate, .skinTemperature, .bloodOxygen, .recovery
        ]
        guard required.allSatisfy({ timeline.progress(for: $0, evidence: .available).canShowResult }) else { return nil }
        let days: Int, retention: Double
        switch rule.baseline {
        case .priorWeek: (days, retention) = (7, 1)
        case .recent28(let rate):
            guard rate > 0, rate < 1 else { return nil }
            (days, retention) = (28, rate)
        }
        var byID = [String: Observation]()
        for row in observations {
            guard byID.updateValue(row, forKey: row.cycle.night.id) == nil else { return nil }
        }
        var prior = [(observation: Observation, weight: Double)]()
        var total = 0.0
        let today = calendar.startOfDay(for: asOf)
        for cycle in cycles {
            guard let row = byID.removeValue(forKey: cycle.night.id) else { continue }
            guard row.scope == scope, row.cycle == cycle, row.evidence == .available,
                  cycle.night.kind == .recovery, required.isDisjoint(with: cycle.night.excluded),
                  row.acceptedAt >= cycle.night.wake, row.acceptedAt <= asOf,
                  Metric.allCases.allSatisfy({ metric in row.values[metric].map(metric.valid) == true })
            else { return nil }
            if cycle == latest { continue }
            let day = calendar.startOfDay(for: cycle.night.wake)
            guard let age = calendar.dateComponents([.day], from: day, to: today).day, age > 0 else { return nil }
            if age > days { continue }
            guard row.acceptedAt <= latest.onset else { return nil }
            let weight = pow(retention, Double(age - 1))
            guard weight > 0 else { return nil }
            prior.append((row, weight))
            total += weight
        }
        guard byID.isEmpty, prior.count >= rule.minimumPrior,
              let current = observations.first(where: { $0.cycle == latest }) else { return nil }

        // Independent centered comparison. No model parameters are inferred from WHOOP.
        var contributors = [Metric: Contributor]()
        var score = 50.0, weights = 0.0
        for metric in Metric.allCases {
            guard let factor = rule.factors[metric], factor.weight > 0, factor.weight <= 1,
                  factor.span.isFinite, factor.span > 0, let value = current.values[metric] else { return nil }
            let mean = prior.reduce(0.0) { $0 + $1.weight * $1.observation.values[metric]! } / total
            let change = metric.direction(value - mean) / factor.span
            guard change.isFinite else { return nil }
            let points = 50 * factor.weight * max(-1, min(1, change))
            contributors[metric] = Contributor(current: value, baseline: mean, points: points)
            score += points
            weights += factor.weight
        }
        guard abs(weights - 1) < 1e-12 else { return nil }
        return Candidate(label: label, rule: rule, current: current, history: prior,
                         contributors: contributors, percent: Int(score.rounded()))
    }

    // A candidate above cannot grant F51 credit. Require a separately qualified,
    // revision-matched result and a complete F24 total through the decision instant.
    struct Recovery {
        let scope: UUID
        let cycles: [SleepNeed.Cycle]
        var issuedAt: Date
        var evidence: CalibrationTimeline.Evidence
        var percent: Int

        // Use only the history known for this result. Later nights cannot
        // retroactively unlock the first recovery for downstream comparisons.
        func qualified(in context: RecoveryStudy) -> Bool {
            guard scope == context.scope, evidence == .available, (0...100).contains(percent),
                  let cycle = cycles.last, context.cycles.starts(with: cycles),
                  cycle.night.wake <= issuedAt, issuedAt <= context.asOf else { return false }
            let snapshot = RecoveryStudy(scope: scope, cycles: cycles, calendar: context.calendar,
                                         asOf: cycle.night.wake)
            return snapshot.timeline()?.progress(for: .recovery, evidence: .available).canShowResult == true
        }
    }

    struct Effort {
        let scope: UUID
        var coverage: DateInterval
        var evidence: CalibrationTimeline.Evidence
        var strain: Double
    }

    struct Goal {
        let changed: Date
        let strain: Double
    }

    struct TargetRule {
        let version: String
        let atZero, atHundred: ClosedRange<Double>
    }

    struct Target {
        let goal: Goal?
        let accumulated: Double?
        var goalRemaining: Double? {
            guard let goal, let accumulated else { return nil }
            return max(0, goal.strain - accumulated)
        }
        var range: ClosedRange<Double>?
        var label, version: String?
        var position: Position? {
            guard let accumulated, let range else { return nil }
            return accumulated < range.lowerBound ? .below : accumulated > range.upperBound ? .above : .within
        }
        enum Position { case below, within, above }
    }

    func target(goal: Goal?, effort: Effort?, recovery: Recovery?, rule: TargetRule?) -> Target {
        let scale = 0.0...21.0
        let manual = goal.flatMap {
            $0.changed <= asOf && calendar.isDate($0.changed, inSameDayAs: asOf) && scale.contains($0.strain) ? $0 : nil
        }
        guard let effort, effort.scope == scope, effort.evidence == .available, scale.contains(effort.strain),
              effort.coverage.start == calendar.startOfDay(for: asOf), effort.coverage.end == asOf
        else { return Target(goal: manual, accumulated: nil) }
        var result = Target(goal: manual, accumulated: effort.strain)
        var setup = CalibrationTimeline.Setup()
        setup.confirmed[.strainTarget] = [.source(.recovery)]
        guard let recovery, recovery.cycles == cycles, recovery.qualified(in: self), let timeline = timeline(),
              timeline.credit(on: asOf, for: .strainTarget) == .recovery,
              let label = timeline.progress(for: .strainTarget, evidence: .accuracyPending, setup: setup).experimentalLabel,
              let rule, !rule.version.isEmpty, scale.contains(rule.atZero.lowerBound),
              scale.contains(rule.atHundred.upperBound), rule.atZero.lowerBound <= rule.atHundred.lowerBound,
              rule.atZero.upperBound <= rule.atHundred.upperBound else { return result }
        func interpolate(_ low: Double, _ high: Double) -> Double {
            let fraction = Double(recovery.percent) / 100
            return (1 - fraction) * low + fraction * high
        }
        let lower = interpolate(rule.atZero.lowerBound, rule.atHundred.lowerBound)
        let upper = interpolate(rule.atZero.upperBound, rule.atHundred.upperBound)
        guard lower <= upper, scale.contains(lower), scale.contains(upper) else { return result }
        result.range = lower...upper
        result.label = label
        result.version = rule.version
        return result
    }
}
