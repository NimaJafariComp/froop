import Foundation

// B290 · F74. Rebuild one consented local day from the owner's current goal and log snapshots.
struct HabitGoals {
    struct Targets {
        var hydrationML, proteinGrams: (target: Double, question: BehaviorJournal.Question)?
        var strengthSets, steps: Int?
    }

    struct Progress<Value: Comparable> {
        let target: Value
        let logged: Value?
        var met: Bool? { logged.map { $0 >= target } }
    }

    struct StepLog {
        let source: UUID
        let day: DateInterval
        let zone: TimeZone
        let received: Date
        let qualification: CalibrationTimeline.Evidence
        fileprivate let count: Int

        #if os(macOS) || (DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator))
        init?(source: UUID, on date: Date, calendar: Calendar, received: Date,
              qualification: CalibrationTimeline.Evidence, runs: [[CompactReport]]) {
            guard date > .distantPast, date < .distantFuture, received < .distantFuture,
                  let day = calendar.dateInterval(of: .day, for: date), day.end <= received,
                  let count = StepDay(containing: date, calendar: calendar, runs: runs)?.completeChange
            else { return nil }
            self.source = source
            self.day = day
            zone = calendar.timeZone
            self.received = received
            self.qualification = qualification
            self.count = count
        }
        #endif
    }

    let hydrationML, proteinGrams: Progress<Double>?
    let strengthSets, steps: Progress<Int>?
    let experimentalSteps: (count: Int, label: String)?
    let medication: JournalReview.Response?
    let companion: CalibrationTimeline.Progress

    init?(on date: Date, asOf: Date, calendar: Calendar, consent: Bool,
          targets: Targets, journal: JournalReview, medicationQuestion: BehaviorJournal.Question?,
          records: [RunRecord], selectedMG: UUID?, stepLog: StepLog?) {
        guard consent, date > .distantPast, date < .distantFuture,
              asOf > .distantPast, asOf < .distantFuture,
              let day = calendar.dateInterval(of: .day, for: date), day.start <= asOf,
              targets.hydrationML != nil || targets.proteinGrams != nil ||
                targets.strengthSets != nil || targets.steps != nil,
              targets.strengthSets.map({ $0 > 0 }) ?? true, targets.steps.map({ $0 > 0 }) ?? true,
              medicationQuestion?.unit == nil else { return nil }

        func intake(_ goal: (target: Double, question: BehaviorJournal.Question)?, unit: String) -> Progress<Double>? {
            guard let goal, goal.target.isFinite, goal.target > 0, goal.question.unit == unit else { return nil }
            let amount: Double?
            switch journal.response(for: goal.question, on: date, calendar: calendar) {
            case .no: amount = 0
            case .yes(let value): amount = value.flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
            case .missing, .declined: amount = nil
            }
            return Progress(target: goal.target, logged: amount)
        }
        hydrationML = intake(targets.hydrationML, unit: "mL")
        proteinGrams = intake(targets.proteinGrams, unit: "g")
        guard targets.hydrationML == nil || hydrationML != nil,
              targets.proteinGrams == nil || proteinGrams != nil else { return nil }

        strengthSets = targets.strengthSets.map {
            Progress(target: $0, logged: Self.setCount(records, day: day, asOf: asOf))
        }
        let timeline = CalibrationTimeline(asOf: asOf, calendar: calendar)
        var count: Int?
        if targets.steps != nil, let stepLog, stepLog.source == selectedMG, stepLog.day == day,
           stepLog.zone == calendar.timeZone, stepLog.received <= asOf {
            let status = timeline.progress(for: .steps, evidence: stepLog.qualification)
            if status.canShowResult { count = stepLog.count }
            experimentalSteps = status.experimentalLabel.map { (stepLog.count, $0) }
        } else {
            experimentalSteps = nil
        }
        steps = targets.steps.map { Progress(target: $0, logged: count) }

        // A separately enabled, owner-bound yes/no entry is the only source of companion context.
        medication = medicationQuestion.map { journal.response(for: $0, on: date, calendar: calendar) }
        var setup = CalibrationTimeline.Setup()
        if medicationQuestion != nil { setup.confirmed[.glpCompanion] = [.featureEnabled] }
        if medication == .yes(amount: nil) { setup.confirmed[.glpCompanion, default: []].insert(.loggedMedication) }
        companion = timeline.progress(for: .glpCompanion, evidence: .available, setup: setup)
    }

    private static func setCount(_ records: [RunRecord], day: DateInterval, asOf: Date) -> Int? {
        var sessions = [Date: RunRecord]()
        for record in records where record.end > day.start && record.start < day.end && record.end <= asOf {
            guard record.valid, sessions[record.id] == nil || sessions[record.id] == record else { return nil }
            sessions[record.id] = record
        }
        // Untimed sets spanning midnight cannot be assigned to either date.
        var sets = [StrengthSet]()
        for session in sessions.values {
            guard let logged = session.strengthSets else { continue }
            guard session.start >= day.start, session.end <= day.end else { return nil }
            sets += logged
        }
        return !sets.isEmpty && StrengthSet.valid(sets) ? sets.count : nil
    }
}
