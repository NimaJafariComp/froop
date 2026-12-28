import Foundation

enum StressSummaryCheck {
    static func check() {
        typealias S = StressSummary
        typealias Night = CalibrationTimeline.Night
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let start = calendar.date(from: DateComponents(year: 2024, month: 3, day: 10))!
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        func span(_ a: Double, _ b: Double) -> DateInterval { DateInterval(start: at(a), end: at(b)) }
        func sample(_ a: Double, _ b: Double, _ level: S.Span.Level, workout: Bool = false,
                    evidence: CalibrationTimeline.Evidence = .available, id: Int = 7,
                    delay: Double = 0, sleep: Bool = true) -> S.Sample {
            let value = level == .high ? 3.0 : level == .moderate ? 1.5 : 0.5
            return S.Sample(recordingID: id, span: .init(time: span(a, b), value: value, level: level,
                                                       workout: workout),
                            evidence: evidence, received: at(b + delay), sleepEligible: sleep)
        }
        let history = (1...4).map { Night(id: String($0), wake: at(-Double($0) * 86400), kind: .recovery) }
        let cutoff = at(19 * 3600) // 20:00 after the spring transition.
        func study(_ rows: [S.Sample], asOf: Date? = nil, nights: [Night]? = nil, zone: TimeZone? = nil) -> S {
            var local = calendar
            if let zone { local.timeZone = zone }
            return S(recordingID: 7, samples: rows, nights: nights ?? history, calendar: local, asOf: asOf ?? cutoff)
        }

        let rows = [sample(-10, 20, .low), sample(20, 30, .high, workout: true), sample(40, 60, .moderate),
                    sample(60, 70, .high, evidence: .accuracyPending), sample(70, 80, .low, id: 3),
                    sample(80, 90, .low, delay: 11), sample(90, 110, .low)]
        let partial = study(rows + [rows[0]], asOf: at(100)).day(containing: start)!
        precondition(partial.total.duration == 50 && partial.trace.missing == 50)
        precondition(partial.total.mean == 1.4 && partial.activity.seconds[.high] == 10)
        precondition(partial.nonActivity.duration == 40 && partial.nonActivity.mean == 1)
        precondition(study(rows, asOf: at(101)).day(containing: start)?.total.duration == 60)
        precondition(study(rows + [sample(5, 15, .low)]).day(containing: start) == nil)
        precondition(study(rows + [sample(20, 30, .low)]).day(containing: start) == nil)
        precondition(study([], asOf: at(86400)).day(containing: start)?.trace.missing == 23 * 3600)
        precondition(study([]).day(containing: start)?.progress.canShowResult == false)
        precondition(study([]).day(containing: at(86400)) == nil)

        let full = [sample(0, 19 * 3600, .low)]
        let today = study(full).day(containing: start)!
        func rule(enabled: Bool = true, permitted: Bool = true, minute: Int = 1200,
                  quiet: (Int, Int)? = (1320, 420)) -> S.Reminder {
            S.Reminder(enabled: enabled, permitted: permitted, minuteOfDay: minute, quiet: quiet,
                       cooldown: 86400, maximumAge: 60, minimumCoverage: 0.8)
        }
        func eligible(_ day: S.Day, _ setting: S.Reminder, previous: Date? = nil) -> Bool {
            day.reminderEligible(setting, now: cutoff, lastIssued: previous)
        }
        precondition(eligible(today, rule()) && eligible(today, rule(), previous: cutoff.addingTimeInterval(-86400)))
        precondition(!eligible(today, rule(), previous: cutoff.addingTimeInterval(-23 * 3600)))
        precondition(!eligible(today, rule(), previous: cutoff))
        precondition(!eligible(today, rule(enabled: false)) && !eligible(today, rule(permitted: false)))
        precondition(!eligible(today, rule(minute: 1199)) && !eligible(today, rule(quiet: (1200, 60))))
        precondition(!eligible(today, rule(quiet: (1100, 1201))) && eligible(today, rule(quiet: (1100, 1200))))
        precondition(!eligible(study(full, nights: Array(history.prefix(3))).day(containing: start)!, rule()))
        precondition(!eligible(study([sample(0, 19 * 3600 - 61, .low)]).day(containing: start)!, rule()))
        precondition(!eligible(study([sample(19 * 3600 - 60, 19 * 3600, .low)]).day(containing: start)!, rule()))
        let otherZone = study(full, zone: .gmt).day(containing: cutoff)!
        precondition(!eligible(otherZone, rule()) && eligible(otherZone, rule(minute: 180, quiet: nil)))
        let fall = calendar.date(from: DateComponents(year: 2024, month: 11, day: 3))!
        let second = fall.addingTimeInterval(9000)
        let fallRow = S.Sample(recordingID: 7, span: .init(time: .init(start: fall, end: second),
                               value: 1.5, level: .moderate, workout: false), evidence: .available,
                               received: second, sleepEligible: false)
        let repeated = study([fallRow], asOf: second).day(containing: fall)!
        let repeatedRule = S.Reminder(enabled: true, permitted: true, minuteOfDay: 90, quiet: nil,
                                      cooldown: 0, maximumAge: 60, minimumCoverage: 1)
        precondition(repeated.reminderEligible(repeatedRule, now: second, lastIssued: nil))
        precondition(!repeated.reminderEligible(repeatedRule, now: second, lastIssued: second.addingTimeInterval(-3600)))

        func epoch(_ a: Double, _ b: Double, _ score: SleepMetrics.Epoch.Score, id: Int = 7) -> SleepMetrics.Epoch {
            .init(recordingID: id, interval: span(a, b), score: score)
        }
        let scored = [epoch(-10, 20, .asleepWithoutStage), epoch(20, 40, .qualified(.awake)),
                      epoch(40, 80, .qualified(.deep)), epoch(80, 100, .qualified(.rem))]
        let trace = [sample(-20, 60, .low), sample(60, 100, .high)]
        func cycle(_ bed: DateInterval, revision: Int = 0, earlier: [DateInterval] = []) -> SleepNeed.Cycle {
            .init(night: Night(id: "current", wake: bed.end, kind: .recovery), revision: revision,
                  bed: bed, zone: calendar.timeZone, earlier: earlier)
        }
        let current = cycle(span(0, 100))
        let first = study(trace, nights: [current.night]).night(current, epochs: scored)!
        precondition(first.progress.phase == .personalizing && first.highFraction == 0.5)
        precondition(first.awake == 20 && first.observed.duration == 80 && first.observed.mean == 1.75)
        let edited = cycle(span(10, 80), revision: 1)
        let conflict = study(trace, nights: [current.night, edited.night])
        precondition(conflict.night(edited, epochs: scored) == nil && conflict.night(current, epochs: scored) == nil)
        let expired = sample(60, 100, .high, evidence: .expired, delay: 1)
        for rows in [trace + [expired], [expired] + trace] {
            let revoked = study(rows, nights: [current.night])
            precondition(revoked.night(current, epochs: scored) == nil && revoked.day(containing: start) == nil)
        }
        let prior = Array(history.prefix(2))
        let revised = study(trace, nights: prior + [edited.night])
        precondition(revised.night(current, epochs: scored) == nil)
        let result = revised.night(edited, epochs: scored)!
        precondition(result.progress.phase == .ready && result.highFraction == 0.4 && result.observed.duration == 50)
        let split = cycle(span(60, 100), revision: 2, earlier: [span(0, 20)])
        let splitResult = study(trace, nights: [split.night]).night(split, epochs: scored)!
        precondition(splitResult.observed.duration == 60 && splitResult.highFraction == 2.0 / 3)
        let run = study(trace, nights: [current.night])
        let overlap = study(trace + [sample(30, 50, .high, workout: true)], nights: [current.night])
        precondition(overlap.night(current, epochs: scored) == nil)
        let gap = run.night(current, epochs: Array(scored.dropLast()))!
        precondition(gap.unscored == 20 && gap.unmatched == 0 && gap.highFraction == nil)
        precondition(run.night(current, epochs: scored.reversed()) == nil)
        precondition(run.night(current, epochs: [epoch(0, 100, .asleepWithoutStage, id: 8)]) == nil)
        for invalid in [sample(60, 100, .high, workout: true), sample(60, 100, .high, sleep: false),
                        sample(60, 100, .high, evidence: .accuracyPending)] {
            let sparse = study([trace[0], invalid], nights: [current.night]).night(current, epochs: scored)!
            precondition(sparse.unmatched == 40 && sparse.observed.duration == 40 && sparse.highFraction == nil)
        }
    }
}
