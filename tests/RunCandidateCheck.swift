import Foundation

@main
struct RunCandidateCheck {
    typealias Experiment = MGRunExperiment
    typealias Label = Experiment.Label
    enum Pattern { case still, walk, cycle, rotation, mixed, rhythm(Int) }

    // Generated signals only. Names describe test patterns, not labeled human examples.
    static func fixture(_ patterns: [Pattern]) -> (Experiment.Motion, Experiment.Heart) {
        var motion = Experiment.Motion(origin: .liveMGFixture(session: 1), unit: .gravity,
                                       clock: .sourceMilliseconds(epoch: 1), uncertaintyMS: 2,
                                       periodMS: 50, samples: [])
        var heart = Experiment.Heart(origin: motion.origin, unit: .bpm, clock: motion.clock,
                                    uncertaintyMS: 3, periodMS: 1000, samples: [])
        for (i, pattern) in patterns.enumerated() {
            for slot in 0..<200 {
                let ms = 10_000 * i + 50 * slot + 25
                let angle = 2 * Double.pi * Double(ms) / 60_000
                let direction = SIMD3(0.36, 0.48, 0.80)
                let vector: SIMD3<Double>
                switch pattern {
                case .still: vector = direction
                case .walk: vector = direction * (1 + 0.28 * sin(108 * angle))
                case .cycle: vector = direction * (1 + 0.08 * sin(90 * angle))
                case .rotation: vector = SIMD3(cos(168 * angle), sin(168 * angle), 0)
                case .mixed: vector = direction * (1 + 0.22 * sin(156 * angle) + 0.22 * sin(180 * angle))
                case .rhythm(let rate): vector = direction * (1 + 0.35 * sin(Double(rate) * angle))
                }
                motion.samples.append(.init(ms: ms, value: vector))
            }
            for slot in 0..<10 {
                let pulse = Experiment.Pulse(bpm: 141 + slot, confirmedContact: true)
                heart.samples.append(.init(ms: i * 10_000 + 1000 * slot + 500, value: pulse))
            }
        }
        return (motion, heart)
    }

    static func main() throws {
        func labels(_ patterns: [Pattern]) throws -> [Label] {
            let (m, h) = fixture(patterns)
            return try Experiment.evaluate(motion: m, heart: h, durationMS: patterns.count * 10_000).map(\.label)
        }
        let run = Pattern.rhythm(168)
        let candidate = Label.candidate(cyclesPerMinute: 168)
        let mixed = try labels([.still, .walk, .cycle, .rotation, .mixed, run, run, run, .still])
        precondition(mixed == [.quiet, .ambiguous, .ambiguous, .ambiguous, .ambiguous,
                               candidate, candidate, candidate, .quiet])
        for rate in [141, 144, 165, 204, 207] {
            let expected: Label = (144...204).contains(rate) ? .candidate(cyclesPerMinute: rate) : .ambiguous
            let observed = try labels(Array(repeating: .rhythm(rate), count: 3))
            precondition(observed == Array(repeating: expected, count: 3))
        }
        let unstable = try labels([run, .rhythm(156), .rhythm(180)])
        precondition(unstable == [.brief, .brief, .brief])
        let (longMotion, longHeart) = fixture(Array(repeating: run, count: 7))
        func changed<T>(_ input: T, _ update: (inout T) -> Void) -> T {
            var copy = input
            update(&copy)
            return copy
        }
        let gap = changed(longHeart) { $0.samples.removeSubrange(30..<40) }
        let separated = try Experiment.evaluate(motion: longMotion, heart: gap, durationMS: 70_000)
        precondition(separated.map(\.label) == [candidate, candidate, candidate, .incomplete,
                                               candidate, candidate, candidate])
        precondition(separated[2].intervalMS.upperBound == 30_000 && separated[4].intervalMS.lowerBound == 40_000)
        let (m, h) = fixture([run, run, run])
        func reject(_ motion: Experiment.Motion?, _ heart: Experiment.Heart?, _ reason: Experiment.Failure,
                    duration: Int = 30_000) throws {
            do {
                _ = try Experiment.evaluate(motion: motion, heart: heart, durationMS: duration)
                preconditionFailure("Expected a rejected fixture")
            } catch let failure as Experiment.Failure { precondition(failure == reason) }
        }
        try reject(nil, h, .missing)
        try reject(m, nil, .missing)
        try reject(m, h, .timing, duration: 29_999)
        let origins: [Experiment.Origin?] = [nil, .phone, .external, .otherBand, .archive, .liveMGFixture(session: 2)]
        for origin in origins {
            try reject(changed(m) { $0.origin = origin }, h, .provenance)
            try reject(m, changed(h) { $0.origin = origin }, .provenance)
        }
        try reject(changed(m) { $0.samples = [] }, h, .missing)
        try reject(changed(m) { $0.unit = nil }, h, .units)
        try reject(m, changed(h) { $0.unit = .unknown }, .units)
        try reject(changed(m) { $0.clock = .arrival }, h, .clock)
        try reject(m, changed(h) { $0.clock = .sourceMilliseconds(epoch: 2) }, .clock)
        try reject(changed(m) { $0.uncertaintyMS = nil }, h, .clock)
        try reject(m, changed(h) { $0.uncertaintyMS = 23 }, .clock)
        try reject(changed(m) { $0.periodMS = 40 }, h, .timing)
        try reject(m, changed(h) { $0.periodMS = nil }, .timing)
        try reject(changed(m) { $0.samples[2].ms = 75 }, h, .timing)
        try reject(changed(m) { $0.samples.swapAt(5, 6) }, h, .timing)
        try reject(m, changed(h) { $0.samples[7].ms += 50 }, .timing)

        func breaksRun(_ motion: Experiment.Motion, _ heart: Experiment.Heart, _ reason: Label) throws {
            let result = try Experiment.evaluate(motion: motion, heart: heart, durationMS: 30_000)
            precondition(result.map(\.label) == [.brief, reason, .brief])
            precondition(result[1].intervalMS == 10_000..<20_000)
            precondition(result[1].motionCount == motion.samples.count - 400)
            precondition(result[1].heartCount == heart.samples.count - 20)
        }
        try breaksRun(changed(m) { $0.samples.remove(at: 200) }, h, .incomplete)
        try breaksRun(m, changed(h) { $0.samples.remove(at: 19) }, .incomplete)
        try breaksRun(changed(m) { $0.samples[240].interrupted = true }, h, .interrupted)
        try breaksRun(m, changed(h) { $0.samples[15].interrupted = true }, .interrupted)
        try breaksRun(changed(m) { $0.samples[222].value.z = .nan }, h, .invalid)
        try breaksRun(m, changed(h) { $0.samples[11].value.confirmedContact = false }, .invalid)
        try breaksRun(m, changed(h) { $0.samples[11].value.bpm = 0 }, .invalid)
        print("Synthetic MG fixtures passed for provenance, clocks, coverage, rhythm and abstention")
    }
}
