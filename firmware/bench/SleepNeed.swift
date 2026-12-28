import Foundation

// B242 · F41. Rebuild one wearer's reconciled, qualified MG cycles in order after any edit.
// All durations are seconds. No default user goal, baseline, load conversion or decay.
struct SleepNeed {
    struct Cycle: Equatable {
        let night: CalibrationTimeline.Night
        let revision: Int
        let bed: DateInterval
        let zone: TimeZone
        var earlier: [DateInterval] = [] // Reviewed F36 parts, pinned to the whole cycle revision.
        var onset: Date { earlier.first?.start ?? bed.start }
        var inBed: TimeInterval { earlier.reduce(bed.duration) { $0 + $1.duration } }

        func ordered(after wake: Date) -> Bool {
            var cursor = wake
            for part in earlier + [bed] {
                guard part.start >= cursor, part.duration > 0 else { return false }
                cursor = part.end
            }
            return true
        }
    }

    struct Forecast {
        let frozenAt: Date
        let baseline, activity: TimeInterval // Independently supplied from prior patterns and load.
        let naps: [DateInterval]? // Verified asleep spans since last wake. Empty means observed none.

        fileprivate func amounts(since wake: Date, debt: TimeInterval) -> (gross: Double, need: Double?)? {
            let gross = baseline + activity + debt
            guard frozenAt >= wake, baseline > 0, activity >= 0, gross.isFinite else { return nil }
            guard let naps else { return (gross, nil) }
            var cursor = wake, credit = 0.0
            for nap in naps {
                guard nap.start >= cursor, nap.duration > 0, nap.end <= frozenAt else { return nil }
                credit += nap.duration
                cursor = nap.end
            }
            return (gross, max(0, gross - credit))
        }
    }

    struct Day {
        let cycle: Cycle
        var asleep: TimeInterval? // Nil for gaps, diary-only or unqualified sleep.
        var personalGoal: TimeInterval?
        var forecast: Forecast?
    }

    struct Model {
        let version: String
        let openingDebt, carryFraction: Double
    }

    struct Entry {
        let cycle: Cycle
        let goalShortfall: TimeInterval?
        let need, debtAfterWake: TimeInterval?
        let modelVersion: String?
        let label: String?
        fileprivate let asleep: TimeInterval?
        fileprivate let timeline: CalibrationTimeline
        let consistencyWindow: [Cycle]
    }

    // Latest complete cycle only. A forecast never creates a recovery or updates the ledger.
    static func project(_ days: [Day], previousWake: Date, model: Model, forecast: Forecast,
                        asOf: Date, before bedtime: Date) -> (need: TimeInterval, label: String)? {
        guard forecast.frozenAt <= asOf, asOf < bedtime, bedtime < .distantFuture,
              let last = replay(days, previousWake: previousWake, model: model, asOf: asOf)?.last,
              let label = last.label, let debt = last.debtAfterWake,
              let nextWake = last.timeline.calendar.date(byAdding: .day, value: 1, to: last.cycle.night.wake),
              bedtime < nextWake,
              let need = forecast.amounts(since: last.cycle.night.wake, debt: debt)?.need else { return nil }
        return (need, label)
    }

    // previousWake bounds the first nap window. The caller owns the opening balance at that wake.
    static func replay(_ days: [Day], previousWake: Date, model: Model?, asOf: Date) -> [Entry]? {
        guard previousWake > .distantPast, previousWake <= asOf, asOf < .distantFuture else { return nil }
        if let model {
            guard !model.version.isEmpty, (0...1).contains(model.carryFraction),
                  model.openingDebt.isFinite, model.openingDebt >= 0 else { return nil }
        }
        var result = [Entry]()
        var seen = Set<String>()
        var debt = model?.openingDebt, previous = previousWake
        var calendar = Calendar(identifier: .gregorian)
        for day in days {
            let cycle = day.cycle, night = cycle.night
            guard !night.id.isEmpty, seen.insert(night.id).inserted, cycle.revision >= 0,
                  night.kind != .nap, cycle.ordered(after: previous),
                  cycle.bed.end == night.wake, night.wake <= asOf,
                  night.timeInBed.map({ $0 == cycle.inBed }) ?? true,
                  day.asleep.map({ (0...cycle.inBed).contains($0) }) ?? true,
                  day.personalGoal.map({ $0 > 0 && $0.isFinite }) ?? true else { return nil }
            calendar.timeZone = cycle.zone
            // A skipped local day or a zone change needs a reviewed opening balance.
            if calendar.dateComponents([.day], from: calendar.startOfDay(for: previous),
                                       to: calendar.startOfDay(for: night.wake)).day != 1 ||
                result.last.map({ $0.cycle.zone != cycle.zone }) == true {
                debt = nil
            }
            let window = result.suffix(4).map(\.cycle) + [cycle]
            let timeline = CalibrationTimeline(asOf: night.wake, calendar: calendar, nights: window.map(\.night))
            let label = timeline.progress(for: .sleepNeed, evidence: .accuracyPending).experimentalLabel
            let asleep = night.kind == .recovery ? day.asleep : nil
            var shortfall, need, closing: TimeInterval?
            if label != nil, let asleep, let goal = day.personalGoal { shortfall = max(0, goal - asleep) }
            if label != nil, let model, let debt, let forecast = day.forecast,
               forecast.frozenAt >= previous, forecast.frozenAt <= cycle.onset {
                guard let amounts = forecast.amounts(since: previous, debt: debt) else { return nil }
                need = amounts.need
                // Naps affect the target only. A missing main sleep never adds a night of debt.
                if let asleep { closing = model.carryFraction * max(0, amounts.gross - asleep) }
            }
            result.append(Entry(cycle: cycle, goalShortfall: shortfall, need: need, debtAfterWake: closing,
                                modelVersion: model?.version, label: label, asleep: asleep, timeline: timeline,
                                consistencyWindow: window))
            debt = closing
            previous = night.wake
        }
        return result
    }
}

// F43. Use one edited cycle across all factors. Higher activation reduces the score.
struct SleepPerformance {
    struct Fraction {
        let cycles: [SleepNeed.Cycle]
        let value: Double // Independently qualified, normalized to 0...1 with full coverage.
    }

    struct Rule {
        let version: String
        let adequacy, consistency, efficiency, lowStress: Double
    }

    let adequacy, consistency, efficiency, stress: Double?
    let score: Double?
    let ruleVersion, label: String?

    init(_ entry: SleepNeed.Entry, consistency: Fraction?, stress: Fraction?, reviewedRule: Rule?) {
        func eligible(_ feature: CalibrationTimeline.Feature) -> Bool {
            entry.timeline.progress(for: feature, evidence: .accuracyPending).experimentalLabel != nil
        }
        func valid(_ input: Fraction?, _ feature: CalibrationTimeline.Feature) -> Double? {
            let expected = feature == .sleepConsistency ? entry.consistencyWindow : [entry.cycle]
            guard let input, input.cycles == expected, (0...1).contains(input.value), eligible(feature)
            else { return nil }
            return input.value
        }
        label = entry.timeline.progress(for: .sleepInsights, evidence: .accuracyPending).experimentalLabel
        if let need = entry.need, need > 0, let asleep = entry.asleep {
            adequacy = min(1, asleep / need)
        } else { adequacy = nil }
        self.consistency = valid(consistency, .sleepConsistency)
        efficiency = eligible(.sleepEfficiency) ? entry.asleep.map { $0 / entry.cycle.inBed } : nil
        self.stress = valid(stress, .sleepStress)
        guard label != nil, let rule = reviewedRule, !rule.version.isEmpty,
              let adequacy, let timing = self.consistency, let efficiency, let activation = self.stress,
              [rule.adequacy, rule.consistency, rule.efficiency, rule.lowStress].allSatisfy({ $0 > 0 && $0 <= 1 }),
              abs(rule.adequacy + rule.consistency + rule.efficiency + rule.lowStress - 1) < 1e-12 else {
            score = nil
            ruleVersion = nil
            return
        }
        ruleVersion = rule.version
        score = min(1, adequacy * rule.adequacy + timing * rule.consistency +
                    efficiency * rule.efficiency + (1 - activation) * rule.lowStress)
    }
}
