import Foundation

@main
struct RunHeartRateCheck {
    static func main() throws {
        let date = Date(timeIntervalSince1970: 1_000_000)
        let zones = HeartZones(cutoffs: [100, 120, 140, 160], effective: date)
        precondition(zones.valid)
        precondition([1, 99, 100, 119, 120, 140, 160, 65535].map(zones.zone) == [1, 1, 2, 2, 3, 4, 5, 5])
        precondition(HeartZones(cutoffs: [2, 3, 4, 65535], effective: date).valid)
        for invalid in [[1, 2, 3, 4], [2, 4, 3, 5], [2, 3, 3, 4], [2, 3, 4, 65536], [2], [2, 3, 4, 5, 6]] {
            precondition(!HeartZones(cutoffs: invalid, effective: date).valid)
        }
        let badDate = HeartZones(cutoffs: zones.cutoffs, effective: Date(timeIntervalSince1970: .infinity))
        precondition(!RunEffort(zones: badDate).valid(active: 2))

        var run = RunEffort(zones: zones)
        precondition(run.valid(active: 0) && run.count == 0 && run.average == nil)
        let empty = try JSONDecoder().decode(RunEffort.self, from: JSONEncoder().encode(run))
        precondition(empty == run && empty.valid(active: 5) && !empty.valid(active: -1))
        run.receive(bpm: 90, elapsed: 0, startsSegment: true)
        precondition(run.valid(active: 0) && run.average == nil && run.low == 90 && run.high == 90)
        run.receive(bpm: 120, elapsed: 2, startsSegment: false)
        run.receive(bpm: 165, elapsed: 2.5, startsSegment: false)
        precondition(run.average == 96 && run.tracked == 2.5 && run.times == [2, 0, 0.5, 0, 0])
        run.receive(bpm: 150, elapsed: 4.501, startsSegment: false)
        run.receive(bpm: 80, elapsed: 5, startsSegment: true)
        precondition(run.count == 5 && run.low == 80 && run.high == 165 && run.tracked == 2.5)
        precondition(run.valid(active: 5) && !run.valid(active: 2) && !run.valid(active: .infinity))

        var plain = RunEffort(zones: nil)
        plain.receive(bpm: 1, elapsed: 0, startsSegment: false)
        for (bpm, elapsed) in [(0, 0.2), (65536, 0.5), (100, -1), (100, .nan), (100, .infinity)] {
            plain.receive(bpm: bpm, elapsed: elapsed, startsSegment: false)
        }
        plain.receive(bpm: 65535, elapsed: 1, startsSegment: false)
        plain.receive(bpm: 100, elapsed: 1, startsSegment: false)
        plain.receive(bpm: 100, elapsed: 0.5, startsSegment: false)
        plain.receive(bpm: 75, elapsed: 2, startsSegment: false)
        plain.receive(bpm: 80, elapsed: 3, startsSegment: false)
        precondition(plain.count == 4 && plain.low == 1 && plain.high == 65535)
        precondition(plain.average == 75 && plain.tracked == 1 && plain.times == [0, 0, 0, 0, 0])
        precondition(plain.valid(active: 3))

        let data = try JSONEncoder().encode(run)
        var restored = try JSONDecoder().decode(RunEffort.self, from: data)
        precondition(restored == run && restored.valid(active: 5))
        restored.receive(bpm: 90, elapsed: 6, startsSegment: false)
        precondition(restored.tracked == run.tracked && restored.count == run.count + 1)
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(Set(object.keys) == ["version", "zones", "count", "low", "high", "weighted", "tracked", "times"])
        for (key, value) in [("version", 2 as Any), ("count", 0), ("count", 2), ("low", 0),
                             ("high", 72), ("weighted", -1), ("weighted", 9999), ("times", [1]),
                             ("times", [0, 0, 0, 0, 0]), ("times", [-1, 2, 1.5, 0, 0]),
                             ("times", [0, 0, 0, 0, 2.5])] {
            var modified = object
            modified[key] = value
            let damaged = try JSONSerialization.data(withJSONObject: modified)
            let decoded = try JSONDecoder().decode(RunEffort.self, from: damaged)
            precondition(!decoded.valid(active: 5))
        }
        print("Run heart-rate boundaries, coverage, weighting and persistence passed")
    }
}
