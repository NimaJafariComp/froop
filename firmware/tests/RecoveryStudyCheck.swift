import Foundation

enum RecoveryStudyCheck {
    static func check() {
        typealias Study = RecoveryStudy
        typealias Metric = Study.Metric
        let scope = UUID()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = calendar.date(from: DateComponents(year: 2024, month: 3, day: 10, hour: 12))!
        func cycle(_ age: Int, revision: Int = 0, excluded: Set<CalibrationTimeline.Feature> = [],
                   kind: CalibrationTimeline.Night.Kind = .recovery) -> SleepNeed.Cycle {
            let wake = calendar.date(byAdding: .day, value: -age, to: now.addingTimeInterval(-4 * 3600))!
            let night = CalibrationTimeline.Night(id: String(age), wake: wake, kind: kind, excluded: excluded)
            return .init(night: night, revision: revision, bed: .init(start: wake.addingTimeInterval(-28800), end: wake),
                         zone: calendar.timeZone)
        }
        let cycles = [35, 34, 33, 32, 31, 30, 29, 28, 8, 7, 3, 1, 0].map { cycle($0) }
        func study(_ history: [SleepNeed.Cycle] = cycles, at date: Date = now) -> Study {
            Study(scope: scope, cycles: history, calendar: calendar, asOf: date)
        }
        func row(_ night: SleepNeed.Cycle, sleep: Double = 0.5, rmssd: Double = 60) -> Study.Observation {
            Study.Observation(scope: scope, cycle: night, acceptedAt: night.night.wake, evidence: .available,
                              values: [.sleepFraction: sleep, .restingBPM: 60, .rmssdMS: rmssd,
                                       .breathsPerMinute: 15, .skinCelsius: 33, .oxygenPercent: 98])
        }
        // Deliberately simple fixtures for arithmetic, never a production rule.
        let factors = Dictionary(uniqueKeysWithValues: Metric.allCases.map {
            ($0, Study.Rule.Factor(weight: $0 == .sleepFraction ? 0.5 : 0.1, span: $0 == .sleepFraction ? 0.5 : 10))
        })
        let rule = Study.Rule(version: "synthetic", baseline: .recent28(retentionPerDay: 0.5),
                              minimumPrior: 2, factors: factors)
        let prior = [row(cycle(3)), row(cycle(1))]
        let current = row(cycle(0))
        let rows = prior + [current]
        let sample = study()
        let neutral = sample.recovery(rows, rule: rule)!
        precondition(neutral.percent == 50 && neutral.contributors.count == 6)
        precondition(neutral.label == "Experimental — accuracy pending" && neutral.rule.version == rule.version)
        for (value, percent, band) in [(0.16, 33, Study.Candidate.Band.low), (0.18, 34, .middle),
                                       (0.82, 66, .middle), (0.84, 67, .high)] {
            let score = sample.recovery(prior + [row(cycle(0), sleep: value)], rule: rule)!
            precondition(score.percent == percent && score.band == band)
        }
        let differing = [row(cycle(3), rmssd: 40), row(cycle(1), rmssd: 80), current]
        let weighted = sample.recovery(differing.reversed(), rule: rule)!
        precondition(weighted.contributors[.rmssdMS]?.baseline == 72 && weighted.percent == 45)
        var weekly = rule
        weekly.baseline = .priorWeek
        precondition(sample.recovery(differing, rule: weekly)?.percent == 50)
        let history = cycles.suffix(7).map { row($0) }
        precondition(sample.recovery(history, rule: rule)?.history.count == 5)
        precondition(sample.recovery(history, rule: weekly)?.history.count == 3)
        for metric in Metric.allCases {
            var change = current
            change.values[metric] = nil
            precondition(sample.recovery(prior + [change], rule: rule) == nil)
            change.values[metric] = .nan
            precondition(sample.recovery(prior + [change], rule: rule) == nil)
            change.values[metric] = current.values[metric]! - 0.25
            let points = sample.recovery(prior + [change], rule: rule)!.contributors[metric]!.points
            precondition(metric == .restingBPM ? points > 0 : points < 0)
        }
        var invalid = rule
        invalid.factors[.rmssdMS] = nil
        precondition(sample.recovery(rows, rule: invalid) == nil && sample.recovery(rows, rule: nil) == nil)
        precondition(sample.recovery(rows + [current], rule: rule) == nil)
        precondition(sample.recovery(prior, rule: rule) == nil && sample.recovery([current], rule: rule) == nil)
        precondition(study(Array(cycles.suffix(6))).recovery(rows, rule: rule) == nil)
        precondition(study(Array(cycles.suffix(7))).recovery(rows, rule: rule) != nil)
        precondition(study(cycles + [cycle(0)]).recovery(rows, rule: rule) == nil)
        var late = prior[1]
        late.acceptedAt = current.cycle.night.wake
        precondition(sample.recovery([prior[0], late, current], rule: rule) == nil)
        var unverified = prior[0]
        unverified.evidence = .accuracyPending
        precondition(sample.recovery([unverified, prior[1], current], rule: rule) == nil)
        let changed = cycle(0, revision: 1)
        let edited = study(cycles.dropLast() + [changed])
        precondition(edited.recovery(rows, rule: rule) == nil)
        precondition(edited.recovery(prior + [row(changed, sleep: 1)], rule: rule)?.percent == 75)
        for blocked in [cycle(0, excluded: [.hrv]), cycle(0, kind: .accuracyPending), cycle(0, kind: .sleep)] {
            let context = study(cycles.dropLast() + [blocked])
            precondition(context.recovery(prior + [row(blocked)], rule: rule) == nil)
        }

        let day = calendar.startOfDay(for: now)
        let goal = Study.Goal(changed: day, strain: 12)
        let effort = Study.Effort(scope: scope, coverage: .init(start: day, end: now), evidence: .available, strain: 9)
        let target = Study.TargetRule(version: "fixture", atZero: 4...6, atHundred: 12...14)
        let accepted = Study.Recovery(scope: scope, cycles: cycles, issuedAt: now, evidence: .available, percent: 50)
        func project(_ context: Study = sample, _ recovery: Study.Recovery? = accepted,
                     load: Study.Effort? = effort, manual: Study.Goal? = goal) -> Study.Target {
            context.target(goal: manual, effort: load, recovery: recovery, rule: target)
        }
        let result = project()
        precondition(result.range == 8...10 && result.position == .within && result.goalRemaining == 3)
        precondition(result.label == neutral.label && result.version == target.version)
        precondition(project(manual: .init(changed: now, strain: 8)).goalRemaining == 0)
        precondition(project(manual: .init(changed: now.addingTimeInterval(1), strain: 8)).goal == nil)
        precondition(project(sample, nil).goalRemaining == 3 && project(sample, nil).range == nil)
        precondition(project(load: nil).goal?.strain == 12 && project(load: nil).goalRemaining == nil)
        precondition(project(edited).range == nil)
        for count in 3...5 {
            let history = Array(cycles.suffix(count))
            let qualified = Study.Recovery(scope: scope, cycles: history, issuedAt: now, evidence: .available, percent: 50)
            precondition((project(study(history), qualified).range != nil) == (count >= 4))
        }
        var revised = accepted
        revised.percent = 64
        let narrow = Study.TargetRule(version: "narrow", atZero: 4...4.000000000000001, atHundred: 12.1...12.1)
        let bounds = sample.target(goal: goal, effort: effort, recovery: revised, rule: narrow).range
        precondition(bounds != nil && abs(bounds!.lowerBound - 9.184) < 1e-12)
        revised.percent = 0
        precondition(project(sample, revised).position == .above)
        revised.percent = 100
        precondition(project(sample, revised).position == .below)
        revised.evidence = .accuracyPending
        precondition(project(sample, revised).range == nil)
        var partial = effort
        partial.coverage.end = now.addingTimeInterval(-1)
        precondition(project(load: partial).accumulated == nil && project(load: partial).range == nil)
        partial = effort
        partial.evidence = .accuracyPending
        precondition(project(load: partial).accumulated == nil)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        let fresh = Study.Effort(scope: scope, coverage: .init(start: calendar.startOfDay(for: tomorrow), end: tomorrow),
                                 evidence: .available, strain: 3)
        let rollover = project(study(at: tomorrow), load: fresh)
        precondition(rollover.goal == nil && rollover.accumulated == 3 && rollover.range == nil)
    }
}
