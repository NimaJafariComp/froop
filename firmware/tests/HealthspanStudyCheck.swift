import Foundation

enum HealthspanStudyCheck {
    static func check() {
        typealias Study = HealthspanStudy
        typealias Metric = Study.Metric
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let end = calendar.date(from: DateComponents(year: 2024, month: 9, day: 1))!
        let now = end.addingTimeInterval(12 * 3600)
        func day(_ age: Int) -> Date { calendar.date(byAdding: .day, value: -age, to: end)! }
        let scope = UUID()
        var setup = CalibrationTimeline.Setup()
        setup.ageInYears = 40
        let nights = (1...21).map {
            CalibrationTimeline.Night(id: String($0), wake: day($0).addingTimeInterval(8 * 3600), kind: .recovery)
        }
        let targets: [Metric: Double] = [.sleepHours: 8, .consistencyPercent: 80, .steps: 5000,
                                         .zone1To3Minutes: 70, .zone4To5Minutes: 14, .strengthMinutes: 35,
                                         .restingBPM: 60, .aerobicMLPerKgMin: 40]
        // Deliberate fixture coefficients and cutoffs. No production age model.
        var factors = [Metric: Study.Factor]()
        for (metric, target) in targets {
            let periodic = metric == .aerobicMLPerKgMin
            factors[metric] = Study.Factor(domain: 0...10000, target: target, yearsPerUnit: -2,
                                           minimumCoverage: periodic ? 0.1 : 0.8, maximumAgeDays: periodic ? 7 : 1)
        }
        let model = Study.Model(scope: scope, revision: UUID(), reviewed: true, frozenAt: day(220),
                                expires: day(-14), factors: factors, ageToleranceYears: 1, changeToleranceYears: 0.5)
        let rows: [Study.Day] = (1...185).map { age in
            var values = targets
            values[.sleepHours] = age <= 30 ? 7 : 8
            values[.zone1To3Minutes] = 10
            values[.zone4To5Minutes] = 2
            values[.strengthMinutes] = 5
            if !age.isMultiple(of: 7) { values[.aerobicMLPerKgMin] = nil }
            return .init(scope: scope, date: day(age), received: day(age - 1), evidence: .available, values: values)
        }
        func run(_ data: [Study.Day] = rows, history: [CalibrationTimeline.Night] = nights,
                 started: Date = day(200), rule: Study.Model? = model, at date: Date = now) -> Study? {
            Study(scope: scope, asOf: date, started: started, calendar: calendar, nights: history,
                  setup: setup, days: data, model: rule)
        }
        let full = run()!
        precondition(full.horizon.start == day(184) && full.horizon.end == end)
        precondition(full.progress.refresh == .sunday && full.progress.next == nil)
        precondition(full.impacts.count == 8 && full.impacts[.steps]?.observations == 184)
        precondition(full.impacts[.zone1To3Minutes]?.mean == 70 && full.impacts[.strengthMinutes]?.mean == 35)
        precondition(full.impacts[.aerobicMLPerKgMin]?.observations == 26)
        let age = full.age!, pace = full.pace!
        precondition(age.label == "Experimental — accuracy pending" && pace.label == age.label)
        precondition(age.chronologicalYears == 40 && age.reviewFirst == .sleepHours)
        precondition(abs(age.differenceYears - 60.0 / 184) < 1e-12 && age.indexYears == 40 + age.differenceYears)
        precondition(pace.changes[.sleepHours]?.previous == 8 && pace.changes[.sleepHours]?.recent == 7)
        precondition(pace.changeYearsPer30Days == 2 && pace.recentMinusLongTermYears == 2 - age.differenceYears)
        let initial = run(started: day(21))!
        precondition(initial.age != nil && initial.pace == nil && initial.progress.next?.remaining == 69)
        precondition(run(started: day(89))?.progress.next?.remaining == 1)
        precondition(run(started: day(90))?.progress.next == nil)
        precondition(run(started: day(59))?.pace == nil && run(started: day(60))?.pace != nil)
        let short = Array(nights.dropLast())
        let expired = CalibrationTimeline.Night(id: "old", wake: day(31), kind: .recovery)
        precondition(run(history: short + [expired])?.age == nil)
        precondition(run(history: short + [short[0]])?.progress.next?.remaining == 1)
        var excluded = nights
        excluded[0].excluded = [.paceOfAging]
        let limited = run(history: excluded)!
        precondition(limited.age != nil && limited.pace == nil)
        setup.ageInYears = 17
        precondition(run()?.age == nil)
        setup.ageInYears = 18
        setup.pregnancyActive = true
        precondition(run()?.age == nil)
        setup.healthspanReenabled = true
        precondition(run()?.age?.chronologicalYears == 18)
        setup = .init()
        setup.ageInYears = 40

        var edited = rows
        edited[10].values[.steps] = nil
        let partial = run(edited)!
        precondition(partial.age != nil && partial.pace == nil)
        edited = rows
        edited[0].received = now.addingTimeInterval(1)
        precondition(run(edited)?.age == nil)
        edited = rows
        edited[6].evidence = .accuracyPending
        let stale = run(edited)!
        precondition(stale.missing == [.aerobicMLPerKgMin] && stale.progress.action == .checkSignal)
        precondition(stale.age == nil && stale.pace == nil && stale.progress.experimentalLabel == nil)
        edited = rows
        edited[12].scope = UUID()
        precondition(run(edited) == nil && run(rows + [rows[0]]) == nil)
        edited = rows
        edited[4].values[.restingBPM] = .nan
        precondition(run(edited) == nil)
        edited = rows
        for i in 0..<30 { edited[i].values[.sleepHours] = 9 }
        precondition(run(edited)?.pace?.changeYearsPer30Days == -2)
        var altered = model
        altered.reviewed = false
        precondition(run(rule: altered) == nil && run(rule: nil) == nil)
        altered = model
        altered.factors[.restingBPM] = nil
        precondition(run(rule: altered) == nil && run(at: day(-1)) == nil)
        altered = model
        altered.factors[.leanMassPercent] = .init(domain: 1...100, target: 75, yearsPerUnit: -0.1,
                                                 minimumCoverage: 0.1, maximumAgeDays: 7)
        precondition(run(rule: altered)?.missing == [.leanMassPercent])
        edited = rows
        for i in stride(from: 6, to: edited.count, by: 7) { edited[i].values[.leanMassPercent] = 75 }
        precondition(run(edited, rule: altered)?.pace?.changes.count == 9)

        func compare(_ measure: Study.Reference.Measure, value: Double, heldOut: Bool = true,
                     revision: UUID = model.revision, reveal: Date = day(-1),
                     study: Study = full, window: DateInterval? = nil) -> (error: Double, withinLimit: Bool)? {
            let expected = measure == .indexYears ? full.horizon : DateInterval(start: day(60), end: end)
            return study.compare(.init(scope: scope, revision: revision, asOf: now, revealed: reveal,
                                       window: window ?? expected, measure: measure,
                                       value: value, heldOut: heldOut), through: day(-2))
        }
        precondition(compare(.indexYears, value: 40, study: initial) == nil)
        precondition(compare(.changeYearsPer30Days, value: 2, window: full.horizon) == nil)
        precondition(compare(.indexYears, value: age.indexYears - 1)?.withinLimit == true)
        precondition(compare(.changeYearsPer30Days, value: 1.5)?.withinLimit == true)
        precondition(compare(.changeYearsPer30Days, value: -1)?.withinLimit == false)
        precondition(compare(.indexYears, value: 40, heldOut: false) == nil)
        precondition(compare(.indexYears, value: 40, revision: UUID()) == nil)
        precondition(compare(.indexYears, value: 40, reveal: now) == nil)
        precondition(compare(.indexYears, value: 40, reveal: day(-3)) == nil)
    }
}
