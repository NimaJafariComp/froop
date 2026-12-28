import Foundation

// F44, F109. Resolve a local wake time before subtracting elapsed time across DST.
struct SleepPlan {
    let bedtime: Date
    let wake: Date

    init?(on day: Date, hour: Int, minute: Int, duration: TimeInterval, calendar: Calendar) {
        guard (0..<24).contains(hour), (0..<60).contains(minute), duration > 0, duration <= 86400,
              let first = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day,
                                        matchingPolicy: .strict, repeatedTimePolicy: .first),
              let last = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day,
                                       matchingPolicy: .strict, repeatedTimePolicy: .last),
              first == last, calendar.isDate(first, inSameDayAs: day) else { return nil }
        wake = first
        bedtime = wake.addingTimeInterval(-duration)
    }

    func review(at now: Date, journal: BehaviorJournal, calendar: Calendar) -> (remaining: TimeInterval, answered: Int)? {
        guard now < wake, now >= bedtime.addingTimeInterval(-86400) else { return nil }
        let answered = journal.questions(on: bedtime, calendar: calendar).filter {
            journal.answer(for: $0, on: bedtime, calendar: calendar) != nil
        }
        return (bedtime.timeIntervalSince(now), answered.count)
    }
}

// F68, F76, F125. Local dates are keys. Missing coverage is different from a logged zero.
struct ActivityPeriod {
    let interval: DateInterval
    let calendar: Calendar
    let days: [Date]
    let unit: Calendar.Component
    let missingDays: [Date]
    let sessions: [RunRecord]
    let journalDays: Int

    init?(containing date: Date, unit: Calendar.Component, calendar: Calendar,
          records: [RunRecord], coveredDays: Set<Date>, journal: BehaviorJournal) {
        guard [.weekOfYear, .month, .year].contains(unit),
              let interval = calendar.dateInterval(of: unit, for: date),
              let count = calendar.dateComponents([.day], from: interval.start, to: interval.end).day,
              (1...366).contains(count) else { return nil }
        let keys = (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) }
        guard keys.count == count else { return nil }
        var unique = [Date: RunRecord]()
        for record in records where record.start >= interval.start && record.start < interval.end {
            guard record.valid, unique[record.id] == nil || unique[record.id] == record else { return nil }
            unique[record.id] = record
        }
        let coverage = Set(coveredDays.map { calendar.startOfDay(for: $0) })
        self.interval = interval
        self.unit = unit
        self.calendar = calendar
        days = keys
        sessions = unique.values.sorted { $0.start < $1.start }
        missingDays = keys.filter { !coverage.contains($0) }
        journalDays = keys.filter { key in
            journal.questions(on: key, calendar: calendar).contains {
                journal.answer(for: $0, on: key, calendar: calendar) != nil
            }
        }.count
    }

    var sessionsPerDay: Double? {
        missingDays.isEmpty ? Double(sessions.count) / Double(days.count) : nil
    }

    // Compare complete, adjacent periods per civil day so unequal month lengths do not bias the result.
    func change(from prior: Self) -> (sessionsPerDay: Double, loggedDayFraction: Double)? {
        guard calendar == prior.calendar, unit == prior.unit, prior.interval.end == interval.start,
              let current = sessionsPerDay, let previous = prior.sessionsPerDay else { return nil }
        let fraction = Double(journalDays) / Double(days.count)
        return (current - previous, fraction - Double(prior.journalDays) / Double(prior.days.count))
    }
}

struct WeeklyGoal: Codable {
    struct Revision: Equatable, Codable {
        let changed: Date
        let sessions: Int
        let sleepNights: Int
    }
    private(set) var history = [Revision]()
    let week: DateInterval
    let calendar: Calendar

    init?(on day: Date, calendar: Calendar) {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: day) else { return nil }
        self.week = week
        self.calendar = calendar
    }

    mutating func revise(_ revision: Revision) -> Bool {
        guard revision.changed >= week.start, revision.changed < week.end,
              (0...7).contains(revision.sleepNights), revision.sessions >= 0,
              history.last.map({ revision.changed > $0.changed }) ?? true else { return false }
        history.append(revision)
        return true
    }

    func progress(_ period: ActivityPeriod, qualifiedSleepGoals: [Date]) -> (sessions: Int, nights: Int, goal: Revision)? {
        guard period.interval == week, period.calendar == calendar, let current = history.last else { return nil }
        let nights = qualifiedSleepGoals.filter { $0 >= week.start && $0 < week.end }
        return (period.sessions.count, Set(nights.map { calendar.startOfDay(for: $0) }).count, current)
    }
}

// F107. Recommendations are restricted to windows already cleared by the upstream load check.
struct ActivityCommitment {
    let sport: WorkoutSport
    let window: DateInterval
    let weatherKnown: Bool

    static func suggest(sport: WorkoutSport, eligible: [DateInterval], now: Date, duration: TimeInterval,
                        conflicts: [DateInterval], weatherKnown: Bool) -> Self? {
        guard duration.isFinite, duration > 0 else { return nil }
        for slot in eligible.sorted(by: { $0.start < $1.start }) {
            var start = max(slot.start, now)
            for block in conflicts.sorted(by: { $0.start < $1.start }) where block.end > start {
                if block.start.timeIntervalSince(start) >= duration { break }
                start = block.end
            }
            if slot.end.timeIntervalSince(start) >= duration {
                return Self(sport: sport, window: DateInterval(start: start, duration: duration), weatherKnown: weatherKnown)
            }
        }
        return nil
    }

    func completed(by records: [RunRecord], accepted: Bool) -> Date? {
        guard accepted else { return nil }
        let matches = records.filter {
            $0.valid && $0.sport == sport && $0.start >= window.start && $0.start < window.end &&
            $0.seconds >= window.duration
        }
        return matches.count == 1 ? matches[0].id : nil
    }
}

// F111. Rebuild from current primary sleeps on edit. Never default an absent score to zero.
struct RecoveryCalendar {
    struct Entry: Equatable {
        let sleep: DateInterval
        let score: Int
        let inputs: [String: Double]
    }
    private let calendar: Calendar
    private let entries: [Date: Entry]

    init?(_ current: [Entry], calendar: Calendar) {
        var grouped = [Date: Entry]()
        for entry in current {
            let day = calendar.startOfDay(for: entry.sleep.end)
            guard entry.sleep.duration > 0, (0...100).contains(entry.score), grouped[day] == nil,
                  !entry.inputs.isEmpty, entry.inputs.values.allSatisfy(\.isFinite) else { return nil }
            grouped[day] = entry
        }
        self.calendar = calendar
        entries = grouped
    }

    subscript(date: Date) -> Entry? { entries[calendar.startOfDay(for: date)] }

    func following(_ session: WorkoutInsights) -> Entry? {
        guard let next = calendar.date(byAdding: .day, value: 1, to: session.session.end),
              let entry = self[next], entry.sleep.start >= session.session.end else { return nil }
        return entry
    }
}
