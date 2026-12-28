import Foundation

// B283 · F69. One wearer's reviewed weekly plan and comparable, qualified local history.
struct GoalCheckIn {
    struct Sleep {
        let night: CalibrationTimeline.Night
        let metGoal: Bool? // Reviewed against that night's effective target. Nil means unknown.
    }

    struct Window {
        let days: [Date]
        let sessionStarts: [Date]?
        let sleep: [Sleep]?

        var sessions: Int? { sessionStarts?.count }
        var nights: Int? { sleep?.filter { $0.metGoal == true }.count }
    }

    struct Comparison {
        let target, completed, prior: Int
        var remaining: Int { max(0, target - completed) }
        var change: Int { completed - prior }
    }

    let goal: WeeklyGoal.Revision
    let current, previous: Window
    let progress: CalibrationTimeline.Progress
    private let asOf: Date
    private let calendar: Calendar

    var sessions: Comparison? {
        guard let completed = current.sessions, let prior = previous.sessions else { return nil }
        return Comparison(target: goal.sessions, completed: completed, prior: prior)
    }

    var sleepNights: Comparison? {
        guard let completed = current.nights, let prior = previous.nights else { return nil }
        return Comparison(target: goal.sleepNights, completed: completed, prior: prior)
    }

    init?(plan: WeeklyGoal, current: ActivityPeriod, previous: ActivityPeriod, sleep: [Sleep],
          asOf: Date, calendar: Calendar, personalized: Bool,
          planEvidence: CalibrationTimeline.Evidence, trendEvidence: CalibrationTimeline.Evidence) {
        guard personalized, planEvidence == .available, trendEvidence == .available,
              calendar.firstWeekday == 2, calendar == plan.calendar, calendar == previous.calendar,
              calendar == current.calendar, current.unit == .weekOfYear, previous.unit == .weekOfYear,
              previous.interval.end == current.interval.start, current.interval == plan.week,
              let first = plan.history.first, let goal = plan.history.last,
              first.changed >= plan.week.start, first.changed <= goal.changed, goal.changed <= asOf, asOf < plan.week.end,
              goal.sessions >= 0, (0...7).contains(goal.sleepNights),
              goal.sessions > 0 || goal.sleepNights > 0 else { return nil }
        let nights = sleep.map { row in
            var night = row.night
            if night.excluded.contains(.sleepDetection) { night.excluded.insert(.weeklyPlan) }
            return night
        }
        let start = CalibrationTimeline(asOf: first.changed, calendar: calendar, nights: nights)
        guard start.progress(for: .weeklyPlan, evidence: planEvidence).canShowResult else { return nil }

        // Compare only finished civil days. Today's partial totals cannot trigger a prompt.
        let today = calendar.startOfDay(for: asOf)
        let count = current.days.prefix { $0 < today }.count
        guard count > 0, count < current.days.count, count < previous.days.count else { return nil }
        let timeline = CalibrationTimeline(asOf: asOf, calendar: calendar, nights: nights)
        func window(_ period: ActivityPeriod) -> Window? {
            let days = Array(period.days.prefix(count))
            var starts: [Date]?
            if goal.sessions > 0 {
                guard Set(days).isDisjoint(with: period.missingDays) else { return nil }
                let end = period.days[count]
                let records = period.sessions.filter { $0.start < end }
                guard records.allSatisfy({ $0.end <= end }) else { return nil }
                starts = records.map(\.id)
            }
            var results: [Sleep]?
            if goal.sleepNights > 0 {
                var matched = [Sleep]()
                for day in days {
                    let rows = sleep.filter {
                        ($0.night.kind == .sleep || $0.night.kind == .recovery) &&
                        calendar.isDate($0.night.wake, inSameDayAs: day)
                    }
                    guard let row = rows.first, row.metGoal != nil,
                          rows.allSatisfy({ $0.night == row.night && $0.metGoal == row.metGoal }) else { return nil }
                    for feature in [CalibrationTimeline.Feature.sleepDetection, .weeklyPlan, .trends, .coaching] {
                        let credit = timeline.credit(on: day, for: feature)
                        guard credit == .sleep || credit == .recovery else { return nil }
                    }
                    matched.append(row)
                }
                results = matched
            }
            return Window(days: days, sessionStarts: starts, sleep: results)
        }
        guard let recent = window(current), let prior = window(previous) else { return nil }
        var setup = CalibrationTimeline.Setup()
        setup.confirmed[.trends] = [.selectedPeriod, .priorData]
        setup.confirmed[.coaching] = [.selectedRecord]
        guard timeline.progress(for: .trends, evidence: trendEvidence, setup: setup).canShowResult else { return nil }
        progress = timeline.progress(for: .coaching, evidence: .available, setup: setup)
        guard progress.canShowResult else { return nil }
        self.goal = goal
        self.current = recent
        self.previous = prior
        self.asOf = asOf
        self.calendar = calendar
    }

    // A user-selected Friday reminder is separate from on-demand review. Never schedule or send here.
    func reminderEligible(scheduled: Date?, permitted: Bool, now: Date, lastIssued: Date?) -> Bool {
        guard let scheduled, permitted, now == asOf, scheduled >= goal.changed,
              calendar.component(.weekday, from: now) == 6, calendar.isDate(scheduled, inSameDayAs: now),
              (0..<60).contains(now.timeIntervalSince(scheduled)) else { return false }
        return lastIssued.map { $0 < calendar.startOfDay(for: now) } ?? true
    }
}
