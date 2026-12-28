import Foundation

struct HeartZones: Codable, Equatable {
    let cutoffs: [Int]
    let effective: Date

    var valid: Bool {
        effective > .distantPast && effective < .distantFuture &&
            cutoffs.count == 4 && cutoffs[0] > 1 && cutoffs[3] <= 65535 &&
            zip(cutoffs, cutoffs.dropFirst()).allSatisfy { $0 < $1 }
    }

    func zone(for bpm: Int) -> Int {
        1 + cutoffs.prefix(4).prefix(while: { $0 <= bpm }).count
    }
}

struct RunEffort: Codable, Equatable {
    private let version: Int
    let zones: HeartZones?
    private(set) var count = 0
    private(set) var low: Int?
    private(set) var high: Int?
    private var weighted = 0.0
    private(set) var tracked: TimeInterval = 0
    private(set) var times = [TimeInterval](repeating: 0, count: 5)
    var average: Double? { tracked > 0 ? weighted / tracked : nil }

    // A restored summary never bridges a gap to a fresh receipt.
    private var anchor: (elapsed: TimeInterval, bpm: Int?)?
    private enum CodingKeys: String, CodingKey {
        case version, zones, count, low, high, weighted, tracked, times
    }

    init(zones: HeartZones?) {
        self.zones = zones
        version = 1
    }

    // The last reading before a pause and the first after it can share an active time.
    mutating func endSegment() { anchor = nil }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.version == rhs.version && lhs.zones == rhs.zones && lhs.count == rhs.count &&
            lhs.low == rhs.low && lhs.high == rhs.high && lhs.weighted == rhs.weighted &&
            lhs.tracked == rhs.tracked && lhs.times == rhs.times
    }

    mutating func receive(bpm: Int, elapsed: TimeInterval, startsSegment: Bool) {
        guard (1...65535).contains(bpm), elapsed.isFinite, elapsed >= 0, count < Int.max,
              anchor.map({ elapsed > $0.elapsed }) ?? true else {
            anchor?.bpm = nil
            return
        }
        if !startsSegment, let anchor, let previous = anchor.bpm {
            let delta = elapsed - anchor.elapsed
            if delta <= LiveSession.maximumCoverageGap {
                tracked += delta
                weighted += delta * Double(previous)
                if let zones, zones.valid, times.count == 5 {
                    times[zones.zone(for: previous) - 1] += delta
                }
            }
        }
        count += 1
        low = min(low ?? bpm, bpm)
        high = max(high ?? bpm, bpm)
        anchor = (elapsed, bpm)
    }

    func valid(active: TimeInterval) -> Bool {
        guard version == 1, zones?.valid != false, active.isFinite, active >= 0,
              count >= 0, count < Int.max, weighted.isFinite, tracked.isFinite, tracked >= 0,
              tracked <= active + 1e-6, tracked <= Double(max(0, count - 1)) * LiveSession.maximumCoverageGap,
              times.count == 5, times.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return false }
        if count == 0 {
            return low == nil && high == nil && weighted == 0 && times.allSatisfy { $0 == 0 }
        }
        guard let low, let high, low > 0, low <= high, high <= 65535,
              count > 1 || low == high else { return false }
        guard let average else { return weighted == 0 && times.allSatisfy { $0 == 0 } }
        guard average >= Double(low) - 1e-6, average <= Double(high) + 1e-6 else { return false }
        guard let zones else { return times.allSatisfy { $0 == 0 } }

        // The weighted total must also be possible within the occupied zones.
        let edges = [1] + zones.cutoffs + [65536]
        var minimum = 0.0
        var maximum = 0.0
        for (i, seconds) in times.enumerated() where seconds > 0 {
            let floor = max(low, edges[i])
            let ceiling = min(high, edges[i + 1] - 1)
            guard floor <= ceiling else { return false }
            minimum += Double(floor) * seconds
            maximum += Double(ceiling) * seconds
        }
        let tolerance = tracked * 1e-6
        return abs(times.reduce(0, +) - tracked) <= tolerance &&
            weighted >= minimum - tolerance && weighted <= maximum + tolerance
    }
}
