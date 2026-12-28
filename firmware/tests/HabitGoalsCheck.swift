import Foundation

enum HabitGoalsCheck {
    static func check() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let day = calendar.date(from: DateComponents(year: 2024, month: 3, day: 10))!
        let next = calendar.date(byAdding: .day, value: 1, to: day)!
        var questions = BehaviorJournal()
        let water = try questions.define(prompt: "Any water?", unit: "mL", requiresAmount: true)
        let protein = try questions.define(prompt: "Any protein?", unit: "g", requiresAmount: true)
        let medication = try questions.define(prompt: "Log GLP-1 use?", unit: nil, requiresAmount: false)
        var journal = JournalReview(journal: questions)
        var goals = HabitGoals.Targets(hydrationML: (600, water), proteinGrams: (20, protein), strengthSets: 2, steps: 100)
        let selected = UUID()
        func read(on date: Date = day, now: Date = next, consent: Bool = true, context: Bool = true,
                  records: [RunRecord] = [], source: UUID? = selected, log: HabitGoals.StepLog? = nil) -> HabitGoals? {
            HabitGoals(on: date, asOf: now, calendar: calendar, consent: consent, targets: goals,
                       journal: journal, medicationQuestion: context ? medication : nil,
                       records: records, selectedMG: source, stepLog: log)
        }
        func answer(_ question: BehaviorJournal.Question, _ response: JournalReview.Response) throws {
            try journal.set(response, for: question, on: day, calendar: calendar)
        }
        let empty = read()!
        precondition(empty.medication == .missing && empty.companion.action == .complete(.loggedMedication))
        precondition(empty.hydrationML?.met == nil && empty.strengthSets?.logged == nil && empty.steps?.logged == nil)
        precondition(read(consent: false) == nil && read(on: next, now: day) == nil)
        try answer(water, .yes(amount: 610))
        try answer(protein, .no)
        precondition(read()?.hydrationML?.met == true && read()?.proteinGrams?.logged == 0)
        precondition(read()?.proteinGrams?.met == false && read(on: next)?.hydrationML?.logged == nil)
        try answer(medication, .yes(amount: nil))
        precondition(read()?.companion.canShowResult == true)
        let plain = read(context: false)!
        precondition(plain.medication == nil && !plain.companion.canShowResult && plain.hydrationML?.met == true)
        for response: JournalReview.Response in [.no, .declined, .missing] {
            try answer(medication, response)
            precondition(read()?.medication == response && read()?.companion.canShowResult == false)
        }
        try answer(protein, .declined)
        try answer(water, .yes(amount: 510))
        precondition(read()?.proteinGrams?.logged == nil && read()?.hydrationML?.met == false)
        goals.hydrationML = (500, water)
        precondition(read()?.hydrationML?.met == true)
        goals.hydrationML = (500, protein)
        precondition(read() == nil)
        goals.hydrationML = nil
        precondition(read()?.hydrationML == nil)

        let set = StrengthSet(exercise: "Press", reps: "6", unit: .bodyweight, weight: "")!
        func workout(_ start: Date, _ sets: [StrengthSet]) -> RunRecord {
            var effort = RunEffort(zones: nil)
            effort.receive(bpm: 100, elapsed: 0, startsSegment: false)
            effort.receive(bpm: 105, elapsed: 1, startsSegment: false)
            return RunRecord(start: start, end: start.addingTimeInterval(10), seconds: 10, source: .timer,
                             effort: effort, sportHistory: [.strength], strengthSets: sets)
        }
        let original = workout(day, [set]), edited = workout(day, [set, set.repeated()])
        precondition(read(records: [original, original])?.strengthSets?.logged == 1)
        precondition(read(records: [edited])?.strengthSets?.met == true)
        precondition(read(records: [original, edited])?.strengthSets?.logged == nil)
        precondition(read(records: [workout(day, [set, set])])?.strengthSets?.logged == nil)
        precondition(read(records: [original, workout(day.addingTimeInterval(60), [set])])?.strengthSets?.logged == nil)
        let overnight = workout(day.addingTimeInterval(-5), [set.repeated()])
        precondition(read(records: [overnight, original])?.strengthSets?.logged == nil)
        precondition(read(now: day, records: [edited])?.strengthSets?.logged == nil)
        precondition(read(on: next, records: [edited])?.strengthSets?.logged == nil)

        // Synthetic type 41 only. Cover every second of a 23-hour civil day.
        func reports(_ rise: Int) -> [CompactReport] {
            (0...23 * 3600).map { second in
                .steps(index: UInt32(second), seconds: UInt32(day.timeIntervalSince1970) + UInt32(second),
                       auxiliary: 0, counter: UInt16(min(second, rise)), status: 1)
            }
        }
        let full = reports(100)
        func snapshot(_ input: [CompactReport], received: Date = next,
                      evidence: CalibrationTimeline.Evidence = .available) -> HabitGoals.StepLog? {
            HabitGoals.StepLog(source: selected, on: day, calendar: calendar,
                               received: received, qualification: evidence, runs: [input])
        }
        let log = snapshot(full)!
        precondition(read(log: log)?.steps?.met == true && read(log: log)?.steps?.logged == 100)
        precondition(read(source: nil, log: log)?.steps?.met == nil && read(source: UUID(), log: log)?.steps?.met == nil)
        precondition(read(now: next.addingTimeInterval(-1), log: log)?.steps?.logged == nil)
        precondition(read(on: next, now: next.addingTimeInterval(86400), log: log)?.steps?.logged == nil)
        let local = calendar.timeZone
        calendar.timeZone = TimeZone(identifier: "America/Vancouver")!
        precondition(read(log: log)?.steps?.logged == nil)
        calendar.timeZone = local
        let pending = snapshot(full, evidence: .accuracyPending)!
        let candidate = read(log: pending)!
        precondition(candidate.steps?.logged == nil && candidate.experimentalSteps?.count == 100)
        precondition(candidate.experimentalSteps?.label == "Experimental — accuracy pending")
        precondition(read(source: nil, log: pending)?.experimentalSteps == nil)
        let unverified = read(log: snapshot(full, evidence: .unverified))!
        precondition(unverified.steps?.logged == nil && unverified.experimentalSteps == nil)
        precondition(snapshot(full, received: next.addingTimeInterval(-1)) == nil)
        let zero = read(log: snapshot(reports(0)))!
        precondition(zero.steps?.logged == 0 && zero.steps?.met == false)
        var interrupted = full
        for fraction: UInt16 in [32768, .max] {
            interrupted[300] = .steps(index: 300, seconds: UInt32(day.timeIntervalSince1970) + 300,
                                      auxiliary: fraction, counter: 100, status: 1)
            precondition(snapshot(interrupted) == nil)
        }
        interrupted.remove(at: 300)
        precondition(snapshot(interrupted) == nil)
        goals = .init(steps: 0)
        precondition(read() == nil)
        goals = .init()
        precondition(read() == nil)
    }
}
