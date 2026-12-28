import Foundation

enum SleepNeedCheck {
    static func check() {
        typealias Day = SleepNeed.Day
        typealias Factor = SleepPerformance.Fraction
        let hour = 3600.0
        let opening = Date(timeIntervalSince1970: 8 * hour)
        let end = opening.addingTimeInterval(8 * 86400)
        let model = SleepNeed.Model(version: "fixture", openingDebt: 0, carryFraction: 0.5)
        func day(_ i: Int, hours: Double = 8, nap: Double = 0, load: Double = 0, baseline: Double = 8,
                 revision: Int = 0, zone: TimeZone = .gmt,
                 kind: CalibrationTimeline.Night.Kind = .recovery,
                 exclude: Set<CalibrationTimeline.Feature> = []) -> Day {
            let wake = opening.addingTimeInterval(Double(i) * 86400)
            let bed = DateInterval(start: wake.addingTimeInterval(-10 * hour), end: wake)
            let night = CalibrationTimeline.Night(id: String(i), wake: wake, kind: kind, excluded: exclude)
            let cycle = SleepNeed.Cycle(night: night, revision: revision, bed: bed, zone: zone)
            let naps = nap == 0 ? [] : [DateInterval(start: wake.addingTimeInterval(-16 * hour), duration: nap * hour)]
            return Day(cycle: cycle, asleep: hours * hour, personalGoal: 8 * hour,
                       forecast: .init(frozenAt: bed.start, baseline: baseline * hour, activity: load * hour, naps: naps))
        }
        func replay(_ days: [Day]) -> [SleepNeed.Entry]? {
            SleepNeed.replay(days, previousWake: opening, model: model, asOf: end)
        }
        let days = [day(1, hours: 6, nap: 1, load: 1), day(2), day(3, baseline: 7), day(4), day(5)]
        let rows = replay(days)!
        precondition(replay([])?.isEmpty == true && rows[0].goalShortfall == 2 * hour)
        precondition(rows[0].need == 8 * hour && rows[0].debtAfterWake == 1.5 * hour)
        precondition(rows[1].need == 9.5 * hour && rows[1].debtAfterWake == 0.75 * hour)
        precondition(rows[2].need == 7.75 * hour && rows[2].debtAfterWake == 0)
        precondition(rows[3].need == 8 * hour && rows[3].label != nil)
        let correction = replay([day(1, hours: 9, load: 1, revision: 1), day(2)])!
        precondition(correction[0].debtAfterWake == 0 && correction[1].need == 8 * hour)
        let cold = SleepNeed.replay(days, previousWake: opening, model: nil, asOf: end)!
        precondition(cold[0].goalShortfall == 2 * hour && cold[0].need == nil && cold[0].debtAfterWake == nil)
        var gap = day(2)
        gap.asleep = nil
        for middle in [gap, day(2, kind: .rejected), day(2, kind: .accuracyPending),
                       day(2, kind: .sleep), day(2, exclude: [.sleepNeed])] {
            let result = replay([days[0], middle, day(3)])!
            precondition(result[1].debtAfterWake == nil && result[1].goalShortfall == nil)
            precondition(result[2].need == nil && result[2].goalShortfall == 0)
        }
        precondition(replay([day(1), day(3)])?.last?.need == nil)
        precondition(replay([day(1), day(2, zone: TimeZone(secondsFromGMT: 3600)!)])?.last?.need == nil)
        precondition(replay([day(1), day(1)]) == nil && replay([day(9)]) == nil)
        precondition(replay([day(1, hours: .nan)]) == nil && replay([day(1, nap: 7)]) == nil)
        var bad = day(1)
        let nap = DateInterval(start: opening.addingTimeInterval(hour), duration: hour)
        bad.forecast = .init(frozenAt: bad.cycle.bed.start, baseline: hour, activity: 0, naps: [nap, nap])
        precondition(replay([bad]) == nil)
        bad.forecast = .init(frozenAt: bad.cycle.bed.end, baseline: hour, activity: 0, naps: [])
        precondition(replay([bad])?.first?.need == nil)
        bad.forecast = .init(frozenAt: bad.cycle.bed.start, baseline: 8 * hour, activity: 0, naps: nil)
        precondition(replay([bad])?.first?.need == nil && replay([bad])?.first?.debtAfterWake == 0)

        let wake = days[0].cycle.night.wake
        let nextBed = days[1].cycle.bed.start
        let frozen = wake.addingTimeInterval(8 * hour)
        let daytimeNap = DateInterval(start: wake.addingTimeInterval(5 * hour), duration: hour)
        func projection(_ input: [Day], at now: Date, naps: [DateInterval]? = []) -> Double? {
            let forecast = SleepNeed.Forecast(frozenAt: frozen, baseline: 8 * hour, activity: hour, naps: naps)
            return SleepNeed.project(input, previousWake: opening, model: model, forecast: forecast,
                                     asOf: now, before: nextBed)?.need
        }
        precondition(projection([days[0]], at: frozen, naps: [daytimeNap]) == 9.5 * hour)
        precondition(projection([days[0]], at: frozen) == 10.5 * hour)
        precondition(projection([days[0]], at: frozen, naps: nil) == nil)
        precondition(projection([days[0]], at: frozen.addingTimeInterval(-1)) == nil)
        precondition(projection([days[0]], at: nextBed) == nil)
        precondition(projection([days[0]], at: frozen, naps: [.init(start: frozen, duration: 1)]) == nil)
        precondition(projection([day(1, kind: .sleep)], at: frozen) == nil)
        precondition(projection([days[0], days[1]], at: frozen) == nil)

        let rule = SleepPerformance.Rule(version: "fixture", adequacy: 0.25, consistency: 0.25,
                                         efficiency: 0.25, lowStress: 0.25)
        let timing = Factor(cycles: rows[4].consistencyWindow, value: 0.6)
        let stress = Factor(cycles: [rows[4].cycle], value: 0.2)
        func summary(_ row: SleepNeed.Entry) -> SleepPerformance {
            SleepPerformance(row, consistency: timing, stress: stress, reviewedRule: rule)
        }
        let result = summary(rows[4])
        precondition(result.adequacy == 1 && result.efficiency == 0.8 && result.score == 0.8)
        precondition(result.ruleVersion == rule.version && result.label != nil)
        precondition(summary(cold[4]).adequacy == nil && summary(cold[4]).efficiency == 0.8 && summary(cold[4]).score == nil)
        precondition(SleepPerformance(rows[4], consistency: timing, stress: stress, reviewedRule: nil).score == nil)
        precondition(SleepPerformance(rows[4], consistency: timing, stress: nil, reviewedRule: rule).score == nil)
        precondition(SleepPerformance(rows[4], consistency: nil, stress: stress, reviewedRule: rule).score == nil)
        let invalid = SleepPerformance.Rule(version: "zero", adequacy: 0, consistency: 0.25,
                                            efficiency: 0.25, lowStress: 0.5)
        precondition(SleepPerformance(rows[4], consistency: timing, stress: stress, reviewedRule: invalid).score == nil)
        let invalidStress = Factor(cycles: [rows[4].cycle], value: .nan)
        precondition(SleepPerformance(rows[4], consistency: timing, stress: invalidStress, reviewedRule: rule).score == nil)
        let first = SleepPerformance(rows[0], consistency: Factor(cycles: [rows[0].cycle], value: 1),
                                     stress: Factor(cycles: [rows[0].cycle], value: 0), reviewedRule: rule)
        precondition(first.label != nil && first.adequacy == 0.75 && first.consistency == nil && first.score == nil)
        let edited = replay(Array(days.prefix(4)) + [day(5, hours: 7, revision: 1)])!.last!
        precondition(summary(edited).adequacy == 0.875 && summary(edited).efficiency == 0.7)
        precondition(summary(edited).consistency == nil && summary(edited).stress == nil && summary(edited).score == nil)
        var changed = days
        changed[1] = day(2, revision: 1)
        let stale = summary(replay(changed)!.last!)
        precondition(stale.consistency == nil && stale.stress == 0.2 && stale.efficiency == 0.8 && stale.score == nil)

        func part(_ offset: Double, _ duration: Double) -> DateInterval {
            .init(start: wake.addingTimeInterval(-offset * hour), duration: duration * hour)
        }
        func split(_ parts: [DateInterval], inBed: Double = 8, sleep: Double = 6, fence: Double = 11) -> Day {
            var night = days[0].cycle.night
            night.timeInBed = inBed * hour
            let cycle = SleepNeed.Cycle(night: night, revision: 0, bed: part(5, 5), zone: .gmt, earlier: parts)
            return Day(cycle: cycle, asleep: sleep * hour, personalGoal: nil,
                       forecast: .init(frozenAt: part(fence, 1).start, baseline: 8 * hour, activity: 0, naps: []))
        }
        let parts = [part(11, 1), part(9, 2)]
        let splitRow = replay([split(parts)])!.first!
        precondition(splitRow.need == 8 * hour && summary(splitRow).efficiency == 0.75)
        precondition(replay([split(parts, inBed: 11)]) == nil && replay([split(parts, sleep: 9)]) == nil)
        precondition(replay([split(parts, fence: 9)])!.first!.need == nil)
        precondition(replay([split(parts.reversed())]) == nil && replay([split([part(7, 3)])]) == nil)
        precondition(replay([split([part(25, 3)])]) == nil)
        let resplit = replay([split(parts)] + days.dropFirst())!.last!
        precondition(summary(resplit).consistency == nil && summary(resplit).stress == 0.2)
        let missing = replay(Array(days.prefix(4)) + [day(5, exclude: [.sleepEfficiency])])!.last!
        let partial = SleepPerformance(missing, consistency: .init(cycles: missing.consistencyWindow, value: 0.6),
                                       stress: .init(cycles: [missing.cycle], value: 0.2), reviewedRule: rule)
        precondition(partial.efficiency == nil && partial.adequacy == 1 && partial.consistency == 0.6 && partial.score == nil)
    }
}
