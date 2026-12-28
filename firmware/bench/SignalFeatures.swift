import Foundation

// F06. Compare elapsed coverage with independently confirmed charging times.
// A gap is absence of evidence, never evidence of removal or of a stopped charger.
struct ChargingCoverage {
    let charging: DateInterval
    let gaps: [DateInterval]
    let missingWhileCharging: TimeInterval

    init?(window: DateInterval, charging: DateInterval, validReceipts: [Date]) {
        guard charging.duration > 0, charging.start >= window.start, charging.end <= window.end,
              validReceipts.allSatisfy({ $0 >= window.start && $0 <= window.end }) else { return nil }
        var gaps = [DateInterval]()
        var previous: Date?
        for date in validReceipts {
            if let previous {
                guard previous < date else { return nil }
                if date.timeIntervalSince(previous) > LiveSession.maximumCoverageGap {
                    gaps.append(DateInterval(start: previous, end: date))
                }
            } else if date > window.start {
                gaps.append(DateInterval(start: window.start, end: date))
            }
            previous = date
        }
        let last = previous ?? window.start
        if last < window.end { gaps.append(DateInterval(start: last, end: window.end)) }
        self.charging = charging
        self.gaps = gaps
        missingWhileCharging = gaps.reduce(0) { $0 + ($1.intersection(with: charging)?.duration ?? 0) }
    }
}

// F42, F116. Consume a qualified activation series only. Average HR cannot supply the series.
struct ActivationSummary {
    struct Epoch {
        let interval: DateInterval
        let activation: Double?
        let lowMotion: Bool
        let goodContact: Bool
    }
    let covered: TimeInterval
    let missing: TimeInterval
    let mean: Double?

    init?(window: DateInterval, epochs: [Epoch], excluded: [DateInterval]) {
        guard window.duration > 0, window.duration.isFinite else { return nil }
        var weighted = 0.0, duration = 0.0
        var previous: Date?
        for epoch in epochs {
            guard epoch.interval.duration > 0,
                  previous.map({ $0 <= epoch.interval.start }) ?? true else { return nil }
            previous = epoch.interval.end
            guard epoch.goodContact, epoch.lowMotion, let value = epoch.activation, value.isFinite,
                  let part = epoch.interval.intersection(with: window), part.duration > 0,
                  !excluded.contains(where: { $0.start < part.end && part.start < $0.end }) else { continue }
            weighted += part.duration * value
            duration += part.duration
        }
        guard weighted.isFinite else { return nil }
        covered = duration
        missing = max(0, window.duration - duration)
        mean = duration == 0 ? nil : weighted / duration
    }
}

// F56. Compare one factor in consistent units against the preceding baseline.
struct FactorChange {
    struct Reading {
        let day: Date
        let definition: String
        let unit: String
        let value: Double
    }
    let recent: Double
    let baseline: Double
    let unit: String

    init?(readings: [Reading], endingBefore end: Date, calendar: Calendar, baselineDays: Int) {
        let boundary = calendar.startOfDay(for: end)
        guard (30...366).contains(baselineDays),
              let start = calendar.date(byAdding: .day, value: -(30 + baselineDays), to: boundary),
              let first = readings.first(where: { $0.day >= start && $0.day < boundary }),
              !first.definition.isEmpty, !first.unit.isEmpty else { return nil }
        var values = [Int: Double]()
        for reading in readings where reading.day >= start && reading.day < boundary {
            guard let age = calendar.dateComponents([.day], from: calendar.startOfDay(for: reading.day),
                                                     to: boundary).day else { return nil }
            guard (1...(30 + baselineDays)).contains(age), reading.definition == first.definition,
                  reading.unit == first.unit, reading.value.isFinite,
                  values[age] == nil else { return nil }
            values[age] = reading.value
        }
        guard values.count == 30 + baselineDays else { return nil }
        recent = (1...30).compactMap { values[$0] }.reduce(0, +) / 30
        baseline = (31...(30 + baselineDays)).compactMap { values[$0] }.reduce(0, +) / Double(baselineDays)
        guard recent.isFinite, baseline.isFinite else { return nil }
        unit = first.unit
    }
}

// F117. Descriptive recurrence only. Unanswered days cannot be counted as negatives.
struct CycleHistory {
    let start: Date
    let nextStart: Date
    let symptoms: [Int: Bool]

    static func recurrence(_ cycles: [Self], day: Int, calendar: Calendar, consent: Bool)
        -> (reported: Int, answered: Int)? {
        guard consent, day > 0 else { return nil }
        var answers = [Bool]()
        var end: Date?
        for cycle in cycles.sorted(by: { $0.start < $1.start }) {
            let start = calendar.startOfDay(for: cycle.start)
            let next = calendar.startOfDay(for: cycle.nextStart)
            guard end.map({ $0 <= start }) ?? true,
                  let length = calendar.dateComponents([.day], from: start, to: next).day,
                  length > 0, cycle.symptoms.keys.allSatisfy({ $0 >= 1 && $0 <= length }) else { return nil }
            end = next
            if let answer = cycle.symptoms[day] { answers.append(answer) }
        }
        guard answers.count >= 2 else { return nil }
        return (answers.filter { $0 }.count, answers.count)
    }
}

// F89, F90, F123. Use sample collection date, never import date or an inferred measurement.
struct ReviewedMarker: Equatable {
    let source: String
    let collected: Date
    let marker: String
    let unit: String
    let value: Double

    func aligned(to period: DateInterval, marker: String, unit: String) -> Self? {
        guard !source.isEmpty, !marker.isEmpty, !unit.isEmpty, value.isFinite,
              self.marker == marker, self.unit == unit, collected >= period.start, collected < period.end
        else { return nil }
        return self
    }
}
