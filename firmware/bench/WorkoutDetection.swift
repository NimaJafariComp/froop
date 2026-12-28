import Foundation

/// B135. Offline F17/F18 suggestions for one wearer. Reviews are caller-owned,
/// separate from the workout log and any independently qualified calibration credit.
struct WorkoutDetection: Codable {
    struct Proposal: Equatable {
        let interval: DateInterval
        let detectedAt: Date
        let normalBPM: ClosedRange<Double>
        let sport: WorkoutSport?
        let personalized: Bool
        fileprivate let recordingID: Int
    }

    enum Decision {
        case confirm, correct(DateInterval, WorkoutSport), dismiss
    }

    struct Review: Codable {
        let detected: DateInterval
        let accepted: DateInterval?
        let sport: WorkoutSport?
        let reviewedAt: Date
        fileprivate let pattern: Pattern?
    }

    private(set) var reviews: [Review] = []

    private func occupied(_ interval: DateInterval, saved: [DateInterval]) -> Bool {
        func overlaps(_ other: DateInterval) -> Bool {
            other.start < interval.end && interval.start < other.end
        }
        return saved.contains(where: overlaps) || reviews.contains {
            overlaps($0.detected) || $0.accepted.map(overlaps) == true
        }
    }

    /// Confirm motion over ten seconds, at five-second resolution. Observe one
    /// minute of settling before backdating the end to the last qualifying effort.
    func proposals(in epochs: [DetectionEpoch], saved: [DateInterval] = []) -> [Proposal] {
        guard DetectionEpoch.continuous(epochs), epochs.allSatisfy({ $0.rotationDPS != nil }),
              epochs.count >= 192 else { return [] }
        let motion = epochs.map { $0.accelerationG >= 0.06 && $0.rotationDPS! >= 15 }
        var result = [Proposal]()
        var normal: ClosedRange<Double>?
        var quiet = 0, first = 0, last = 0, active = 0
        for (i, epoch) in epochs.enumerated() {
            let preceding = quiet
            quiet = epoch.accelerationG < 0.04 && epoch.rotationDPS! < 12 ? quiet + 1 : 0
            let moving = motion[i] && ((i > 0 && motion[i - 1]) || (i + 1 < motion.count && motion[i + 1]))
            if normal == nil {
                guard moving, preceding >= 60 else { continue }
                // Middle 80% of 5–30 minutes of preceding quiet, excluding isolated spikes.
                let rest = epochs[(i - min(360, preceding))..<i].map(\.bpm).sorted()
                let range = rest[rest.count / 10]...rest[rest.count - 1 - rest.count / 10]
                guard range.upperBound - range.lowerBound <= 20 else { continue }
                normal = range
                first = i
                last = i
                active = 0
            }
            guard let range = normal else { continue }
            if moving && epoch.bpm >= range.upperBound + 20 {
                last = i
                active += 1
            }
            // A delayed pulse rise can corroborate up to one preceding minute of motion.
            if active == 0 && i - first >= 12 { normal = nil; continue }
            guard quiet >= 12 else { continue }
            let count = last - first + 1
            if count >= 120, active * 5 >= count * 4 {
                let span = DateInterval(start: epochs[first].start, end: epochs[last].end)
                if !occupied(span, saved: saved) {
                    let pattern = Pattern(epochs[first...last], normal: range)
                    let label = classify(pattern, before: span.start)
                    result.append(Proposal(interval: span, detectedAt: epoch.end, normalBPM: range,
                                           sport: label.sport, personalized: label.learned,
                                           recordingID: epoch.recordingID))
                }
            }
            normal = nil
        }
        return result
    }

    /// Recompute before accepting an edit so a stale or overlapping proposal cannot
    /// teach a label. Re-extract the pattern over the corrected, covered time only.
    @discardableResult
    mutating func review(_ proposal: Proposal, decision: Decision, at date: Date,
                         in epochs: [DetectionEpoch], saved: [DateInterval] = []) -> Bool {
        guard date <= .distantFuture, date >= proposal.detectedAt,
              proposals(in: epochs, saved: saved).contains(proposal) else { return false }
        let interval: DateInterval?
        let sport: WorkoutSport?
        switch decision {
        case .confirm:
            interval = proposal.interval
            sport = proposal.sport
        case let .correct(span, label):
            guard span.duration >= 5, span.end <= date, span.start >= epochs[0].start,
                  span.end <= epochs[epochs.count - 1].end,
                  span.start < proposal.interval.end, proposal.interval.start < span.end,
                  !occupied(span, saved: saved) else { return false }
            interval = span
            sport = label
        case .dismiss:
            interval = nil
            sport = nil
        }
        var pattern: Pattern?
        if let interval, sport != nil {
            let covered = epochs.filter { $0.start >= interval.start && $0.end <= interval.end }
            if covered.count >= 120 { pattern = Pattern(covered[...], normal: proposal.normalBPM) }
        }
        reviews.append(Review(detected: proposal.interval, accepted: interval, sport: sport,
                              reviewedAt: date, pattern: pattern))
        return true
    }

    fileprivate struct Pattern: Codable {
        let cadence, regularity, acceleration, variation, rotation, rise: Double

        init(_ epochs: ArraySlice<DetectionEpoch>, normal: ClosedRange<Double>) {
            let rates = epochs.map(\.cadenceHz).sorted()
            let median = rates[rates.count / 2]
            let n = Double(epochs.count)
            let mean = epochs.reduce(0) { $0 + $1.accelerationG } / n
            cadence = median
            regularity = Double(rates.filter { $0 > 0 && abs($0 - median) <= 0.25 }.count) / n
            acceleration = mean
            variation = sqrt(epochs.reduce(0) { $0 + pow($1.accelerationG - mean, 2) } / n)
            rotation = epochs.reduce(0) { $0 + $1.rotationDPS! } / n
            rise = epochs.reduce(0) { $0 + $1.bpm } / n - normal.upperBound
        }

        func resembles(_ other: Self) -> Bool {
            abs(cadence - other.cadence) <= 0.3 && abs(regularity - other.regularity) <= 0.2 &&
            abs(acceleration - other.acceleration) <= 0.06 && abs(variation - other.variation) <= 0.04 &&
            abs(rotation - other.rotation) <= 20 && abs(rise - other.rise) <= 15
        }
    }

    private func classify(_ input: Pattern, before date: Date) -> (sport: WorkoutSport?, learned: Bool) {
        let matches = reviews.compactMap { review -> WorkoutSport? in
            guard review.reviewedAt < date, let span = review.accepted, span.end <= review.reviewedAt,
                  let pattern = review.pattern, pattern.resembles(input) else { return nil }
            return review.sport
        }
        if Set(matches).count > 1 { return (nil, false) }
        if matches.count >= 2 { return (matches[0], true) }
        guard input.regularity >= 0.75 else { return (nil, false) }
        if (2.4...3.4).contains(input.cadence), input.acceleration >= 0.15, input.rise >= 30 {
            return (.run, false)
        }
        if (1.2...2.2).contains(input.cadence), input.acceleration < 0.15 { return (.walk, false) }
        return (nil, false)
    }
}
