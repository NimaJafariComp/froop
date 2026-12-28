import Foundation

struct ActivityDay {
    let runs: [RunRecord]
    let seconds: TimeInterval
    let peak: Int?

    enum Event: Identifiable {
        case workout(RunRecord), rest(RestWindow)

        var time: Date {
            switch self {
            case .workout(let item): item.start
            case .rest(let item): item.end
            }
        }

        var id: String {
            switch self {
            case .workout(let item): "workout.\(item.start.timeIntervalSinceReferenceDate)"
            case .rest(let item): item.id.uuidString
            }
        }
    }

    func timeline(on date: Date, rests: [RestWindow], through now: Date, calendar: Calendar = .current) -> [Event] {
        let wakeTimes = rests.filter { $0.end <= now && calendar.isDate($0.end, inSameDayAs: date) }
        return (runs.filter { $0.end <= now }.map(Event.workout) + wakeTimes.map(Event.rest))
            .sorted { $0.time == $1.time ? $0.id < $1.id : $0.time < $1.time }
    }

    func latestWorkout(through now: Date, sport: WorkoutSport? = nil) -> RunRecord? {
        runs.lazy.filter { $0.end <= now && (sport == nil || $0.sport == sport) }
            .max { $0.start < $1.start }
    }

    static func weekProgress(through now: Date, records: [RunRecord], calendar: Calendar = .current)
        -> (days: Int, daysLeft: Int)? {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now),
              let remaining = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: week.end).day
        else { return nil }
        let dates = Set(records.lazy.filter { $0.valid && $0.start >= week.start && $0.end <= now }
            .map { calendar.startOfDay(for: $0.start) })
        return (dates.count, remaining)
    }

    var strengthCoverage: TimeInterval? {
        let covered = runs.filter { $0.sport == .strength }.reduce(0) { $0 + ($1.effort?.tracked ?? 0) }
        return covered > 0 ? covered : nil
    }

    static func workoutCoverage(in window: DateInterval, records: [RunRecord]) -> (total: TimeInterval, strength: TimeInterval) {
        var total: TimeInterval = 0
        var strength: TimeInterval = 0
        for record in records where record.start >= window.start && record.end <= window.end {
            guard let effort = record.effort else { continue }
            total += effort.tracked
            if record.sport == .strength { strength += effort.tracked }
        }
        return (total, strength)
    }

    init(date: Date, records: [RunRecord], calendar: Calendar = .current) {
        // Keep each MG summary on its local start date. Only count observed intervals.
        runs = records.filter { $0.valid && calendar.isDate($0.start, inSameDayAs: date) }
        seconds = runs.reduce(0) { $0 + ($1.effort?.tracked ?? 0) }
        peak = runs.compactMap { $0.effort?.high }.max()
    }
}

extension DateInterval {
    func spansClockChange(in zone: TimeZone = .current) -> Bool {
        zone.secondsFromGMT(for: start) != zone.secondsFromGMT(for: end)
    }

    func clockTime(_ date: Date, seconds: Bool = false) -> String {
        let clock = Date.FormatStyle.dateTime.hour().minute(.twoDigits)
        let style = seconds ? clock.second(.twoDigits) : clock
        return date.formatted(spansClockChange() ? style.timeZone(.specificName(.short)) : style)
    }
}

extension Date {
    // The same local hour can occur twice on one day.
    var workoutZone: String? {
        guard Calendar.current.dateInterval(of: .day, for: self)?.spansClockChange() == true else { return nil }
        return formatted(.dateTime.timeZone(.specificName(.short)))
    }

    func workoutTime(showDate: Bool = true) -> String {
        let text = formatted(date: showDate ? .abbreviated : .omitted, time: .shortened)
        return workoutZone.map { "\(text) \($0)" } ?? text
    }
}

/// A local planning draft. Changing the display zone always preserves the wake instant.
struct BedtimePlan {
    enum WakeMode: String, CaseIterable {
        case exact = "Exact time", sleep = "Sleep goal", recovery = "Green recovery"
    }

    var wake = Calendar.current.nextDate(after: .now, matching: DateComponents(hour: 7, minute: 0),
                                         matchingPolicy: .nextTime) ?? Date.now.addingTimeInterval(86400)
    var minutes = 480
    var zone = TimeZone.current
    var windDownMinutes = 30
    var wakeMode = WakeMode.exact
    var sleepGoalPercent = 100
    var bedtime: Date { wake.addingTimeInterval(-TimeInterval(minutes * 60)) }
    var reminder: Date { bedtime.addingTimeInterval(-TimeInterval(windDownMinutes * 60)) }
    var wakeWindowStart: Date? { wakeMode == .exact ? nil : wake.addingTimeInterval(-3600) }

    func time(_ date: Date, in zone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        style.timeZone = zone
        return "\(date.formatted(style)) \(zone.abbreviation(for: date) ?? zone.identifier)"
    }
}
