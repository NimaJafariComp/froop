import Foundation

@main
struct WorkoutRouteCheck {
    // Invented angles only. One thousandth of a degree along the model's equator.
    private static let arc = 111.19508023

    @discardableResult
    private static func fix(_ route: inout WorkoutRoute, _ time: Double, _ longitude: Double,
                            latitude: Double = 0, accuracy: Double = 2, age: Double = 0) -> Bool {
        route.add(elapsed: time, latitude: latitude, longitude: longitude,
                  horizontalAccuracy: accuracy, receivedElapsed: time + age)
    }

    static func main() throws {
        var route = WorkoutRoute()
        precondition(!route.valid(elapsed: 1) && route.secondsPerKilometer == nil)
        fix(&route, 1, 179.9995)
        fix(&route, 11, -179.9995)
        precondition(abs(route.distanceMeters - arc) < 0.00001 && route.coveredSeconds == 10)
        route.endSegment()
        fix(&route, 13, 0, latitude: 60)
        fix(&route, 18, 0.001, latitude: 60)
        fix(&route, 34, 0.002, latitude: 60)
        precondition(route.points.map(\.startsSegment) == [true, false, true, false, true])
        precondition(abs(route.distanceMeters - 1.5 * arc) < 0.00001 && route.coveredSeconds == 15)
        precondition(abs(route.secondsPerKilometer! - 10_000 / arc) < 0.00001)
        precondition(route.valid(elapsed: 34) && !route.valid(elapsed: 33) && !route.valid(elapsed: .infinity))

        var restored = try JSONDecoder().decode(WorkoutRoute.self, from: JSONEncoder().encode(route))
        precondition(restored == route && restored.distanceMeters == route.distanceMeters && restored.coveredSeconds == 15)
        fix(&restored, 35, 0.0021, latitude: 60)
        precondition(restored.points.last?.startsSegment == true && restored.coveredSeconds == 15)

        // The last accepted MG reading preceded pause. Drop the later fixes without interpolation.
        route.trim(to: 16)
        precondition(route.points.map(\.elapsed) == [1, 11, 13] && route.coveredSeconds == 10)
        precondition(abs(route.distanceMeters - arc) < 0.00001)
        fix(&route, 20, 0.001, latitude: 60)
        precondition(route.points.last?.startsSegment == true && route.coveredSeconds == 10)
        route.trim(to: 11)
        precondition(route.points.count == 2 && route.valid(elapsed: 11))
        route.trim(to: 0)
        precondition(route.points.isEmpty && route.distanceMeters == 0 && route.secondsPerKilometer == nil)

        var long = WorkoutRoute()
        for step in 0...12 { fix(&long, Double(step * 10), 0.001 * Double(step)) }
        long.endSegment()
        fix(&long, 200, 1.0)
        fix(&long, 210, 1.001)
        let splits = long.splits
        precondition(splits.count == 3 && splits[0].meters == 1000 && splits[1].meters < 1000)
        precondition(splits[1].segment == 1 && splits[2].segment == 2)
        precondition(abs(splits[0].secondsPerKilometer - 10_000 / arc) < 0.001)
        precondition(abs(splits.reduce(0) { $0 + $1.meters } - long.distanceMeters) < 0.00001)
        precondition(abs(splits.reduce(0) { $0 + $1.seconds } - long.coveredSeconds) < 0.00001)
        checkBreaks()
        try checkSlowWalk()
        try checkStored()
        print("Synthetic phone route distance, elapsed coverage, interruptions, trimming and storage limits passed")
    }

    private static func checkSlowWalk() throws {
        var walk = WorkoutRoute()
        // 1 m/s with two 10 m uncertainty radii takes over 15 s to clear jitter.
        for time in 0...100 {
            fix(&walk, Double(time), Double(time) * 0.001 / arc, accuracy: 10)
        }
        precondition((80...100).contains(walk.coveredSeconds))
        precondition(abs(walk.distanceMeters - walk.coveredSeconds) < 0.00001)
        precondition(abs(walk.secondsPerKilometer! - 1000) < 0.00001)
        precondition(walk.points.dropFirst().allSatisfy { !$0.startsSegment && $0.via != nil })
        let restored = try JSONDecoder().decode(WorkoutRoute.self, from: JSONEncoder().encode(walk))
        precondition(restored == walk && restored.coveredSeconds == walk.coveredSeconds)
        fix(&walk, 116, 0.002, accuracy: 10)
        precondition(walk.points.last?.startsSegment == true && walk.coveredSeconds == restored.coveredSeconds)

        var sparse = WorkoutRoute()
        for t in [0, 1, 16, 17, 32] {
            fix(&sparse, Double(t), Double(t % 2) * 0.00005, accuracy: 10)
        }
        precondition(sparse.points.count == 1 && sparse.distanceMeters == 0)
        fix(&sparse, 45, 0.0003, accuracy: 10)
        precondition(sparse.coveredSeconds == 45 && sparse.points.last?.via == [1, 16, 17, 32])
        for t in 46...91 { fix(&sparse, Double(t), 0.0003, accuracy: 10) }
        precondition(sparse.coveredSeconds == 45 && sparse.points.last?.startsSegment == true)
    }

    private static func checkBreaks() {
        var route = WorkoutRoute()
        fix(&route, 0, 0)
        precondition(!fix(&route, 1, 0.00003)) // under the two uncertainty radii
        precondition(!fix(&route, 2, 0.00001, accuracy: 0.5))
        precondition(route.points.count == 1 && route.secondsPerKilometer == nil)
        precondition(fix(&route, 3, 0.0001) && route.coveredSeconds == 3)
        precondition(!fix(&route, 10, 0.00011))
        precondition(!fix(&route, 11, 0.001)) // jump from the most recent fix, hidden by a longer anchor
        fix(&route, 12, 0.0002)
        precondition(route.points.last?.startsSegment == true && route.coveredSeconds == 3)

        for invalid in [
            { (r: inout WorkoutRoute) in fix(&r, 2, 0, accuracy: 0) },
            { r in fix(&r, 2, 0, accuracy: 15.01) }, { r in fix(&r, 2, 0, accuracy: .nan) },
            { r in fix(&r, 2, .infinity) }, { r in fix(&r, 2, 181) }, { r in fix(&r, 2, 0, latitude: -91) },
            { r in fix(&r, 2, 0, age: -0.01) }, { r in fix(&r, 2, 0, age: 5.01) },
            { r in fix(&r, 1, 0) }, { r in fix(&r, 0, 0) }, { r in fix(&r, .nan, 0) },
            { r in fix(&r, 2, 0.001) }
        ] {
            var test = WorkoutRoute()
            fix(&test, 1, 0)
            precondition(!invalid(&test))
            precondition(fix(&test, 8, 0.0001) && test.points.last?.startsSegment == true)
            precondition(test.coveredSeconds == 0 && test.distanceMeters == 0)
        }
        var limit = WorkoutRoute()
        fix(&limit, 0, 0, accuracy: 15, age: 5)
        fix(&limit, 15, 0.001)
        precondition(limit.coveredSeconds == 15)
    }

    private static func checkStored() throws {
        typealias Point = WorkoutRoute.Point
        struct Wire: Encodable { let points: [Point] }
        func reject(_ points: [Point]) throws {
            let data = try JSONEncoder().encode(Wire(points: points))
            do {
                _ = try JSONDecoder().decode(WorkoutRoute.self, from: data)
                preconditionFailure("Malformed route accepted")
            } catch is DecodingError {}
        }
        func point(_ time: Double, _ lon: Double, first: Bool = false, accuracy: Double = 2,
                   via: [TimeInterval]? = nil) -> Point {
            Point(elapsed: time, latitude: 0, longitude: lon, horizontalAccuracy: accuracy,
                  startsSegment: first, via: via)
        }
        let start = point(0, 0, first: true)
        try reject([point(0, 0)])
        try reject([start, start])
        try reject([start, point(1, 0.001)])
        try reject([start, point(16, 0.001)])
        try reject([start, point(16, 0.001, first: true, via: [10])])
        try reject([start, point(12, 0.001, via: [8])])
        try reject([start, point(25, 0.001, via: [9])])
        try reject([start, point(25, 0.001, via: [16])])
        try reject([start, point(25, 0.001, via: [14, 13])])
        try reject([start, point(25, 0.001, via: [14, 25])])
        try reject([start, point(46, 0.001, via: [15, 30, 45])])
        try reject([start, point(1, 0.00001)])
        try reject([start, point(2, 0.0001, accuracy: -1)])
        try reject([start, point(2, 181, first: true)])
        var full = WorkoutRoute()
        for n in 0..<WorkoutRoute.maximumPoints {
            precondition(fix(&full, Double(n), Double(n) / 10_000))
        }
        let next = Double(WorkoutRoute.maximumPoints)
        precondition(full.full && !fix(&full, next, next / 10_000) && full.points.first == start)
        try reject(full.points + [point(next, next / 10_000)])
    }
}
