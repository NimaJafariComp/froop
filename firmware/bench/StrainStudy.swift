import Foundation

// B398. Cardiovascular load only. Score a whole interval once, never sum workout scores.
struct StrainStudy {
    let label = "Experimental — accuracy pending"
    let weightedMinutes: Double
    let score: Double

    // Independent reference scale: 24 hours at Edwards weight five.
    fileprivate init?(coverage: WindowCoverage.Summary) {
        guard !coverage.partial, !coverage.overlap, !coverage.exceedsMaximum,
              let minutes = coverage.aerobicLoad, minutes.isFinite, minutes >= 0 else { return nil }
        weightedMinutes = minutes
        score = 21 * min(1, log1p(minutes) / log1p(24 * 60 * 5.0))
    }
}

extension LiveDatabase {
    func experimentalStrain(in window: DateInterval, measuredMaximum: Int) throws -> StrainStudy? {
        guard let coverage = try windowCoverage(in: window, includeIntervals: false, maximum: measuredMaximum)
        else { return nil }
        return StrainStudy(coverage: coverage)
    }
}

// B409. Replay a single wearer's reconciled sleep ledger against the selected
// database. The caller binds the database to the scope. No calibration credit.
struct CycleStudy {
    let scope: UUID
    let cycle: SleepNeed.Cycle
    let sleep: SleepPerformance
    let recovery: RecoveryStudy.Candidate?
    let day: DateInterval
    let strain: StrainStudy?
}

extension LiveDatabase {
    func experimentalCycle(scope: UUID, context: RecoveryStudy,
                           days: [SleepNeed.Day], previousWake: Date, model: SleepNeed.Model?,
                           consistency: SleepPerformance.Fraction?, stress: SleepPerformance.Fraction?,
                           sleepRule: SleepPerformance.Rule?, observations: [RecoveryStudy.Observation],
                           recoveryRule: RecoveryStudy.Rule?, measuredMaximum: Int?) throws -> CycleStudy? {
        let calendar = context.calendar, now = context.asOf
        guard scope == context.scope, days.map(\.cycle) == context.cycles,
              let entry = SleepNeed.replay(days, previousWake: previousWake, model: model, asOf: now)?.last,
              entry.cycle.zone == calendar.timeZone, calendar.isDate(entry.cycle.night.wake, inSameDayAs: now),
              let date = calendar.dateInterval(of: .day, for: now)
        else { return nil }
        // A database pair can straddle the minute edge. Close only minutes for
        // which even the latest admissible second endpoint is already in the past.
        let cutoff = max(date.start, now.addingTimeInterval(-LiveSession.maximumCoverageGap))
        let day = BandReceiptPeriod.observed(date, through: cutoff)
        let sleep = SleepPerformance(entry, consistency: consistency, stress: stress, reviewedRule: sleepRule)
        // The experimental performance score cannot replace a qualified sleep observation.
        let recovery = context.recovery(observations, rule: recoveryRule)
        let strain = try measuredMaximum.flatMap { try experimentalStrain(in: day, measuredMaximum: $0) }
        return CycleStudy(scope: scope, cycle: entry.cycle, sleep: sleep, recovery: recovery, day: day, strain: strain)
    }
}
