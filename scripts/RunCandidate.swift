import Foundation

// T30 offline experiment. No device adapter. All rates, limits and labels below are
// synthetic test choices, not MG specifications, step counts or validated run criteria.
enum MGRunExperiment {
    enum Origin: Equatable { case liveMGFixture(session: Int), otherBand, phone, external, archive }
    enum Clock: Equatable { case sourceMilliseconds(epoch: Int), arrival }
    enum Unit { case gravity, bpm, unknown }
    struct Sample<Value> {
        var ms: Int
        var value: Value
        var interrupted = false
    }
    struct Signal<Value> {
        var origin: Origin?
        var unit: Unit?
        var clock: Clock?
        var uncertaintyMS: Int?
        var periodMS: Int?
        var samples: [Sample<Value>]
    }
    typealias Motion = Signal<SIMD3<Double>>
    struct Pulse {
        var bpm: Int
        var confirmedContact: Bool
    }
    typealias Heart = Signal<Pulse>

    enum Failure: Error { case missing, provenance, units, clock, timing }
    enum Label: Equatable {
        case candidate(cyclesPerMinute: Int)
        case quiet, ambiguous, incomplete, interrupted, invalid, brief
    }
    struct Window: Equatable {
        let intervalMS: Range<Int>
        let motionCount: Int
        let heartCount: Int
        var label: Label
    }
    static let windowMS = 10_000
    static let motionPeriodMS = 50
    static let heartPeriodMS = 1_000

    // Both traces use one synthetic epoch starting at zero. Each time is the center of
    // a unique slot. Unknown timing, duplicate slots and reordered data fail closed.
    static func evaluate(motion: Motion?, heart: Heart?, durationMS: Int) throws -> [Window] {
        guard let motion, let heart, !motion.samples.isEmpty, !heart.samples.isEmpty else {
            throw Failure.missing
        }
        guard case .liveMGFixture(let session) = motion.origin, session > 0,
              motion.origin == heart.origin else { throw Failure.provenance }
        guard motion.unit == .gravity, heart.unit == .bpm else { throw Failure.units }
        guard case .sourceMilliseconds(let epoch) = motion.clock, epoch > 0,
              motion.clock == heart.clock, let a = motion.uncertaintyMS, let b = heart.uncertaintyMS,
              (0..<motionPeriodMS / 2).contains(a), (0..<motionPeriodMS / 2).contains(b),
              a + b < motionPeriodMS / 2 else { throw Failure.clock }
        guard (windowMS...3_600_000).contains(durationMS), durationMS.isMultiple(of: windowMS),
              motion.periodMS == motionPeriodMS, heart.periodMS == heartPeriodMS else { throw Failure.timing }

        func group<T>(_ signal: Signal<T>, period: Int) throws -> [Int: [Sample<T>]] {
            var previous = -1
            for sample in signal.samples {
                guard sample.ms > previous, sample.ms < durationMS, sample.ms % period == period / 2 else {
                    throw Failure.timing
                }
                previous = sample.ms
            }
            return Dictionary(grouping: signal.samples) { $0.ms / windowMS }
        }
        let axes = try group(motion, period: motionPeriodMS)
        let beats = try group(heart, period: heartPeriodMS)
        var windows: [Window] = []
        for index in 0..<(durationMS / windowMS) {
            let start = index * windowMS
            let m = axes[index] ?? []
            let h = beats[index] ?? []
            windows.append(Window(intervalMS: start..<(start + windowMS), motionCount: m.count,
                                  heartCount: h.count, label: classify(m, h)))
        }

        // Require at least three consecutive coherent windows. Never bridge a withheld window.
        var start = 0
        while start < windows.count {
            guard case .candidate(let rate) = windows[start].label else { start += 1; continue }
            var low = rate, high = rate
            var end = start + 1
            while end < windows.count, case .candidate(let next) = windows[end].label {
                low = min(low, next)
                high = max(high, next)
                guard high - low <= 12 else { break }
                end += 1
            }
            if end - start < 3 {
                for i in start..<end { windows[i].label = .brief }
            }
            start = end
        }
        return windows
    }

    private static func classify(_ motion: [Sample<SIMD3<Double>>], _ heart: [Sample<Pulse>]) -> Label {
        guard motion.count == windowMS / motionPeriodMS,
              heart.count == windowMS / heartPeriodMS else { return .incomplete }
        guard !motion.contains(where: \.interrupted), !heart.contains(where: \.interrupted) else {
            return .interrupted
        }
        // Pulse is a coincident coverage gate only. It cannot establish the activity.
        guard heart.allSatisfy({ $0.value.confirmedContact && (1...65535).contains($0.value.bpm) }) else {
            return .invalid
        }
        func squared(_ v: SIMD3<Double>) -> Double { v.x * v.x + v.y * v.y + v.z * v.z }
        let n = Double(motion.count)
        let magnitude = motion.map { squared($0.value).squareRoot() }
        guard magnitude.allSatisfy({ $0.isFinite && $0 > 0 }) else { return .invalid }
        let mean = magnitude.reduce(0, +) / n
        guard (0.75...1.25).contains(mean) else { return .invalid }
        let center = motion.reduce(SIMD3<Double>.zero) { $0 + $1.value } / n
        let variance = motion.reduce(0.0) { $0 + squared($1.value - center) } / n
        if variance < 0.02 * 0.02 { return .quiet }
        let signal = magnitude.map { $0 - mean }
        let energy = signal.reduce(0.0) { $0 + $1 * $1 }
        guard energy / n >= 0.12 * 0.12 else { return .ambiguous }

        // Project the centered magnitude onto a sinusoid grid. A dominant wrist
        // rhythm can also arise from other periodic movements, including cycling.
        var peak = 0.0
        var rate = 0
        for cycles in stride(from: 132, through: 216, by: 3) {
            let angle = 2 * Double.pi * Double(cycles) * Double(motionPeriodMS) / 60_000
            var real = 0.0, imaginary = 0.0
            for (index, value) in signal.enumerated() {
                real += value * cos(angle * Double(index))
                imaginary += value * sin(angle * Double(index))
            }
            let fraction = 2 * (real * real + imaginary * imaginary) / (n * energy)
            if fraction > peak { peak = fraction; rate = cycles }
        }
        guard peak >= 0.75, (144...204).contains(rate) else { return .ambiguous }
        return .candidate(cyclesPerMinute: rate)
    }
}
