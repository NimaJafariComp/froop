import Foundation

// F71. Match only inside an explicitly selected local day. The log rechecks the entire
// original revision on save. An undo is another revision, preserving the export history.
struct WorkoutEdit {
    let original: RunRecord
    let replacement: WorkoutSport

    init?(request: String, day: Date, calendar: Calendar, records: [RunRecord]) {
        let words = request.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.first == "change", let to = words.firstIndex(of: "to"),
              to == words.count - 2, (2...3).contains(to),
              to == 2 || words[1] == "my",
              let from = WorkoutSport(rawValue: words[to - 1]),
              let next = WorkoutSport(rawValue: words[to + 1]), next != from else { return nil }
        let matches = records.filter { $0.sport == from && calendar.isDate($0.start, inSameDayAs: day) }
        guard matches.count == 1, let item = matches.first, item.canEditSport else { return nil }
        original = item
        replacement = next
    }

    func apply(to log: RunLog, confirmed: Bool) throws -> RunRecord? {
        guard confirmed else { return nil }
        return try log.changeSport(original, to: replacement).first { $0.id == original.id }
    }

    func undo(in log: RunLog, confirmed: Bool) throws -> RunRecord? {
        guard confirmed else { return nil }
        var revised = original
        revised.sportHistory = (original.sportHistory ?? [.run]) + [replacement]
        return try log.changeSport(revised, to: original.sport).first { $0.id == original.id }
    }
}

// F27, F29. External load only. Do not turn a set log into a sensor-derived muscle score.
extension StrengthSet {
    var estimatedMaximumKg: Decimal? {
        guard valid, let kilograms, reps <= 12 else { return nil }
        return reps == 1 ? kilograms : kilograms * Decimal(30 + reps) / 30
    }
}

// F72, F114. Each group is one round of a circuit or superset. A proposal records no work.
struct StrengthRoutine: Equatable, Codable {
    struct Exercise: Equatable, Codable {
        let name: String
        let equipment: Set<String>
    }

    let goal: String
    let groups: [[Exercise]]

    // Only reuse sets the owner completed before the planning date. Never infer a heavier load.
    func lastSets(before date: Date, records: [RunRecord]) -> [String: StrengthSet]? {
        let names = Set(groups.joined().map(\.name))
        let sessions = records.filter { $0.sport == .strength && $0.end <= date }.sorted { $0.start < $1.start }
        var result = [String: StrengthSet]()
        var end: Date?
        for record in sessions {
            guard record.valid, record.start >= (end ?? .distantPast) else { return nil }
            end = record.end
            for set in record.strengthSets ?? [] where names.contains(set.exercise) { result[set.exercise] = set }
        }
        return result
    }

    func plan(for requested: String, available: Set<String>, selected: Set<String>,
              rounds: Int) -> [[String]]? {
        guard !requested.isEmpty, goal == requested, (1...50).contains(rounds),
              !groups.isEmpty, groups.allSatisfy({ !$0.isEmpty }), !selected.isEmpty else { return nil }
        let eligible = groups.map { group in
            group.filter { selected.contains($0.name) && $0.equipment.isSubset(of: available) }.map(\.name)
        }.filter { !$0.isEmpty }
        guard !eligible.isEmpty, !selected.contains(""), Set(eligible.joined()) == selected else { return nil }
        return eligible.flatMap { Array(repeating: $0, count: rounds) }
    }
}

// F114. Resume only a prefix of this exact plan. Replaying a completion cannot duplicate a set.
struct RoutineProgress: Codable {
    let order: [String]
    private(set) var completed = [StrengthSet]()

    var valid: Bool {
        !order.isEmpty && order.allSatisfy { !$0.isEmpty } && completed.count <= order.count
            && StrengthSet.valid(completed) && zip(completed, order).allSatisfy { $0.exercise == $1 }
    }
    var next: String? { valid && completed.count < order.count ? order[completed.count] : nil }

    mutating func record(_ set: StrengthSet) -> Bool {
        guard set.valid, next == set.exercise, !completed.contains(where: { $0.id == set.id }) else { return false }
        completed.append(set)
        return true
    }
}

// F115. Only link a reviewed movement to a current logged set inside the same workout.
struct ExerciseLinks {
    let workout: RunRecord
    private(set) var bySet = [UUID: DateInterval]()

    mutating func set(_ id: UUID, to bout: DateInterval?, current: RunRecord, confirmed: Bool) -> Bool {
        guard confirmed, workout == current, current.valid, current.sport == .strength,
              current.strengthSets?.contains(where: { $0.id == id }) == true else { return false }
        if let bout {
            guard abs(current.seconds - current.end.timeIntervalSince(current.start)) < 0.000001,
                  bout.duration > 0, current.start <= bout.start, bout.end <= current.end,
                  !bySet.contains(where: { key, value in
                      key != id && value.start < bout.end && bout.start < value.end
                  }) else { return false }
        }
        bySet[id] = bout
        return true
    }
}

// F108, F113. Answer only from a single selected session, including the uncovered time.
struct WorkoutInsights {
    enum Metric { case minimum, maximum, mean, coveredSeconds, unobservedSeconds, zoneSeconds(Int) }
    let session: DateInterval
    private let active: TimeInterval
    private let effort: RunEffort

    init?(_ item: RunRecord) {
        guard item.valid, let effort = item.effort, item.end > item.start,
              item.seconds <= item.end.timeIntervalSince(item.start) + 0.000001 else { return nil }
        session = DateInterval(start: item.start, end: item.end)
        active = item.seconds
        self.effort = effort
    }

    func value(_ metric: Metric) -> Double? {
        switch metric {
        case .minimum: return effort.low.map(Double.init)
        case .maximum: return effort.high.map(Double.init)
        case .mean: return effort.average
        case .coveredSeconds: return effort.tracked
        case .unobservedSeconds: return max(0, active - effort.tracked)
        case .zoneSeconds(let number):
            guard effort.zones != nil, effort.tracked > 0, (1...5).contains(number) else { return nil }
            return effort.times[number - 1]
        }
    }
}

// F88. Render locally. No coordinates, personal identifiers, arbitrary text or sharing side effects.
enum WorkoutOverlay {
    static func current(_ latest: (at: Date, bpm: Int)?, since start: Date, at now: Date) -> Int? {
        guard let latest, latest.at >= start, (0...LiveSession.maximumCoverageGap).contains(now.timeIntervalSince(latest.at)),
              (1...65535).contains(latest.bpm) else { return nil }
        return latest.bpm
    }
    static func svg(sport: WorkoutSport, capture: Date, started: Date,
                    latest: (at: Date, bpm: Int)?, distanceMeters: Double? = nil) -> String? {
        guard capture >= started, capture.timeIntervalSince(started) <= 86400 else { return nil }
        var fields = [sport.title, "\(Int(capture.timeIntervalSince(started))) s elapsed"]
        if let bpm = current(latest, since: started, at: capture) { fields.append("\(bpm) bpm") }
        if let distanceMeters, sport.supportsRoute, (0...1_000_000).contains(distanceMeters) {
            fields.append("\(Int(distanceMeters)) m")
        }
        let labels = fields.enumerated().map { index, field in
            "<text x=\"24\" y=\"\(48 + index * 44)\">\(field)</text>"
        }.joined()
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"360\" height=\"220\"><rect width=\"360\" height=\"220\" rx=\"22\" fill=\"#14232a\"/><g fill=\"white\" font-family=\"sans-serif\" font-size=\"28\">\(labels)</g></svg>"
    }
}
