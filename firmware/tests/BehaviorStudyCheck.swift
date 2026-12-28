import Foundation

enum BehaviorStudyCheck {
    static func check() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.firstWeekday = 2
        let now = calendar.date(from: DateComponents(year: 2024, month: 3, day: 11, hour: 12))!
        func day(_ age: Int) -> Date { calendar.date(byAdding: .day, value: -age, to: now)! }
        let scope = UUID()
        let cycles = (0...89).reversed().map { age in
            let wake = day(age).addingTimeInterval(-4 * 3600)
            let night = CalibrationTimeline.Night(id: String(age), wake: wake, kind: .recovery)
            return SleepNeed.Cycle(night: night, revision: 1,
                                   bed: DateInterval(start: wake.addingTimeInterval(-28800), end: wake),
                                   zone: calendar.timeZone)
        }
        var journal = BehaviorJournal()
        let old = try journal.define(prompt: "Reading?", unit: nil, requiresAmount: false)
        try journal.set(.init(yes: true), for: old, on: day(13), calendar: calendar)
        let question = try journal.define(prompt: "Reading before sleep?", unit: nil,
                                          requiresAmount: false, replacing: old)
        var review = JournalReview(journal: journal)
        func link(_ age: Int, yes: Bool, percent: Int, band: Int = 0) throws -> BehaviorStudy.Link {
            let answer: JournalReview.Response = yes ? .yes(amount: nil) : .no
            try review.set(answer, for: question, on: day(age), calendar: calendar)
            let history = Array(cycles.dropLast(age - 1))
            let outcome = RecoveryStudy.Recovery(scope: scope, cycles: history, issuedAt: history.last!.night.wake,
                                                 evidence: .available, percent: percent)
            return .init(day: day(age), question: question, answer: answer, recordedAt: day(age),
                         priorLoadBand: band, recovery: outcome)
        }
        var links = [BehaviorStudy.Link]()
        for (i, age) in [1, 2, 3, 15, 16].enumerated() {
            links.append(try link(age, yes: true, percent: i < 3 ? 70 : 60))
            links.append(try link(age + 7, yes: false, percent: 60))
        }
        try review.set(.declined, for: question, on: day(5), calendar: calendar)
        func run(_ rows: [BehaviorStudy.Link], history: [SleepNeed.Cycle] = cycles) -> BehaviorStudy {
            let context = RecoveryStudy(scope: scope, cycles: history, calendar: calendar, asOf: now)
            return BehaviorStudy(review: review, question: question, since: day(90), context: context, links: rows)
        }
        let result = run(links.reversed())
        precondition(result.yes == 5 && result.no == 5 && result.declined == 1 && result.missing == 77)
        precondition(result.general.requirements.first { $0.unit == .answers }?.remaining == 0)
        precondition(result.matchedPairs == 5 && result.unmatched == 0)
        precondition(result.comparison?.label == "Experimental — accuracy pending")
        precondition(result.comparison?.differencePoints == 6 && result.comparison?.omittingOneWeek == 0...10)
        precondition(result.question.revision == 2 && result.comparison?.matches.first?.yes.recovery.cycles.last == cycles.last)
        var null = links
        for i in null.indices { null[i].recovery.percent = 60 }
        precondition(run(null).comparison?.differencePoints == 0 && run(null).comparison?.omittingOneWeek == 0...0)
        var confounded = links
        for i in confounded.indices where confounded[i].answer == .no { confounded[i].priorLoadBand = 1 }
        precondition(run(confounded).unmatched == 10 && run(confounded).comparison == nil)
        precondition(run(Array(links.dropLast())).recoveryImpact.missing == [.pairedOutcomes])
        precondition(run(links + [links[0]]).comparison == nil)
        // Ten recoveries today cannot validate a result issued on the first qualified night.
        let early = Array(cycles.suffix(23))
        let uncalibrated = links.map { link -> BehaviorStudy.Link in
            var updated = link
            let outcome = link.recovery
            let prefix = outcome.cycles.filter { $0.night.wake >= early[0].night.wake }
            updated.recovery = .init(scope: scope, cycles: prefix, issuedAt: outcome.issuedAt,
                                     evidence: .available, percent: outcome.percent)
            return updated
        }
        precondition(run(uncalibrated, history: early).comparison == nil)
        var bad = links
        bad[0].recovery = links[1].recovery
        precondition(run(bad).comparison == nil)
        bad = links
        bad[0].recordedAt = now.addingTimeInterval(1)
        precondition(run(bad).comparison == nil)
        bad = links
        bad[0].recovery.evidence = .accuracyPending
        precondition(run(bad).comparison == nil)
        let last = cycles.last!
        let edited = SleepNeed.Cycle(night: last.night, revision: 2, bed: last.bed, zone: last.zone)
        precondition(run(links, history: cycles.dropLast() + [edited]).comparison == nil)
        try review.set(.no, for: question, on: day(1), calendar: calendar)
        precondition(run(links).yes == 4 && run(links).comparison == nil)
        try review.set(.yes(amount: nil), for: question, on: day(1), calendar: calendar)
        let outside = try link(90, yes: true, percent: 99)
        let inside = try link(89, yes: true, percent: 99, band: 1)
        let extra = run(links + [outside, inside])
        precondition(extra.yes == 6 && extra.unmatched == 1 && extra.comparison?.differencePoints == 6)
        var clustered = [BehaviorStudy.Link](), weekdays = [BehaviorStudy.Link]()
        for offset in 0..<5 {
            clustered.append(try link(29 + offset, yes: true, percent: 65))
            clustered.append(try link(36 + offset, yes: false, percent: 55))
            weekdays.append(try link(50 + 7 * offset, yes: true, percent: 65))
            weekdays.append(try link(51 + 7 * offset, yes: false, percent: 55))
        }
        precondition(run(weekdays).matchedPairs == 0 && run(weekdays).comparison == nil)
        precondition(run(clustered).matchedPairs == 5 && run(clustered).comparison == nil)
        precondition(run(clustered).recoveryImpact.experimentalLabel == nil)
    }
}
