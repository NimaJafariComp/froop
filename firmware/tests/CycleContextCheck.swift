import Foundation

enum CycleContextCheck {
    static func check() {
        typealias Log = CycleContext.Log
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let first = calendar.date(from: DateComponents(year: 2024, month: 3, day: 1))!
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: first)! }
        let now = day(75)
        let scope = UUID(), symptom = UUID()
        let context = CycleContext(scope: scope, calendar: calendar)
        precondition(context.diary(consent: UUID(), asOf: now) == nil)
        precondition(context.stageDay(on: first, consent: UUID(), asOf: now) == nil)
        precondition(context.enableCycle(lengthDays: 0, phaseSupported: true) == nil)
        let grant = context.enableCycle(lengthDays: nil, phaseSupported: true)!
        func log(_ offset: Int, _ value: Log?) {
            precondition(context.set(value, on: day(offset), consent: grant, asOf: now))
        }
        let start = Log(bleeding: .start)
        precondition(!context.set(start, on: day(76), consent: grant, asOf: now))
        log(0, start)
        log(1, Log(bleeding: .continuing, symptoms: [symptom: true]))
        log(3, Log(bleeding: nil, symptoms: [symptom: false]))
        log(23, Log(bleeding: .start, confirmedPreviousStart: first))
        let incomplete = context.diary(consent: grant, asOf: now)!
        precondition(incomplete.progress.action == .logCycle && incomplete.completed.isEmpty)
        precondition(incomplete.logs[day(2)] == nil && incomplete.logs[day(3)]?.symptoms[symptom] == false)
        log(5, Log(bleeding: .absent))
        log(28, Log(bleeding: .absent))
        log(61, Log(bleeding: .start, symptoms: [symptom: true]))
        precondition(context.diary(consent: grant, asOf: now)?.completed.count == 1)
        log(61, Log(bleeding: .start, symptoms: [symptom: true], confirmedPreviousStart: day(23)))
        let diary = context.diary(consent: grant, asOf: now)!
        precondition(diary.progress.canShowResult && diary.completed.count == 2)
        precondition(diary.completed[0].duration == 23 * 86400 - 3600 && diary.completed[1].duration == 38 * 86400)
        let groups = diary.history(of: symptom)
        precondition(groups[0].reported == 1 && groups[0].answered == 2 && groups[1].answered == 0)
        log(23, nil)
        log(24, Log(bleeding: .start, confirmedPreviousStart: first))
        precondition(context.diary(consent: grant, asOf: now)?.completed.count == 1)
        log(61, Log(bleeding: .start, confirmedPreviousStart: day(24)))
        precondition(context.diary(consent: grant, asOf: now)?.completed.last?.start == day(24))
        let expires = calendar.date(byAdding: .month, value: 6, to: day(61))!
        precondition(context.diary(consent: grant, asOf: expires)?.progress.action == .logCycle)
        precondition(context.enableCycle(lengthDays: 28, phaseSupported: false) == grant)
        let unsupported = context.diary(consent: grant, asOf: now)!
        precondition(!unsupported.progress.canShowResult && unsupported.logs.count == diary.logs.count)

        let cycles: [SleepNeed.Cycle] = (1...8).map { index in
            let wake = day(index).addingTimeInterval(8 * 3600)
            let night = CalibrationTimeline.Night(id: String(index), wake: wake, kind: .recovery)
            return .init(night: night, revision: 1, bed: .init(start: day(index), end: wake), zone: calendar.timeZone)
        }
        let inputs = cycles.map {
            CycleContext.Overnight(scope: scope, cycle: $0, received: $0.night.wake, evidence: .available,
                                   asleepSeconds: 25000, rmssdMS: 40, skinCelsius: 32)
        }
        func aligned(_ rows: [CycleContext.Overnight], history: [SleepNeed.Cycle] = cycles) -> CycleContext.Diary {
            context.diary(consent: grant, asOf: now, history: history, inputs: rows)!
        }
        let measured = aligned(inputs)
        precondition(measured.rmssdMS.count == 8 && measured.skinCelsius.count == 2)
        precondition(measured.history(of: symptom)[0].meanSkinCelsius == 32 && measured.logs[day(2)] == nil)
        precondition(aligned(inputs + [inputs[6]]).skinCelsius[day(7)] == nil)
        var pending = inputs
        pending[7].evidence = .accuracyPending
        precondition(aligned(pending).rmssdMS[day(8)] == nil)
        let corrected = SleepNeed.Cycle(night: cycles[7].night, revision: 2, bed: cycles[7].bed, zone: calendar.timeZone)
        precondition(aligned(inputs, history: cycles.dropLast() + [corrected]).rmssdMS[day(8)] == nil)

        let pregnancy = context.declare(.pregnancy(since: day(1), due: nil), asOf: now)!
        precondition(context.diary(consent: grant, asOf: now) == nil && context.setup(at: now).lastCycleLog == nil)
        precondition(context.enableCycle(lengthDays: 28, phaseSupported: true) == nil)
        precondition(context.stageDay(on: day(8), consent: pregnancy, asOf: now)?.progress.action == .complete(.dueDate))
        precondition(context.note("fixture", on: day(8), consent: pregnancy, asOf: now))
        let revised = context.declare(.pregnancy(since: day(5), due: day(65)), asOf: now, replacing: pregnancy)!
        precondition(context.stageDay(on: day(8), consent: pregnancy, asOf: now) == nil)
        precondition(context.stageDay(on: day(4), consent: revised, asOf: now) == nil)
        precondition(context.declare(.postpartum(delivery: day(76)), asOf: now, replacing: revised) == nil)
        var journal = JournalReview(journal: BehaviorJournal())
        let question = journal.journal.questions[0]
        do { try journal.set(.no, for: question, on: day(8), calendar: calendar) }
        catch { preconditionFailure("Synthetic journal setup failed") }
        let entry = context.stageDay(on: day(8), consent: revised, asOf: now, history: cycles, inputs: inputs,
                                     habit: (journal, question))!
        precondition(entry.progress.canShowResult && entry.note == "fixture" && entry.habit == .no)
        precondition(entry.asleepSeconds == 25000 && context.setup(at: now).pregnancyActive)
        var shortNight = cycles[7].night
        shortNight.timeInBed = 3600
        let mismatch = SleepNeed.Cycle(night: shortNight, revision: 1, bed: cycles[7].bed, zone: calendar.timeZone)
        let inconsistent = CycleContext.Overnight(scope: scope, cycle: mismatch, received: shortNight.wake,
                                                 evidence: .available, asleepSeconds: 25000, rmssdMS: 40, skinCelsius: 32)
        precondition(context.stageDay(on: day(8), consent: revised, asOf: now,
                                      history: [mismatch], inputs: [inconsistent])?.asleepSeconds == nil)
        precondition(context.stageDay(on: day(8), consent: revised, asOf: now,
                                      history: cycles, inputs: pending)?.asleepSeconds == nil)
        var base = CalibrationTimeline.Setup()
        base.ageInYears = 32
        let nights = (1...21).map { CalibrationTimeline.Night(id: String($0), wake: day(75 - $0), kind: .recovery) }
        let timeline = CalibrationTimeline(asOf: now, calendar: calendar, nights: nights)
        func progress(_ feature: CalibrationTimeline.Feature) -> CalibrationTimeline.Progress {
            timeline.progress(for: feature, evidence: .available, setup: context.setup(at: now, base: base))
        }
        precondition(!progress(.healthspan).canShowResult && !progress(.cycleInsights).canShowResult)
        precondition(progress(.bloodPressure).phase == .unavailable && progress(.symptomPredictions).phase == .unavailable)
        base.healthspanReenabled = true
        precondition(progress(.healthspan).canShowResult && !progress(.bloodPressure).canShowResult)
        let post = context.declare(.postpartum(delivery: day(8)), asOf: now, replacing: revised)!
        precondition(context.stageDay(on: day(8), consent: post, asOf: now)?.note == nil)
        precondition(context.stageDay(on: day(91), consent: post, asOf: day(91))?.progress.canShowResult == true)
        precondition(context.stageDay(on: day(92), consent: post, asOf: day(92)) == nil)
        precondition(context.diary(consent: grant, asOf: now) == nil)
        let resumed = context.enableCycle(lengthDays: 28, phaseSupported: true)!
        precondition(resumed != grant && context.diary(consent: resumed, asOf: now)?.logs.isEmpty == false)
        context.clearCycle()
        precondition(context.diary(consent: resumed, asOf: now) == nil)
        let fresh = context.enableCycle(lengthDays: 28, phaseSupported: true)!
        precondition(fresh != resumed && context.diary(consent: fresh, asOf: now)?.logs.isEmpty == true)
        precondition(!context.set(start, on: first, consent: resumed, asOf: now))
        base.regularCycleLogged = true
        base.recentSymptomsLogged = true
        precondition(context.set(start, on: first, consent: fresh, asOf: now))
        let refreshed = context.setup(at: now, base: base)
        precondition(!refreshed.regularCycleLogged && !refreshed.recentSymptomsLogged)
        precondition(progress(.symptomPredictions).action == .logCycle)
        precondition(context.note("private fixture", on: day(12), consent: post, asOf: now))
        context.clearStage()
        precondition(context.stageDay(on: day(12), consent: post, asOf: now) == nil)
        precondition(context.setup(at: now).deliveryDate == nil && !context.setup(at: now).pregnancyActive)
        let restart = context.declare(.postpartum(delivery: day(8)), asOf: now)!
        precondition(restart != post && context.stageDay(on: day(12), consent: restart, asOf: now)?.note == nil)
        precondition(journal.response(for: question, on: day(8), calendar: calendar) == .no)
    }
}
