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

/// Experimental kcal above rest, limited to the selected day's saved activity.
struct ActiveEnergy {
    let activeKcal: Double
    let seconds: TimeInterval
    let usedGPS: Bool

    static let weightRange = 20.0...400.0
    static let stepLengthRange = 0.2...1.5

    // Only pass walking footfalls outside saved workout intervals. A step is half a stride.
    static func walkingKcal(steps: Int, stepLengthMeters: Double, weightKg: Double) -> Double? {
        guard steps > 0, weightRange.contains(weightKg), stepLengthRange.contains(stepLengthMeters) else { return nil }
        return Double(steps) * stepLengthMeters / 1000 * weightKg * 0.5
    }

    static func workouts(on day: Date, records: [RunRecord], weightKg: Double, through now: Date = .now,
                         calendar: Calendar = .current) -> ActiveEnergy? {
        guard weightRange.contains(weightKg), let window = calendar.dateInterval(of: .day, for: day) else { return nil }
        let sessions = records.filter { $0.end > window.start && $0.start < window.end && $0.end <= now && $0.valid }
            .sorted { $0.start < $1.start }
        var kcal = 0.0, seconds = 0.0
        var usedGPS = false
        var coveredUntil = window.start
        for run in sessions {
            let start = max(coveredUntil, run.start)
            let end = min(window.end, run.end)
            guard end > start else { continue }
            coveredUntil = end
            // Pause boundaries aren't stored. Allocate active time and energy proportionally.
            let fraction = end.timeIntervalSince(start) / run.end.timeIntervalSince(run.start)
            seconds += run.seconds * fraction
            var remaining = run.seconds
            // ACSM level-ground horizontal cost at ~5 kcal/L, only for sufficiently covered routes.
            if let route = run.route, (run.sport == .walk || run.sport == .run),
               route.coveredSeconds >= 0.8 * run.seconds,
               (run.sport == .walk ? 0.8...1.7 : 2.2...7.5).contains(route.distanceMeters / route.coveredSeconds) {
                kcal += fraction * weightKg * route.distanceMeters / 1000 * (run.sport == .walk ? 0.5 : 1)
                remaining = max(0, remaining - route.coveredSeconds)
                usedGPS = true
            }
            kcal += fraction * remaining / 60 * (met(run.sport) - 1) * 3.5 * weightKg / 200
        }
        guard seconds > 0, kcal.isFinite else { return nil }
        return Self(activeKcal: kcal, seconds: seconds, usedGPS: usedGPS)
    }

    // 2024 Adult Compendium, representative intensities when pace is unknown.
    private static func met(_ sport: WorkoutSport) -> Double {
        switch sport {
        case .walk: 3.8     // 17190
        case .run: 7.5      // 12020
        case .hike: 6       // 17080
        case .cycling: 7    // 01014
        case .strength: 3.5 // 02054
        case .rowing: 5     // 02071
        case .swim: 6       // 18310
        case .yoga: 2.3     // 02150
        }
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

extension RunLog {
    struct EnergyProfile: Codable, Equatable {
        let kg: Double
        let stepMeters: Double?
        var valid: Bool {
            ActiveEnergy.weightRange.contains(kg) && (stepMeters.map { ActiveEnergy.stepLengthRange.contains($0) } ?? true)
        }
    }

    private var energyFile: URL { folder.appending(path: "active-energy-v1.json") }

    func energyProfile() throws -> EnergyProfile? {
        do {
            let value = try JSONDecoder().decode(EnergyProfile.self, from: Data(contentsOf: energyFile))
            guard value.valid else { throw Failure.invalid }
            return value
        } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func saveEnergyProfile(_ value: EnergyProfile?) throws {
        guard let value else {
            do { try FileManager.default.removeItem(at: energyFile) }
            catch CocoaError.fileNoSuchFile {}
            return
        }
        guard value.valid else { throw Failure.invalid }
        try store(value, at: energyFile)
    }
}
