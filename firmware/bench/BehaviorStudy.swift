import Foundation

// B258 · F67. One person's journal snapshot and reconciled sleep history as of the decision.
// Rebuild on every edit. Use only reviewed prior-load strata fixed before viewing outcomes.
struct BehaviorStudy {
    struct Link {
        let day: Date
        let question: BehaviorJournal.Question
        var answer: JournalReview.Response
        var recordedAt: Date
        var priorLoadBand: Int?
        var recovery: RecoveryStudy.Recovery
    }

    struct Match {
        let yes, no: Link
        var difference: Int { yes.recovery.percent - no.recovery.percent }
    }

    struct Comparison {
        let label: String
        let matches: [Match]
        let differencePoints: Double // Mean yes minus no. Descriptive association only.
        let omittingOneWeek: ClosedRange<Double> // Sensitivity range, not a confidence interval.
    }

    let question: BehaviorJournal.Question
    let general: CalibrationTimeline.Progress
    private(set) var recoveryImpact: CalibrationTimeline.Progress
    private(set) var missing = 0, declined = 0, yes = 0, no = 0
    private(set) var matchedPairs = 0
    var unmatched: Int { yes + no - 2 * matchedPairs }
    private(set) var comparison: Comparison?

    init(review: JournalReview, question: BehaviorJournal.Question, since: Date,
         context: RecoveryStudy, links: [Link]) {
        self.question = question
        let calendar = context.calendar, now = context.asOf
        let today = calendar.startOfDay(for: now)
        let timeline = CalibrationTimeline(asOf: now, calendar: calendar, nights: context.cycles.map(\.night))
        let byDay = Dictionary(grouping: links.filter { $0.question == question }) {
            calendar.startOfDay(for: $0.day)
        }
        var setup = CalibrationTimeline.Setup()
        var eligible = [Link]()
        // The 90 local dates include today. Do not mark today missing before the day closes.
        for age in 0..<90 {
            guard let date = calendar.date(byAdding: .day, value: -age, to: today),
                  date >= calendar.startOfDay(for: since) else { break }
            let answer = review.response(for: question, on: date, calendar: calendar)
            switch answer {
            case .missing:
                if age > 0, review.journal.questions(on: date, calendar: calendar).contains(question) { missing += 1 }
                continue
            case .declined: declined += 1; continue
            case .yes: yes += 1; setup.answers[date] = true
            case .no: no += 1; setup.answers[date] = false
            }
            guard let rows = byDay[date], rows.count == 1, let row = rows.first,
                  row.answer == answer, row.recordedAt >= max(date, since), row.recordedAt <= now,
                  let next = calendar.date(byAdding: .day, value: 1, to: date) else { continue }
            let outcome = row.recovery
            guard outcome.qualified(in: context), let cycle = outcome.cycles.last, cycle.onset >= date,
                  calendar.isDate(cycle.night.wake, inSameDayAs: next),
                  timeline.credit(on: next, for: .recovery) == .recovery,
                  timeline.credit(on: next, for: .behaviorInsights) == .recovery else { continue }
            setup.outcomeByAnswer[date] = cycle.night.id
            if let band = row.priorLoadBand, band >= 0 { eligible.append(row) }
        }
        general = timeline.progress(for: .behaviorInsights, evidence: .pending, setup: setup)
        setup.behaviorMode = .recoveryImpact
        recoveryImpact = timeline.progress(for: .behaviorInsights, evidence: .pending, setup: setup)

        // Newest first within identical weekday and training strata, without replacement.
        var matches = [Match]()
        var remaining = eligible.filter { $0.answer == .no }
        for row in eligible where row.answer != .no {
            guard let index = remaining.firstIndex(where: {
                $0.priorLoadBand == row.priorLoadBand &&
                calendar.component(.weekday, from: $0.day) == calendar.component(.weekday, from: row.day)
            }) else { continue }
            matches.append(Match(yes: row, no: remaining.remove(at: index)))
        }
        matchedPairs = matches.count
        guard recoveryImpact.phase == .pending, matchedPairs >= 5 else { return }

        func mean(_ pairs: [Match]) -> Double {
            Double(pairs.reduce(0) { $0 + $1.difference }) / Double(pairs.count)
        }
        var weeks = Set<DateInterval>()
        for pair in matches {
            for date in [pair.yes.day, pair.no.day] {
                guard let week = calendar.dateInterval(of: .weekOfYear, for: date) else { return }
                weeks.insert(week)
            }
        }
        var estimates = [Double]()
        for week in weeks {
            func outside(_ date: Date) -> Bool { date < week.start || date >= week.end }
            let kept = matches.filter { outside($0.yes.day) && outside($0.no.day) }
            guard !kept.isEmpty else { return }
            estimates.append(mean(kept))
        }
        guard let low = estimates.min(), let high = estimates.max() else { return }
        recoveryImpact = timeline.progress(for: .behaviorInsights, evidence: .accuracyPending, setup: setup)
        guard let label = recoveryImpact.experimentalLabel else { return }
        comparison = Comparison(label: label, matches: matches, differencePoints: mean(matches), omittingOneWeek: low...high)
    }
}
