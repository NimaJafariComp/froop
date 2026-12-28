import Foundation

/// Qualified display intervals only. An absent interval has no level.
struct StressTimeline {
    struct Span: Sendable {
        enum Level: String, CaseIterable, Sendable { case low = "Low", moderate = "Moderate", high = "High" }
        let time: DateInterval
        let value: Double
        let level: Level
        let workout: Bool
    }

    let elapsed: DateInterval
    let spans: [Span]
    let missing: TimeInterval
    let workoutTime: TimeInterval

    init?(day: DateInterval, through now: Date, spans: [Span]) {
        guard day.duration > 0, day.duration.isFinite, now >= day.start else { return nil }
        elapsed = DateInterval(start: day.start, end: min(day.end, now))
        var accepted: [Span] = []
        var end = day.start
        var gap: TimeInterval = 0
        var training: TimeInterval = 0
        for span in spans.sorted(by: { $0.time.start < $1.time.start }) {
            // An unfinished interval cannot supply a level for its elapsed portion.
            guard span.time.end <= now, let time = elapsed.intersection(with: span.time),
                  time.duration > 0, (0...3).contains(span.value) else { continue }
            guard time.start >= end else { return nil }
            gap += time.start.timeIntervalSince(end)
            end = time.end
            if span.workout { training += time.duration }
            accepted.append(Span(time: time, value: span.value, level: span.level, workout: span.workout))
        }
        self.spans = accepted
        missing = gap + elapsed.end.timeIntervalSince(end)
        workoutTime = training
    }

    func span(at time: Date) -> Span? {
        spans.first { $0.time.start <= time && time < $0.time.end }
    }

    // Experimental adaptation of B259. Compare against whole prior days because
    // matched motion and sleep context are unavailable. Never fill recording gaps.
    static func recorded(day: DateInterval, through now: Date, database: LiveDatabase,
                         workouts: [RunRecord]) async throws -> (spans: [Span], priorDays: Int) {
        try await compare(day: day, through: now, workouts: workouts) { window in
            try await database.windowCoverage(in: window)?.beatMinutes ?? []
        }
    }

    static func compare(day: DateInterval, through now: Date, workouts: [RunRecord],
                        read: @Sendable (DateInterval) async throws -> [WindowCoverage.BeatMinute])
        async throws -> (spans: [Span], priorDays: Int) {
        let calendar = Calendar.current
        guard now >= day.start, calendar.dateInterval(of: .day, for: day.start) == day else { return ([], 0) }
        var baseline: [(pulse: [Double], variability: [Double])] = []
        var end = day.start
        for _ in 0..<7 {
            try Task.checkCancellation()
            guard let prior = calendar.dateInterval(of: .day, for: end.addingTimeInterval(-1)) else { break }
            end = prior.start
            let minutes = try await read(prior)
            guard minutes.count >= 5 else {
                continue
            }
            baseline.append((minutes.map(\.bpm).sorted(), minutes.map(\.rmssdMS).sorted()))
        }
        guard baseline.count >= 3, now > day.start else { return ([], baseline.count) }
        // SQLite scans half-open windows. Include a last receipt exactly at the
        // requested instant, without importing a receipt from the following day.
        let exclusive = Date(timeIntervalSince1970: now.timeIntervalSince1970.nextUp)
        let elapsed = DateInterval(start: day.start, end: min(day.end, exclusive))
        let minutes = try await read(elapsed)
        let training = workouts.filter { $0.start < elapsed.end && elapsed.start < $0.end && $0.start < $0.end }
        let spans = try minutes.prefix { $0.time.end <= now }.map { minute in
            try Task.checkCancellation()
            let sum = baseline.reduce(0.0) { total, prior in
                let pulse = midrank(minute.bpm, in: prior.pulse)
                let inverse = 1 - midrank(minute.rmssdMS, in: prior.variability)
                return total + pulse + inverse
            }
            let value = 1.5 * sum / Double(baseline.count)
            let workout = training.contains { $0.start < minute.time.end && minute.time.start < $0.end }
            return Span(time: minute.time, value: value,
                        level: value < 1 ? .low : value < 2 ? .moderate : .high, workout: workout)
        }
        return (spans, baseline.count)
    }

    // Each date has equal influence, even when one has many more recorded minutes.
    private static func midrank(_ value: Double, in sorted: [Double]) -> Double {
        func boundary(includingTies: Bool) -> Int {
            var low = 0, high = sorted.count
            while low < high {
                let mid = (low + high) / 2
                if sorted[mid] < value || (includingTies && sorted[mid] == value) {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            return low
        }
        let sum = boundary(includingTies: false) + boundary(includingTies: true)
        return Double(sum) / (2 * Double(sorted.count))
    }
}
