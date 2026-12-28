import Foundation

/// Presentation input, never a classifier. The caller supplies only qualified spans.
struct SleepTimeline {
    enum Stage: String, CaseIterable {
        case awake = "Awake", rem = "REM", light = "Light", deep = "Deep"
    }

    struct Span: Identifiable {
        let stage: Stage
        let interval: DateInterval
        var id: Date { interval.start }
    }

    let window: DateInterval
    let spans: [Span]
    let missing: TimeInterval
    let totals: [Stage: TimeInterval]

    init?(window: DateInterval, spans: [Span]) {
        guard window.duration > 0, window.duration.isFinite, !spans.isEmpty else { return nil }
        var cursor = window.start
        var gap: TimeInterval = 0
        var totals: [Stage: TimeInterval] = [:]
        for span in spans {
            guard span.interval.start >= cursor, span.interval.end <= window.end,
                  span.interval.duration > 0 else { return nil }
            gap += span.interval.start.timeIntervalSince(cursor)
            totals[span.stage, default: 0] += span.interval.duration
            cursor = span.interval.end
        }
        self.window = window
        self.spans = spans
        self.totals = totals
        missing = gap + window.end.timeIntervalSince(cursor)
    }

    func span(at time: Date) -> Span? {
        spans.first { $0.interval.start <= time && time < $0.interval.end }
    }

    var asleep: TimeInterval? {
        missing == 0 ? window.duration - (totals[.awake] ?? 0) : nil
    }

    var restorative: TimeInterval? {
        guard missing == 0, let rem = totals[.rem], let deep = totals[.deep] else { return nil }
        return rem + deep
    }

    /// Count only wake bouts bounded on both sides by sleep.
    var interruptions: Int? {
        guard missing == 0 else { return nil }
        let changes = zip(spans, spans.dropFirst()).filter { $0.stage == .awake && $1.stage != .awake }
        return changes.count - (spans.first?.stage == .awake && changes.count > 0 ? 1 : 0)
    }
}

/// R297, experimental only. Walch (2019), PhysioNet sleep-accel v1.0.0,
/// ODC-By, doi:10.13026/hmhs-py35. Refit with scripts/stage_experiment.py.
/// Never supply these estimates to sleep, recovery or restorative totals.
enum PulseStageExperiment {
    private static let stages: [SleepTimeline.Stage] = [.awake, .light, .deep, .rem]
    // Intercept, nightly deviation, elapsed hours, early-night decay, local deviation,
    // relative flatness, absolute local deviation and two context windows.
    private static let weights: [[Double]] = [
        [-2.68514070853, 0.027537890212, 0.205211999809, 8.21655444089, 0.0156889760694, 0.541399778001, 0.0847552449836, -0.0325149117975, -0.263868159908, 0.0876420894413, 0.184195142847, -0.0296694907658, 0.391376165914, -0.0573808713512, -0.100944074747],
        [0.399933706919, 0.133902560625, 0.0664370606781, 1.18129057505, -0.151915401355, -0.0600568049679, 0.0114452994366, -0.181991847034, 0.311052719434, -0.0627307357551, -0.108712282097, 0.0302328531749, 0.0607947559214, 0.00687922125159, -0.0705782868857],
        [3.92802060285, -0.00322702640372, -0.501554967555, -2.52203935124, -0.0148893046461, -0.453940272685, -0.145366269917, 0.275016309771, -0.123280271567, 0.0104140548589, -0.261712704847, -0.273331609704, -0.278658526021, 0.0532183158694, -0.00317661414585],
        [-1.64281360124, -0.158213424433, 0.229905907068, -6.8758056647, 0.151115729932, -0.0274027003481, 0.0491657254968, -0.0605095509394, 0.0760957120412, -0.0353254085451, 0.186229844097, 0.272768247295, -0.173512395815, -0.00271666576975, 0.174698975778],
    ]
    private static let transition: [[Double]] = [
        [0.782649253731, 0.201492537313, 0.000466417910448, 0.0153917910448],
        [0.0231335436383, 0.950157728707, 0.0115667718191, 0.015141955836],
        [0.0135305223411, 0.0368156073002, 0.949339207048, 0.000314663310258],
        [0.0124910778016, 0.0296216987866, 0.000178443968594, 0.957708779443],
    ]

    private static func median(_ values: [Double]) -> Double {
        let ordered = values.sorted()
        return (ordered[(ordered.count - 1) / 2] + ordered[ordered.count / 2]) / 2
    }

    private static func context(_ values: ArraySlice<Double>, center: Double) -> [Double] {
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        return [mean - center, variance.squareRoot(), (values.max() ?? mean) - mean, mean - (values.min() ?? mean)]
    }

    private static func normalized(_ values: [Double]) -> [Double] {
        let sum = values.reduce(0, +)
        return values.map { $0 / sum }
    }

    static func estimate(window: DateInterval, rates: [Double]) -> SleepTimeline? {
        guard (7200...39600).contains(rates.count), Double(rates.count) == window.duration,
              rates.allSatisfy({ (30...220).contains($0) }) else { return nil }
        let bpm = (0..<(rates.count / 30)).map { i in median(Array(rates[i*30..<(i+1)*30])) }
        let center = median(bpm)
        guard context(bpm[...], center: center)[1] >= 1 else { return nil }
        let flatness = bpm.indices.map { i in
            context(bpm[max(0, i-11)..<min(bpm.count, i+12)], center: center)[1]
        }
        let reference = max(1, median(flatness))
        var emissions = [[Double]]()
        var forward = [[Double]]()
        let classes = stages.indices
        for i in bpm.indices {
            let local = median(Array(bpm[max(0, i-90)..<min(bpm.count, i+91)]))
            var x = [1.0, bpm[i] - center, min(Double(i) / 120, 8), exp(-Double(i) / 60),
                     bpm[i] - local, min(5, flatness[i] / reference), abs(bpm[i] - local)]
            for radius in [5, 20] {
                let part = bpm[max(0, i-radius)..<min(bpm.count, i+radius+1)]
                x += context(part, center: center)
            }
            let logits = weights.map { row in zip(row, x).reduce(0.0) { $0 + $1.0 * $1.1 } }
            let peak = logits.max() ?? 0
            let emission = logits.map { exp(($0 - peak) / 4) }
            emissions.append(emission)
            var state = emission
            if let previous = forward.last {
                for c in classes {
                    state[c] *= classes.reduce(0.0) { $0 + previous[$1] * transition[$1][c] }
                }
            }
            forward.append(normalized(state))
        }

        var future = Array(repeating: 1.0, count: stages.count)
        var spans = [SleepTimeline.Span]()
        for i in bpm.indices.reversed() {
            let posterior = normalized(classes.map { forward[i][$0] * future[$0] })
            let ranked = classes.sorted { posterior[$0] > posterior[$1] }
            if posterior[ranked[0]] - posterior[ranked[1]] >= 0.40 {
                let stage = stages[ranked[0]]
                let start = window.start.addingTimeInterval(Double(i) * 30)
                var end = start.addingTimeInterval(30)
                if let next = spans.last, next.stage == stage, next.interval.start == end {
                    end = next.interval.end
                    spans.removeLast()
                }
                spans.append(.init(stage: stage, interval: DateInterval(start: start, end: end)))
            }
            let next = classes.map { emissions[i][$0] * future[$0] }
            future = normalized(classes.map { c in
                classes.reduce(0.0) { $0 + transition[c][$1] * next[$1] }
            })
        }
        return SleepTimeline(window: window, spans: spans.reversed())
    }
}
