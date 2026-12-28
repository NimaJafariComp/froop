import Foundation

enum GoalCheckInCheck {
    static func check() {
        typealias T = CalibrationTimeline
        typealias Sleep = GoalCheckIn.Sleep
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.firstWeekday = 2
        let monday = calendar.date(from: DateComponents(year: 2024, month: 3, day: 11))!
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: monday)! }
        let friday = day(4).addingTimeInterval(36000)
        let sleep = (-7...3).map { offset in
            Sleep(night: .init(id: String(offset), wake: day(offset).addingTimeInterval(28000), kind: .sleep),
                  metGoal: offset < 0 || offset.isMultiple(of: 2))
        }
        func record(_ offset: Int) -> RunRecord {
            var effort = RunEffort(zones: nil)
            effort.receive(bpm: 100, elapsed: 0, startsSegment: false)
            let start = day(offset).addingTimeInterval(900)
            return RunRecord(start: start, end: start.addingTimeInterval(60), seconds: 60, source: .timer, effort: effort)
        }
        func period(_ offset: Int, days: Int = 4, records: [RunRecord] = []) -> ActivityPeriod {
            ActivityPeriod(containing: day(offset), unit: .weekOfYear, calendar: calendar, records: records,
                           coveredDays: Set((0..<days).map { day(offset + $0) }), journal: BehaviorJournal())!
        }
        let recent = period(0, records: [record(1), record(1), record(3), record(4)])
        let prior = period(-7, records: [record(-5), record(-2)])
        var plan = WeeklyGoal(on: monday, calendar: calendar)!
        precondition(plan.revise(.init(changed: monday, sessions: 3, sleepNights: 4)))
        func read(_ goal: WeeklyGoal = plan, current: ActivityPeriod = recent, previous: ActivityPeriod = prior,
                  nights: [Sleep] = sleep, now: Date = friday, consent: Bool = true,
                  planEvidence: T.Evidence = .available, trendEvidence: T.Evidence = .available) -> GoalCheckIn? {
            GoalCheckIn(plan: goal, current: current, previous: previous, sleep: nights, asOf: now,
                        calendar: calendar, personalized: consent, planEvidence: planEvidence, trendEvidence: trendEvidence)
        }

        let summary = read()!
        precondition(summary.progress.canShowResult && summary.goal.changed == monday)
        precondition(summary.current.days == (0...3).map(day) && summary.previous.days == (-7 ... -4).map(day))
        precondition(summary.current.sessionStarts == [record(1).id, record(3).id])
        precondition(summary.sessions?.remaining == 1 && summary.sessions?.change == 1)
        precondition(summary.sleepNights?.completed == 2 && summary.sleepNights?.change == -2)
        precondition(summary.current.sleep?.map { $0.night.id } == ["0", "1", "2", "3"])
        precondition(summary.reminderEligible(scheduled: friday, permitted: true, now: friday, lastIssued: nil))
        precondition(!summary.reminderEligible(scheduled: nil, permitted: true, now: friday, lastIssued: nil))
        precondition(!summary.reminderEligible(scheduled: friday, permitted: false, now: friday, lastIssued: nil))
        precondition(!summary.reminderEligible(scheduled: friday, permitted: true, now: friday, lastIssued: friday))
        precondition(!summary.reminderEligible(scheduled: friday, permitted: true, now: friday.addingTimeInterval(1), lastIssued: nil))
        precondition(!summary.reminderEligible(scheduled: friday.addingTimeInterval(-60), permitted: true,
                                                now: friday, lastIssued: nil))
        let thursday = read(now: day(3))!
        precondition(!thursday.reminderEligible(scheduled: day(3), permitted: true, now: day(3), lastIssued: nil))

        precondition(read(consent: false) == nil && read(now: monday) == nil && read(now: day(7)) == nil)
        precondition(read(planEvidence: .pending) == nil && read(trendEvidence: .accuracyPending) == nil)
        precondition(read(previous: period(-14)) == nil && read(current: period(0, days: 3)) == nil)
        precondition(read(previous: period(-7, days: 3)) == nil)
        precondition(read(current: period(0))?.sessions?.completed == 0)
        precondition(read(nights: Array(sleep.dropFirst())) == nil && read(nights: Array(sleep.dropLast())) == nil)
        let last = sleep.last!
        precondition(read(nights: sleep + [last])?.sleepNights?.completed == 2)
        precondition(read(nights: sleep + [Sleep(night: last.night, metGoal: true)]) == nil)
        var excluded = last.night
        excluded.excluded = [.trends]
        precondition(read(nights: sleep.dropLast() + [Sleep(night: excluded, metGoal: false)]) == nil)
        precondition(read(nights: sleep.dropLast() + [Sleep(night: last.night, metGoal: nil)]) == nil)

        var edited = plan
        precondition(edited.revise(.init(changed: day(2), sessions: 1, sleepNights: 0)))
        let revised = read(edited, nights: Array(sleep.prefix(7)))!
        precondition(revised.sessions?.remaining == 0 && revised.sleepNights == nil && revised.current.sleep == nil)
        precondition(read(edited, nights: Array(sleep.prefix(6))) == nil)
        var disqualified = sleep[6].night
        disqualified.excluded = [.sleepDetection]
        precondition(read(edited, nights: sleep.prefix(6) + [Sleep(night: disqualified, metGoal: true)]) == nil)
        precondition(read(edited, nights: sleep.prefix(7) + [Sleep(night: disqualified, metGoal: true)]) == nil)
        let sentinel = Sleep(night: .init(id: "sentinel", wake: .distantPast, kind: .sleep), metGoal: nil)
        precondition(read(edited, nights: sleep.prefix(6) + [sentinel]) == nil)
        precondition(edited.revise(.init(changed: day(3), sessions: 0, sleepNights: 5)))
        let sleepOnly = read(edited, current: period(0, days: 0))!
        precondition(sleepOnly.sessions == nil && sleepOnly.sleepNights?.remaining == 3)
        precondition(edited.revise(.init(changed: day(5), sessions: 3, sleepNights: 3)) && read(edited) == nil)
    }
}
