import Foundation

// B260 / F42, F116. Inputs share one selected MG recording, clock and qualified F53 model.
struct StressSummary {
    typealias Span = StressTimeline.Span
    struct Sample {
        let recordingID: Int
        let span: Span
        let evidence: CalibrationTimeline.Evidence
        let received: Date
        let sleepEligible: Bool // Independently qualified low-motion sleep context.
    }

    struct Totals {
        private(set) var seconds = [Span.Level: TimeInterval]()
        private(set) var duration = 0.0
        private var weighted = 0.0
        var mean: Double? { duration > 0 ? weighted / duration : nil }

        fileprivate mutating func add(_ span: Span, duration part: TimeInterval) {
            seconds[span.level, default: 0] += part
            duration += part
            weighted += part * span.value
        }
    }

    struct Reminder {
        let enabled, permitted: Bool
        let minuteOfDay: Int
        let quiet: (start: Int, end: Int)? // Local minutes, half-open, may wrap midnight.
        let cooldown, maximumAge: TimeInterval
        let minimumCoverage: Double
    }

    struct Day {
        let trace: StressTimeline
        let progress: CalibrationTimeline.Progress
        let calendar: Calendar
        let total, activity, nonActivity: Totals

        // Rebuild at the decision instant. The caller owns actual issued times.
        func reminderEligible(_ rule: Reminder, now: Date, lastIssued: Date?) -> Bool {
            let window = trace.elapsed
            guard rule.enabled, rule.permitted, progress.phase == .ready,
                  now == window.end, window.duration > 0, calendar.isDate(now, inSameDayAs: window.start),
                  rule.cooldown.isFinite, rule.cooldown >= 0, rule.maximumAge.isFinite, rule.maximumAge >= 0,
                  rule.minimumCoverage > 0, rule.minimumCoverage <= 1,
                  total.duration >= rule.minimumCoverage * window.duration,
                  let last = trace.spans.last, now.timeIntervalSince(last.time.end) <= rule.maximumAge else { return false }
            let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
            guard minute == rule.minuteOfDay else { return false }
            if let (start, end) = rule.quiet {
                guard (0..<1440).contains(start), (0..<1440).contains(end), start != end else { return false }
                let quiet = start < end ? (start..<end).contains(minute) : minute >= start || minute < end
                if quiet { return false }
            }
            if let lastIssued {
                guard !calendar.isDate(lastIssued, inSameDayAs: now),
                      now.timeIntervalSince(lastIssued) >= rule.cooldown else { return false }
            }
            return true
        }
    }

    struct Night {
        let cycle: SleepNeed.Cycle
        let progress: CalibrationTimeline.Progress
        let observed: Totals
        let awake, unscored, unmatched: TimeInterval
        var highFraction: Double? {
            guard progress.canShowResult, observed.duration > 0, unscored == 0, unmatched == 0 else { return nil }
            return observed.seconds[.high, default: 0] / observed.duration
        }
    }

    let recordingID: Int
    let samples: [Sample]
    let nights: [CalibrationTimeline.Night]
    let calendar: Calendar
    let asOf: Date

    private func trace(_ window: DateInterval, sleepOnly: Bool = false) -> StressTimeline? {
        guard recordingID > 0 else { return nil }
        var records = [DateInterval: Sample]()
        for sample in samples {
            let span = sample.span
            guard sample.recordingID == recordingID,
                  span.time.end <= sample.received, sample.received <= asOf,
                  span.time.start < window.end, span.time.end > window.start else { continue }
            if let prior = records.updateValue(sample, forKey: span.time) {
                guard sample.evidence == prior.evidence, span.value == prior.span.value, span.level == prior.span.level,
                      span.workout == prior.span.workout, sample.sleepEligible == prior.sleepEligible else { return nil }
            }
        }
        // Resolve overlaps before excluding workouts, so conflicting sleep time cannot survive.
        let valid = records.values.filter { $0.evidence == .available }
        let trace = StressTimeline(day: window, through: asOf, spans: valid.map(\.span))
        guard sleepOnly, let trace else { return trace }
        let excluded = Set(valid.filter { !$0.sleepEligible }.map { max(window.start, $0.span.time.start) })
        let asleep = trace.spans.filter { !$0.workout && !excluded.contains($0.time.start) }
        return StressTimeline(day: window, through: asOf, spans: asleep)
    }

    func day(containing date: Date) -> Day? {
        guard let window = calendar.dateInterval(of: .day, for: date), let trace = trace(window) else { return nil }
        var total = Totals(), activity = Totals(), nonActivity = Totals()
        for span in trace.spans {
            total.add(span, duration: span.time.duration)
            if span.workout { activity.add(span, duration: span.time.duration) }
            else { nonActivity.add(span, duration: span.time.duration) }
        }
        let timeline = CalibrationTimeline(asOf: trace.elapsed.end, calendar: calendar,
                                           nights: nights.filter { $0.wake < window.end })
        var setup = CalibrationTimeline.Setup()
        if total.duration > 0 { setup.confirmed[.stressSummary] = [.source(.stress)] }
        let progress = timeline.progress(for: .stressSummary, evidence: total.duration > 0 ? .available : .missingSignal,
                                         setup: setup)
        return Day(trace: trace, progress: progress, calendar: calendar,
                   total: total, activity: activity, nonActivity: nonActivity)
    }

    func night(_ cycle: SleepNeed.Cycle, epochs: [SleepMetrics.Epoch]) -> Night? {
        let wake = cycle.night.wake
        guard cycle.zone == calendar.timeZone, cycle.revision >= 0, cycle.ordered(after: .distantPast),
              cycle.night.kind == .recovery, wake == cycle.bed.end, wake <= asOf, nights.contains(cycle.night),
              cycle.night.timeInBed.map({ $0 == cycle.inBed }) ?? true else { return nil }
        let timeline = CalibrationTimeline(asOf: wake, calendar: calendar, nights: nights)
        let reconciled = CalibrationTimeline(asOf: asOf, calendar: calendar, nights: nights)
        guard [.sleepDetection, .stress, .sleepStress].allSatisfy({
            timeline.credit(on: wake, for: $0) == .recovery && reconciled.credit(on: wake, for: $0) == .recovery
        }) else { return nil }

        var observed = Totals(), awake = 0.0, unscored = 0.0
        for bed in cycle.earlier + [cycle.bed] {
            guard let sleep = SleepMetrics(inBed: bed, selectedRecordingID: recordingID, epochs: epochs,
                                           nights: nights, calendar: calendar, setup: .init()),
                  let trace = trace(bed, sleepOnly: true) else { return nil }
            awake += sleep.observedAwake.reduce(0) { $0 + $1.duration }
            unscored += sleep.unscored
            var index = 0
            for epoch in epochs {
                switch epoch.score {
                case .unscored, .qualified(.awake): continue
                case .asleepWithoutStage, .qualified: break
                }
                guard let part = epoch.interval.intersection(with: bed), part.duration > 0 else { continue }
                while index < trace.spans.count, trace.spans[index].time.end <= part.start { index += 1 }
                for span in trace.spans[index...] {
                    if span.time.start >= part.end { break }
                    guard let match = span.time.intersection(with: part), match.duration > 0 else { continue }
                    observed.add(span, duration: match.duration)
                }
            }
        }
        let unmatched = max(0, cycle.inBed - unscored - awake - observed.duration)
        let complete = observed.duration > 0 && unscored == 0 && unmatched == 0
        let progress = timeline.progress(for: .sleepStress, evidence: complete ? .available : .missingSignal)
        return Night(cycle: cycle, progress: progress, observed: observed,
                     awake: awake, unscored: unscored, unmatched: unmatched)
    }
}
