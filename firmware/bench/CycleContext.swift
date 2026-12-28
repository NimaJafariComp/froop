import Foundation

// B274 · F61/F62. Private, in-memory context for a single wearer and local calendar.
// A new consent token after removal prevents delayed edits from restoring cleared data.
final class CycleContext {
    enum Bleeding { case start, continuing, absent }

    struct Log {
        var bleeding: Bleeding?
        var symptoms: [UUID: Bool] = [:] // Missing is unanswered.
        var confirmedPreviousStart: Date? // Explicit confirmation that no intervening start was missed.
    }

    enum Stage: Equatable {
        case pregnancy(since: Date, due: Date?)
        case postpartum(delivery: Date)

        var start: Date {
            switch self {
            case .pregnancy(let since, _): since
            case .postpartum(let delivery): delivery
            }
        }
    }

    struct Overnight {
        let scope: UUID
        let cycle: SleepNeed.Cycle
        var received: Date
        var evidence: CalibrationTimeline.Evidence
        var asleepSeconds, rmssdMS, skinCelsius: Double? // Independently qualified MG values only.
    }

    struct Diary {
        let progress: CalibrationTimeline.Progress
        let logs: [Date: Log]
        let completed: [DateInterval]
        let rmssdMS, skinCelsius: [Date: Double]

        func history(of symptom: UUID) -> [(interval: DateInterval, reported: Int, answered: Int,
                                            meanRMSSDMS: Double?, meanSkinCelsius: Double?)] {
            completed.map { range in
                func includes(_ date: Date) -> Bool { date >= range.start && date < range.end }
                func mean(_ values: [Date: Double]) -> Double? {
                    let samples = values.filter { includes($0.key) }.values
                    guard !samples.isEmpty else { return nil }
                    let average = samples.reduce(0, +) / Double(samples.count)
                    return average.isFinite ? average : nil
                }
                let answers = logs.filter { includes($0.key) }.values.compactMap { $0.symptoms[symptom] }
                return (range, answers.filter { $0 }.count, answers.count, mean(rmssdMS), mean(skinCelsius))
            }
        }
    }

    struct StageDay {
        let stage: Stage
        let progress: CalibrationTimeline.Progress
        let date: Date
        let note: String?
        let habit: JournalReview.Response?
        let asleepSeconds: Double?
    }

    private let scope: UUID
    private let calendar: Calendar
    private var cycleToken, stageToken: UUID?
    private var logs = [Date: Log]()
    private var notes = [Date: (pregnancy: Bool, text: String)]()
    private var stage: Stage?
    private var lengthDays: Int?
    private var phaseSupported = false

    init(scope: UUID, calendar: Calendar) {
        self.scope = scope
        self.calendar = calendar
    }

    func enableCycle(lengthDays: Int?, phaseSupported: Bool) -> UUID? {
        guard !pregnant, lengthDays.map({ $0 > 0 }) ?? true else { return nil }
        self.lengthDays = lengthDays
        self.phaseSupported = phaseSupported
        cycleToken = cycleToken ?? UUID()
        return cycleToken
    }

    func clearCycle() {
        cycleToken = nil
        lengthDays = nil
        phaseSupported = false
        logs.removeAll()
    }

    func set(_ log: Log?, on date: Date, consent: UUID, asOf: Date) -> Bool {
        guard cycleToken == consent, !pregnant, date > .distantPast, date <= asOf, asOf < .distantFuture else { return false }
        let day = calendar.startOfDay(for: date)
        if let previous = log?.confirmedPreviousStart {
            guard log?.bleeding == .start, previous > .distantPast, previous < day else { return false }
        }
        logs[day] = log
        return true
    }

    func declare(_ selection: Stage, asOf: Date, replacing consent: UUID? = nil) -> UUID? {
        guard stageToken == consent, selection.start > .distantPast, selection.start <= asOf, asOf < .distantFuture
        else { return nil }
        if case .pregnancy(let since, let due?) = selection {
            guard due >= since, due < .distantFuture else { return nil }
        }
        stage = selection
        // Suspension retains the private diary. Restart requires fresh, explicit consent.
        if pregnant { cycleToken = nil }
        stageToken = UUID()
        return stageToken
    }

    func clearStage() {
        stageToken = nil
        stage = nil
        notes.removeAll()
    }

    private var pregnant: Bool {
        if case .pregnancy = stage { return true }
        return false
    }

    private func completedCycles(through now: Date) -> [DateInterval] {
        let starts = logs.keys.filter { $0 <= now && logs[$0]?.bleeding == .start }.sorted()
        return zip(starts, starts.dropFirst()).compactMap { start, next in
            guard let previous = logs[next]?.confirmedPreviousStart,
                  calendar.isDate(previous, inSameDayAs: start),
                  logs.contains(where: { $0.key > start && $0.key < next && $0.value.bleeding == .absent })
            else { return nil }
            return DateInterval(start: start, end: next)
        }
    }

    // Overlay only these consented fields on a fresh setup. Preserve unrelated exclusions.
    func setup(at now: Date, base: CalibrationTimeline.Setup = .init()) -> CalibrationTimeline.Setup {
        var setup = base
        setup.regularCycleLogged = false
        setup.recentSymptomsLogged = false
        setup.pregnancyActive = pregnant
        setup.pregnancyDueDate = nil
        setup.deliveryDate = nil
        switch stage {
        case .pregnancy(_, let due): setup.pregnancyDueDate = due
        case .postpartum(let delivery): setup.deliveryDate = delivery
        case nil: break
        }
        setup.cycleConfigured = cycleToken != nil
        setup.phasePredictionsSupported = setup.cycleConfigured && phaseSupported
        setup.cycleDatesUncertain = setup.cycleConfigured && lengthDays == nil
        setup.lastCycleLog = setup.cycleConfigured ? logs.keys.filter { $0 <= now && logs[$0]?.bleeding == .start }.max() : nil
        setup.fullCycleLogged = setup.cycleConfigured && !completedCycles(through: now).isEmpty
        return setup
    }

    // Resolve each wake against the current sleep revision. Reject ambiguity instead of
    // choosing a measurement after a merge, duplicate delivery or sleep correction.
    private func qualified(_ rows: [Overnight], history: [SleepNeed.Cycle], asOf: Date) -> [Date: Overnight] {
        let byDay = Dictionary(grouping: rows.filter { $0.scope == scope && $0.received <= asOf }) {
            calendar.startOfDay(for: $0.cycle.night.wake)
        }
        var result = [Date: Overnight]()
        let timeline = CalibrationTimeline(asOf: asOf, calendar: calendar, nights: history.map(\.night))
        for (day, records) in byDay {
            guard records.count == 1, let record = records.first, record.evidence == .available else { continue }
            let cycle = record.cycle, night = cycle.night
            guard cycle.zone == calendar.timeZone, cycle.revision >= 0, cycle.ordered(after: .distantPast),
                  cycle.bed.end == night.wake, night.wake <= record.received,
                  night.timeInBed.map({ $0 == cycle.inBed }) ?? true,
                  history.filter({ $0.night.id == night.id }) == [cycle],
                  night.kind == .recovery || night.kind == .sleep, !night.id.isEmpty else { continue }
            let credit = timeline.credit(on: day, for: .sleepDetection)
            guard credit == .sleep || credit == .recovery else { continue }
            result[day] = record
        }
        return result
    }

    func diary(consent: UUID, asOf: Date, history: [SleepNeed.Cycle] = [], inputs: [Overnight] = []) -> Diary? {
        guard consent == cycleToken, !pregnant else { return nil }
        let nights = history.map(\.night)
        let timeline = CalibrationTimeline(asOf: asOf, calendar: calendar, nights: nights)
        let progress = timeline.progress(for: .cycleInsights, evidence: .available, setup: setup(at: asOf))
        var hrv = [Date: Double](), temperature = [Date: Double]()
        let completed = completedCycles(through: asOf)
        for (day, row) in qualified(inputs, history: history, asOf: asOf) {
            guard logs[day] != nil || completed.contains(where: { day >= $0.start && day < $0.end }),
                  timeline.credit(on: day, for: .cycleInsights) == .recovery else { continue }
            let atWake = CalibrationTimeline(asOf: row.cycle.night.wake, calendar: calendar, nights: nights)
            if let value = row.rmssdMS, RecoveryStudy.Metric.rmssdMS.valid(value),
               atWake.progress(for: .hrv, evidence: .available).canShowResult { hrv[day] = value }
            if let value = row.skinCelsius, value.isFinite,
               atWake.progress(for: .skinTemperature, evidence: .available).canShowResult { temperature[day] = value }
        }
        return Diary(progress: progress, logs: logs.filter { $0.key <= asOf }, completed: completed,
                     rmssdMS: hrv, skinCelsius: temperature)
    }

    private func includes(_ date: Date, asOf: Date) -> Bool {
        guard let stage, date <= asOf, date >= calendar.startOfDay(for: stage.start) else { return false }
        if case .postpartum = stage {
            guard let end = calendar.date(byAdding: .day, value: 84, to: calendar.startOfDay(for: stage.start))
            else { return false }
            return date < end && asOf < end
        }
        return true
    }

    func note(_ text: String?, on date: Date, consent: UUID, asOf: Date) -> Bool {
        guard consent == stageToken, includes(date, asOf: asOf) else { return false }
        notes[calendar.startOfDay(for: date)] = text.map { (pregnant, $0) }
        return true
    }

    func stageDay(on date: Date, consent: UUID, asOf: Date, history: [SleepNeed.Cycle] = [],
                  inputs: [Overnight] = [], habit: (JournalReview, BehaviorJournal.Question)? = nil) -> StageDay? {
        guard consent == stageToken, let stage, includes(date, asOf: asOf) else { return nil }
        let day = calendar.startOfDay(for: date)
        let timeline = CalibrationTimeline(asOf: asOf, calendar: calendar, nights: history.map(\.night))
        let progress = timeline.progress(for: .pregnancy, evidence: .available, setup: setup(at: asOf))
        let answer = habit.map { $0.0.response(for: $0.1, on: day, calendar: calendar) }
        var sleep: Double?
        if let row = qualified(inputs, history: history, asOf: asOf)[day],
           !row.cycle.night.excluded.contains(.pregnancy), let value = row.asleepSeconds,
           (0...row.cycle.inBed).contains(value) { sleep = value }
        let note = notes[day].flatMap { $0.pregnancy == pregnant ? $0.text : nil }
        return StageDay(stage: stage, progress: progress, date: day, note: note, habit: answer, asleepSeconds: sleep)
    }
}
