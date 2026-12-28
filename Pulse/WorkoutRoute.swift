import Foundation

/// Phone fixes on the workout clock, including pauses. Only retained, connected steps
/// contribute to distance and pace. No extrapolation to the full workout duration.
struct WorkoutRoute: Codable, Equatable, Sendable {
    struct Point: Codable, Equatable, Sendable {
        let elapsed: TimeInterval
        let latitude: Double
        let longitude: Double
        let horizontalAccuracy: Double
        let startsSegment: Bool
        // Only longer steps need intermediate usable fix times. No extra positions.
        var via: [TimeInterval]?

        fileprivate var usable: Bool {
            elapsed.isFinite && elapsed >= 0 && (-90...90).contains(latitude) &&
            (-180...180).contains(longitude) && horizontalAccuracy > 0 && horizontalAccuracy <= 15
        }

        fileprivate func continuous(since anchor: TimeInterval) -> Bool {
            if elapsed - anchor <= maximumGap { return via == nil }
            guard elapsed - anchor <= maximumStep, let via, (1...4).contains(via.count) else { return false }
            var last = anchor
            for time in via {
                guard time > last, time - last <= maximumGap else { return false }
                last = time
            }
            return elapsed > last && elapsed - last <= maximumGap
        }

        // Spherical haversine. The squared half-angle takes the short arc across ±180°.
        fileprivate func displacement(from other: Point) -> Double {
            let radians = Double.pi / 180
            let dy = sin((latitude - other.latitude) * radians / 2)
            let dx = sin((longitude - other.longitude) * radians / 2)
            let h = dy * dy + cos(latitude * radians) * cos(other.latitude * radians) * dx * dx
            let meters = 2 * 6_371_008.8 * asin(min(1, h.squareRoot()))
            return meters > max(3, horizontalAccuracy + other.horizontalAccuracy) ? meters : 0
        }
    }

    // Provisional acquisition limits. Stop retaining points at capacity, never evict the start.
    static let maximumPoints = 20_000
    private static let maximumGap: TimeInterval = 15
    private static let maximumStep: TimeInterval = 45
    private static let maximumSpeed = 25.0 // meters per second
    private(set) var points: [Point] = []
    private(set) var distanceMeters = 0.0
    private(set) var coveredSeconds: TimeInterval = 0
    var full: Bool { points.count >= Self.maximumPoints }
    var secondsPerKilometer: Double? { distanceMeters > 0 ? 1000 * coveredSeconds / distanceMeters : nil }

    // Also check jumps against the last usable fix, even if it fell inside the jitter radius.
    private var previous: Point?
    private var lastElapsed: TimeInterval = -1
    private var lastReceipt: TimeInterval = -1

    init() {}

    mutating func endSegment() { previous = nil }

    // A timer losing its MG signal can stop at the last heart-rate reading.
    mutating func trim(to elapsed: TimeInterval) {
        endSegment()
        guard elapsed.isFinite, elapsed >= 0 else { self = Self(); return }
        guard let last = points.last, last.elapsed > elapsed else { return }
        let original = points
        self = Self()
        for point in original.prefix(while: { $0.elapsed <= elapsed }) { _ = retain(point) }
        lastElapsed = points.last?.elapsed ?? -1
    }

    /// Returns true only for a retained point. Both timestamps are seconds since timer start.
    @discardableResult
    mutating func add(elapsed: TimeInterval, latitude: Double, longitude: Double,
                      horizontalAccuracy: Double, receivedElapsed: TimeInterval) -> Bool {
        guard !full, elapsed >= 0, elapsed > lastElapsed, receivedElapsed >= lastReceipt,
              (0...5).contains(receivedElapsed - elapsed) else {
            endSegment()
            return false
        }
        lastElapsed = elapsed
        lastReceipt = receivedElapsed
        let contiguous = previous.map { elapsed - $0.elapsed <= Self.maximumGap } ?? false
        let begins = !contiguous || elapsed - (points.last?.elapsed ?? elapsed) > Self.maximumStep
        var point = Point(elapsed: elapsed, latitude: latitude, longitude: longitude,
                          horizontalAccuracy: horizontalAccuracy, startsSegment: begins)
        guard point.usable else { endSegment(); return false }
        if contiguous, let previous, let anchor = points.last, previous.elapsed != anchor.elapsed {
            guard point.displacement(from: previous) <= Self.maximumSpeed * (elapsed - previous.elapsed) else {
                endSegment()
                return false
            }
            if !begins, elapsed - anchor.elapsed > Self.maximumGap {
                // Keep the last fix before each 15 s limit. Every two such fixes
                // advance more than 15 s, so a 45 s step needs at most four.
                var via = previous.via ?? []
                if elapsed - (via.last ?? anchor.elapsed) > Self.maximumGap { via.append(previous.elapsed) }
                point.via = via
            }
        }
        previous = point
        return retain(point)
    }

    private mutating func retain(_ point: Point) -> Bool {
        guard !full, point.usable, point.elapsed > (points.last?.elapsed ?? -1) else { return false }
        if point.startsSegment {
            guard point.via == nil else { return false }
        } else {
            guard let prior = points.last else { return false }
            let seconds = point.elapsed - prior.elapsed
            let meters = point.displacement(from: prior)
            guard point.continuous(since: prior.elapsed), meters <= Self.maximumSpeed * seconds else {
                endSegment()
                return false
            }
            guard meters > 0 else { return false }
            distanceMeters += meters
            coveredSeconds += seconds
        }
        points.append(point)
        return true
    }

    func valid(elapsed: TimeInterval) -> Bool {
        guard elapsed.isFinite, let last = points.last else { return false }
        return last.elapsed <= elapsed
    }

    // Only points persist. Rebuild totals with the same step checks. A restored route
    // cannot connect to the next fix without an explicit new segment.
    private enum CodingKeys: String, CodingKey { case points }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.points == rhs.points }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var entries = try container.nestedUnkeyedContainer(forKey: .points)
        while !entries.isAtEnd {
            guard !full, retain(try entries.decode(Point.self)) else {
                throw DecodingError.dataCorruptedError(in: entries, debugDescription: "Invalid workout route")
            }
        }
        lastElapsed = points.last?.elapsed ?? -1
    }
}

extension WorkoutRoute {
    struct Split {
        let segment: Int
        let meters: Double
        let seconds: Double
        var secondsPerKilometer: Double { 1000 * seconds / meters }
    }

    /// A break closes a partial split. Only apportion time within a single accepted GPS step.
    var splits: [Split] {
        var rows: [Split] = []
        var segment = 1
        var meters = 0.0
        var seconds = 0.0
        func close() {
            if meters > 0 { rows.append(Split(segment: segment, meters: meters, seconds: seconds)) }
            meters = 0
            seconds = 0
        }
        for (from, to) in zip(points, points.dropFirst()) {
            if to.startsSegment {
                close()
                segment += 1
                continue
            }
            let distance = to.displacement(from: from)
            let duration = to.elapsed - from.elapsed
            var remaining = distance
            while remaining > 0 {
                let amount = min(remaining, 1000 - meters)
                meters += amount
                seconds += duration * amount / distance
                remaining -= amount
                if meters >= 1000 { close() }
            }
        }
        close()
        return rows
    }
}
