import Foundation

struct HealthSource: Identifiable, Codable, Equatable {
    let id: String
    let name: String

    static func choices(_ sources: [HealthSource]) -> [HealthSource] {
        // Keep the latest display name. Two different apps can share one name.
        var known: Set<String> = []
        let unique = sources.filter { known.insert($0.id).inserted }
        let names = Dictionary(grouping: unique, by: \.name)
        return unique.map { item in
            guard let group = names[item.name], group.count > 1,
                  let position = group.firstIndex(where: { $0.id == item.id }) else { return item }
            return HealthSource(id: item.id, name: "\(item.name) (\(position + 1))")
        }
    }
}

struct HealthWorkout: Identifiable {
    let id: UUID
    let sport: String
    let start: Date
    let end: Date
    let duration: TimeInterval
    let source: HealthSource
    let meters: Double?
}

struct SleepSample {
    enum State {
        case asleep, core, deep, rem, awake, inBed, unknown

        var stage: SleepStage? {
            switch self {
            case .asleep: .unclear
            case .core: .core
            case .deep: .deep
            case .rem: .rem
            case .awake, .inBed, .unknown: nil
            }
        }
    }
    let start: Date
    let end: Date
    let state: State
    let sourceID: String
    let source: String
}

enum SleepStage: String, CaseIterable {
    case core = "Core"
    case deep = "Deep"
    case rem = "REM"
    case unclear = "Stage unclear"
}

struct SleepSegment: Identifiable, Equatable {
    let start: Date
    var end: Date
    let stage: SleepStage
    var id: Date { start }
    var duration: TimeInterval { end.timeIntervalSince(start) }
}

struct SleepBlock: Identifiable, Equatable {
    let start: Date
    private(set) var end: Date
    let source: String
    private(set) var segments: [SleepSegment]
    var id: Date { start }
    var duration: TimeInterval { end.timeIntervalSince(start) }

    static func recorded(_ samples: [SleepSample], in window: Range<Date>) -> [SleepBlock] {
        guard !window.isEmpty else { return [] }
        let valid = samples.filter {
            $0.end.timeIntervalSince($0.start).isFinite && $0.start < $0.end &&
            $0.start < window.upperBound && $0.end > window.lowerBound
        }
        var selected: [SleepBlock] = []
        var latest = (Date.distantPast, "")
        for (id, samples) in Dictionary(grouping: valid, by: \.sourceID) {
            let blocks = reconcile(samples, in: window)
            if let end = blocks.first?.end, (end, id) > latest {
                latest = (end, id)
                selected = blocks
            }
        }
        return selected
    }

    private static func reconcile(_ samples: [SleepSample], in window: Range<Date>) -> [SleepBlock] {
        guard let latest = samples.filter({ $0.state.stage != nil }).max(by: {
            ($0.end, $0.source) < ($1.end, $1.source)
        }) else { return [] }

        // Apply all changes at a boundary together so duplicates and touching samples are order-independent.
        var changes: [Date: [SleepSample.State: Int]] = [:]
        for sample in samples where sample.state != .inBed {
            let start = max(sample.start, window.lowerBound)
            let end = min(sample.end, window.upperBound)
            changes[start, default: [:]][sample.state, default: 0] += 1
            changes[end, default: [:]][sample.state, default: 0] -= 1
        }
        var active: [SleepSample.State: Int] = [:]
        var blocks: [SleepBlock] = []
        let boundaries = changes.keys.sorted()
        for (start, end) in zip(boundaries, boundaries.dropFirst()) {
            for (state, delta) in changes[start, default: [:]] {
                active[state, default: 0] += delta
                if active[state] == 0 { active[state] = nil }
            }
            guard active[.awake] == nil, active[.unknown] == nil else { continue }
            let stages = active.keys.compactMap(\.stage)
            guard let first = stages.first else { continue }
            let stage = stages.count == 1 ? first : SleepStage.unclear
            let segment = SleepSegment(start: start, end: end, stage: stage)
            if let index = blocks.indices.last, blocks[index].end == start {
                blocks[index].end = end
                if let last = blocks[index].segments.indices.last, blocks[index].segments[last].stage == stage {
                    blocks[index].segments[last].end = end
                } else {
                    blocks[index].segments.append(segment)
                }
            } else {
                blocks.append(SleepBlock(start: start, end: end, source: latest.source, segments: [segment]))
            }
        }
        return blocks.reversed()
    }
}

struct SleepSummary {
    struct Row: Identifiable {
        let start: Date
        let segments: [SleepSegment]
        var id: Date { start }
        var duration: TimeInterval { segments.reduce(0) { $0 + $1.duration } }
    }

    static let day: TimeInterval = 24 * 3600
    let window: Range<Date>
    let blocks: [SleepBlock]
    let rows: [Row]
    let durations: [SleepStage: TimeInterval]
    var total: TimeInterval { blocks.reduce(0) { $0 + $1.duration } }

    init(samples: [SleepSample], endingAt end: Date) {
        let start = end.addingTimeInterval(-7 * Self.day)
        window = start..<end
        blocks = SleepBlock.recorded(samples, in: window)
        let segments = blocks.reversed().flatMap(\.segments)
        durations = segments.reduce(into: [:]) { $0[$1.stage, default: 0] += $1.duration }
        // Split only for plotting. Original intervals stay intact across row boundaries and DST.
        rows = (0..<7).map { index in
            let lower = start.addingTimeInterval(Double(index) * Self.day)
            let upper = lower.addingTimeInterval(Self.day)
            return Row(start: lower, segments: segments.compactMap { segment in
                let left = max(lower, segment.start)
                let right = min(upper, segment.end)
                guard left < right else { return nil }
                return SleepSegment(start: left, end: right, stage: segment.stage)
            })
        }
    }
}

enum HealthMetric: String, CaseIterable {
    case resting = "Resting heart rate"
    case variability = "HRV (SDNN)"
    case oxygen = "Blood oxygen"
    case respiration = "Respiratory rate"
    case mass = "Weight"
    case lean = "Lean body mass"
    case fat = "Body fat"

    var unitLabel: String {
        switch self {
        case .resting: "bpm"
        case .variability: "ms"
        case .respiration: "breaths/min"
        case .oxygen, .fat: "%"
        case .mass, .lean: "kg"
        }
    }

    func displayValue(_ raw: Double) -> Double? {
        guard raw.isFinite, raw >= 0 else { return nil }
        if self == .oxygen || self == .fat { return raw <= 1 ? raw * 100 : nil }
        return raw
    }
}
