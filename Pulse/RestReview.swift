import Foundation

/// A manual label can select a window, but contributes no measurement to it.
struct RestReview: Equatable {
    enum Failure: Error { case empty, inconsistent }
    let item: RestWindow
    let seconds: TimeInterval
    let average: Double
    var missing: TimeInterval { item.interval.duration - seconds }

    static func inspect(_ item: RestWindow, replacing original: RestWindow?, workoutStart: Date?,
                        log: RunLog, database: LiveDatabase) async throws -> Self {
        _ = try log.reviewRest(item, replacing: original)
        if let workoutStart, workoutStart < item.end { throw RestWindow.Failure.workout }
        guard let coverage = try await database.windowCoverage(in: item.interval, includeIntervals: false),
              !coverage.overlap else { throw Failure.inconsistent }
        guard coverage.seconds > 0, let average = coverage.average else { throw Failure.empty }
        return Self(item: item, seconds: coverage.seconds, average: average)
    }
}

/// Local clock differences for consecutive wake dates in the latest seven logged calendar days.
struct RestSchedule {
    let pairs: Int
    let bedMinutes: Int
    let riseMinutes: Int

    init?(_ entries: [RestWindow]) {
        var dates = Calendar(identifier: .gregorian)
        dates.timeZone = TimeZone(secondsFromGMT: 0)!
        let nights = entries.compactMap { entry -> (date: Date, bed: Int, rise: Int)? in
            guard entry.kind == .main, entry.end <= .now, let day = entry.endDay, let date = dates.date(from: day),
                  let zone = TimeZone(identifier: entry.zoneID) else { return nil }
            var local = dates
            local.timeZone = zone
            func minute(_ instant: Date) -> Int {
                local.component(.hour, from: instant) * 60 + local.component(.minute, from: instant)
            }
            return (date, minute(entry.start), minute(entry.end))
        }.sorted { $0.date > $1.date }
        guard let latest = nights.first else { return nil }
        func distance(_ a: Int, _ b: Int) -> Int {
            let difference = abs(a - b)
            return min(difference, 1440 - difference)
        }
        var count = 0, beds = 0, rises = 0
        for (next, prior) in zip(nights, nights.dropFirst()) {
            // Synthetic UTC dates represent local calendar days, including 23- and 25-hour days.
            guard latest.date.timeIntervalSince(prior.date) < 7 * 86400 else { break }
            guard next.date.timeIntervalSince(prior.date) == 86400 else { continue }
            count += 1
            beds += distance(next.bed, prior.bed)
            rises += distance(next.rise, prior.rise)
        }
        guard count > 0 else { return nil }
        pairs = count
        bedMinutes = (beds + count / 2) / count
        riseMinutes = (rises + count / 2) / count
    }
}
