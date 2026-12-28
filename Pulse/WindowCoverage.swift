import Foundation

enum Edwards {
    static let maximumRange = 100...240

    // Weight 0 below half of the measured maximum, then 1...5 in ten-percent bands.
    static func weight(bpm: Int, maximum: Int) -> Int? {
        guard maximumRange.contains(maximum), (1...maximum).contains(bpm) else { return nil }
        return min(5, max(0, 10 * bpm / maximum - 4))
    }

    /// Preserve the measured time in each intensity band, including the
    /// below-50% band. An empty time slot is different from a measured zero.
    struct Profile: Equatable, Sendable {
        struct Slot: Equatable, Sendable {
            var seconds = 0.0
            var weightedSeconds = 0.0

            mutating func add(seconds: Double, weight: Int) {
                self.seconds += seconds
                weightedSeconds += seconds * Double(weight)
            }
        }

        let width: TimeInterval
        private(set) var slots: [Int: Slot] = [:]
        private(set) var secondsByWeight = Array(repeating: 0.0, count: 6)
        private(set) var lastReceipt = 0.0
        private var weightedSeconds = 0.0
        var load: Double { weightedSeconds / 60 }

        // B398 scale for the recorded interval only. Never extrapolate across gaps.
        var recordedStrain: Double? {
            guard secondsByWeight.reduce(0, +) >= 60, load.isFinite, load >= 0 else { return nil }
            return 21 * min(1, log1p(load) / log1p(24 * 60 * 5.0))
        }

        init(width: TimeInterval) { self.width = width }

        // Verified pairs last at most two seconds and cross at most one boundary.
        mutating func add(weight: Int, seconds: TimeInterval, through end: TimeInterval) {
            lastReceipt = end
            guard seconds > 0 else { return }
            secondsByWeight[weight] += seconds
            weightedSeconds += seconds * Double(weight)
            let start = max(0, end - seconds)
            let index = Int(start / width)
            let beforeEdge = min(seconds, Double(index + 1) * width - start)
            slots[index, default: Slot()].add(seconds: beforeEdge, weight: weight)
            if seconds > beforeEdge {
                slots[index + 1, default: Slot()].add(seconds: seconds - beforeEdge, weight: weight)
            }
        }
    }
}

/// Supply adjacent receipts from one MG recording per pair, sorted across all
/// recordings by the first receipt's wall time. Include pairs straddling either edge.
struct WindowCoverage: Sendable {
    struct Point: Sendable {
        let received: Date
        let elapsed: Double
        let hasRR: Bool
        let bpm: Int
        var intervalBytes: Data? = nil
        var contactConfirmed = false

        func matches(origin: Date) -> Bool {
            (1...65535).contains(bpm) && elapsed >= 0 && elapsed.isFinite &&
            received < .distantFuture && origin > .distantPast &&
            (elapsed == 0 ? received == origin : received > origin) &&
            abs(received.timeIntervalSince(origin) - elapsed) <= 1
        }

        func follows(_ previous: Point) -> Bool {
            let wall = received.timeIntervalSince(previous.received)
            let delta = elapsed - previous.elapsed
            return wall > 0 && delta > 0 && abs(wall - delta) <= 1
        }
    }

    struct Quarter: Sendable, Equatable {
        let heart: TimeInterval
        let intervals: TimeInterval
        // Only populated for complete, single-recording blocks that qualify below.
        var average: Double?
    }

    struct BlockAverage: Sendable, Equatable {
        let start: Date
        let average: Double
    }

    struct BeatMinute: Sendable, Equatable {
        let time: DateInterval
        let bpm: Double
        let rmssdMS: Double
    }

    struct Summary: Sendable, Equatable {
        let seconds: TimeInterval
        let missing: TimeInterval
        let intervalSeconds: TimeInterval
        var average: Double?
        var overlap = false
        var storedSeconds: TimeInterval = 0
        var loadProfile: Edwards.Profile?
        var aerobicLoad: Double? { loadProfile?.load }
        var exceedsMaximum = false
        var partial: Bool { missing > 0 }
        var zones: HeartZones?
        var zoneTimes: [TimeInterval]?
        var zoneGroups: (lower: TimeInterval, upper: TimeInterval)? {
            guard let times = zoneTimes, times.count == 5, !overlap else { return nil }
            return (times.prefix(3).reduce(0, +), times.suffix(2).reduce(0, +))
        }
        var quarters: [Date: Quarter] = [:]
        // An HR-only query omits quarter details. Zero is meaningful only if we checked the fields.
        var checkedIntervalSeconds: TimeInterval? { quarters.isEmpty ? nil : intervalSeconds }
        var completeQuarters = 0
        var peak: BlockAverage?
        var lowest: BlockAverage?
        var firstBlock: BlockAverage?
        var lastBlock: BlockAverage?
        // Match the two whole-bpm values displayed alongside the difference.
        var changeBPM: Int? {
            guard let firstBlock, let lastBlock, firstBlock.start < lastBlock.start else { return nil }
            return Int(lastBlock.average.rounded()) - Int(firstBlock.average.rounded())
        }
        var changeDescription: String? {
            guard let change = changeBPM else { return nil }
            return change == 0 ? "Same rounded average" : "\(abs(change)) bpm \(change > 0 ? "higher" : "lower")"
        }
        var rises: [DateInterval] = []
        var longestStretch: DateInterval?
        var longestIntervalDelivery: DateInterval?
        var longestBeatStretch: DateInterval?
        var beatChecks = BeatChecks()
        var beatSpans: [BeatSpan] = []
        // Experimental milliseconds at an assumed 1,024 ticks/s. Normal beats are unverified.
        var experimentalRMSSD: Double?
        var rmssdBlocks = 0
        var beatMinutes: [BeatMinute] = []
        var experimentalBreaths: Double?
        var breathBlocks = 0
        var longestGap: DateInterval?
        var gapCount = 0

        func unloggedRises(excluding workouts: [RunRecord]) -> [DateInterval] {
            rises.filter { rise in
                !workouts.contains { $0.start < rise.end && rise.start < $0.end }
            }
        }
    }

    // Start times are sorted, so only the furthest covered endpoint is needed.
    private struct Union: Sendable {
        struct Block: Sendable {
            var seconds: TimeInterval = 0
            var weighted = 0.0
            var recording: Int64?

            mutating func add(_ duration: TimeInterval, bpm: Int, recording: Int64?) {
                if seconds == 0 { self.recording = recording }
                else if self.recording != recording { self.recording = nil }
                seconds += duration
                weighted += duration * Double(bpm)
            }
        }

        var end = Date.distantPast
        var seconds: TimeInterval = 0
        var bins: [Date: Block] = [:]

        mutating func add(_ start: Date, _ stop: Date, origin: Date?, bpm: Int = 0,
                          width: TimeInterval = RateWindow.quarterHour, recording: Int64? = nil) {
            let uncovered = max(end, start)
            guard stop > uncovered else { return }
            seconds += stop.timeIntervalSince(uncovered)
            end = stop
            guard let origin else { return }
            // A qualifying pair spans at most two seconds and can cross just one boundary.
            let slot = origin.addingTimeInterval(floor(uncovered.timeIntervalSince(origin) / width) * width)
            let edge = slot.addingTimeInterval(width)
            bins[slot, default: Block()].add(min(stop, edge).timeIntervalSince(uncovered), bpm: bpm, recording: recording)
            if stop > edge { bins[edge, default: Block()].add(stop.timeIntervalSince(edge), bpm: bpm, recording: recording) }
        }
    }

    private let window: DateInterval
    private let quarterOrigin: Date?
    private var lastStart = Date.distantPast
    private var valid = true
    private var heart = Union()
    private var storedSeconds: TimeInterval = 0

    struct StoredPair: Sendable {
        let start: Date
        let bpm, nextBPM: Int
    }

    // Keep only whole, consecutive band pairs outside phone coverage. Never
    // treat packet arrival time as measurement time or manufacture beat fields.
    mutating func addStored(_ pair: StoredPair) {
        let end = pair.start.addingTimeInterval(1)
        guard pair.start >= window.start, end <= window.end, pair.start >= heart.end,
              (30...220).contains(pair.bpm), (30...220).contains(pair.nextBPM) else { return }
        if let maximum, end < window.end, pair.nextBPM > maximum { exceedsMaximum = true }
        include(Point(received: pair.start, elapsed: 0, hasRR: false, bpm: pair.bpm),
                Point(received: end, elapsed: 1, hasRR: false, bpm: pair.nextBPM),
                recording: nil, previousID: nil)
        storedSeconds += 1
    }
    private var stretch: (start: Date, recording: Int64)?
    private var longestStretch: DateInterval?
    private struct IntervalRun {
        var start: Date?
        var longest: DateInterval?

        mutating func extend(from first: Date, to last: Date) {
            let run = DateInterval(start: start ?? first, end: last)
            start = run.start
            if run.duration > (longest?.duration ?? 0) { longest = run }
        }
    }
    private var delivered = IntervalRun()
    private var confirmed = IntervalRun()
    private var beatChecks = BeatChecks()
    struct BeatSpan: Sendable, Equatable {
        let recording: Int64
        let first, last: Int64
    }
    private var beatSpans: [BeatSpan] = []
    private var block = BeatBlock()
    private var squaredDifferences = 0.0
    private var differences = 0
    private var rmssdBlocks = 0
    private var beatMinutes: [BeatMinute] = []
    private var breathPeaks = [Int]()

    struct BeatChecks: Equatable, Sendable {
        var checked = 0
        var countMismatch = 0
        var durationMismatch = 0
        var disagreed = 0
    }

    // Both sources must supply ordered beat intervals in seconds. Packet arrival
    // times aren't beat times, so locate each observation at its interval midpoint.
    static func respiratoryPeak(spacing: [Double], duration: Double) -> Int? {
        let n = Double(spacing.count)
        guard n >= 31, (0.3 * n...2 * n).contains(duration) else { return nil }
        let mean = duration / n
        var time = 0.0
        let centers = spacing.map { interval in
            defer { time += interval }
            return time + interval / 2
        }
        let origin = centers.reduce(0, +) / n
        let axis = centers.map { $0 - origin }
        let slope = zip(axis, spacing).reduce(0.0) { $0 + $1.0 * ($1.1 - mean) }
            / axis.reduce(0.0) { $0 + $1 * $1 }
        let signal = spacing.indices.map { i in
            let taper = 0.5 - 0.5 * cos(2 * .pi * centers[i] / duration)
            return (spacing[i] - mean - slope * axis[i]) * taper
        }
        guard signal.reduce(0.0, { $0 + $1 * $1 }) / n >= 0.002 * 0.002 else { return nil }
        // Include out-of-band power so an alternating or slowly drifting signal cannot win by leakage.
        let bins = 1...Int(30 / mean)
        let power = bins.map { rate in
            let omega = 2 * Double.pi * Double(rate) / 60
            var real = 0.0, imaginary = 0.0
            for i in signal.indices {
                real += signal[i] * cos(omega * centers[i])
                imaginary += signal[i] * sin(omega * centers[i])
            }
            return real * real + imaginary * imaginary
        }
        guard let peak = power.indices.max(by: { power[$0] < power[$1] }),
              (6...30).contains(peak + 1), Double(peak + 1) <= 24 / mean,
              power[(peak - 1)...(peak + 1)].reduce(0, +) >= 0.6 * power.reduce(0, +) else { return nil }
        return peak + 1
    }

    static func breathingConsensus(_ peaks: [Int]) -> (rate: Double, blocks: Int)? {
        guard peaks.count >= 3 else { return nil }
        let sorted = peaks.sorted()
        let median = Double(sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
        let agreeing = sorted.filter { abs(Double($0) - median) <= 1 }.count
        guard agreeing >= 3, agreeing * 4 >= sorted.count * 3 else { return nil }
        return (median, agreeing)
    }

    // Screen whole packets only. Agreement under a candidate scale cannot qualify HRV.
    private struct BeatBlock: Sendable {
        struct Drift: Sendable {
            var low = 0.0
            var high = 0.0
            mutating func observe(_ value: Double) {
                low = min(low, value)
                high = max(high, value)
            }
            var width: Double { high - low }
        }

        var start: Date?
        var weightedBPM = 0.0
        var pulseInRange = true
        var elapsed = 0.0
        var pairs: Int64 = 0
        var ticks = 0.0
        var countErrorTimes60 = 0.0
        var beats = Drift()
        var milliseconds = Drift()
        var binary = Drift()
        var lastMS: Double?
        var usableDifferences = 0
        var squaredDifferences = 0.0
        var eligible = true
        var spacing = [Double]()

        mutating func add(from first: Date, wall: Double, seconds: Double, bpm: Int, bytes: Data,
                          checks: inout BeatChecks) -> Bool {
            guard let sum = IntervalQuality.tickSum(bytes), sum > 0 else { self = Self(); return false }
            if start == nil { start = first }
            weightedBPM += Double(bpm) * wall
            if !(30...220).contains(bpm) { pulseInRange = false }
            // Squaring makes a two-beat difference independent of packet order.
            // Never infer the neighbors on either side of a multi-beat packet.
            if bytes.count == 2 || bytes.count == 4 {
                let first = Int(bytes[bytes.startIndex]) + 256 * Int(bytes[bytes.startIndex + 1])
                let ms = Double(first) * 1000 / 1024
                if bytes.count == 2, spacing.count < 210 { spacing.append(ms / 1000) }
                let second = bytes.count == 4 ? Double(Int(sum) - first) * 1000 / 1024 : nil
                if !(300...2000).contains(ms) { eligible = false }
                if let other = second ?? lastMS {
                    let delta = ms - other
                    if !(300...2000).contains(other) || abs(delta) > 0.2 * min(ms, other) { eligible = false }
                    squaredDifferences += delta * delta
                    usableDifferences += 1
                }
                lastMS = second == nil ? ms : nil
            } else {
                eligible = false
            }
            elapsed += seconds
            pairs += 1
            ticks += Double(sum)
            countErrorTimes60 += 60 * Double(bytes.count / 2) - seconds * Double(bpm)
            beats.observe(countErrorTimes60 / 60)
            milliseconds.observe(ticks / 1000 - elapsed)
            binary.observe(ticks / 1024 - elapsed)
            guard elapsed >= 60 else { return false }
            // A two-beat count allowance and B217's two-second spread are engineering checks.
            let countOff = beats.width > 2
            let durationOff = milliseconds.width > 2 && binary.width > 2
            checks.checked += 1
            if countOff { checks.countMismatch += 1 }
            if durationOff { checks.durationMismatch += 1 }
            if countOff || durationOff { checks.disagreed += 1 }
            return true
        }
    }

    private mutating func interruptIntervals() {
        delivered.start = nil
        confirmed.start = nil
        block = BeatBlock()
    }
    private var longestGap: DateInterval?
    private var gapCount = 0
    private var intervals = Union()
    private var minutes: Union?
    private var interruptedMinutes: Set<Date> = []
    private var overlap = false
    private var weighted = 0.0
    private let maximum: Int?
    private var loadProfile: Edwards.Profile?
    private var exceedsMaximum = false
    private let zones: HeartZones?
    private var times = [TimeInterval](repeating: 0, count: 5)

    init(window: DateInterval, zones: HeartZones? = nil, quarterHours: Bool = false,
         reviewRises: Bool = false, maximum: Int? = nil) {
        self.window = window
        self.maximum = maximum.flatMap { Edwards.maximumRange.contains($0) ? $0 : nil }
        if self.maximum != nil { loadProfile = Edwards.Profile(width: RateWindow.quarterHour) }
        minutes = reviewRises ? Union() : nil
        quarterOrigin = quarterHours ? window.start : nil
        self.zones = zones?.valid == true ? zones : nil
    }

    // An isolated row may interleave with another recording even though it adds no covered time.
    mutating func endSegment(at date: Date, bpm: Int? = nil, recording: Int64? = nil) {
        if recording == nil || recording == stretch?.recording { interruptIntervals() }
        guard date >= window.start, date < window.end else { return }
        if let maximum, let bpm, bpm > maximum { exceedsMaximum = true }
        guard minutes != nil else { return }
        let offset = floor(date.timeIntervalSince(window.start) / 60) * 60
        interruptedMinutes.insert(window.start.addingTimeInterval(offset))
    }

    mutating func add(from previous: Point, to current: Point, sessionStart: Date, startsSegment: Bool,
                      recording: Int64? = nil, previousID: Int64? = nil) {
        let wall = current.received.timeIntervalSince(previous.received)
        let elapsed = current.elapsed - previous.elapsed
        // Match the one-second origin tolerance in HeartExport. Also reject
        // opposite clock offsets that would hide a jump between adjacent rows.
        guard valid, previous.received >= lastStart, previous.matches(origin: sessionStart),
              current.matches(origin: sessionStart), current.follows(previous) else {
            valid = false
            return
        }
        lastStart = previous.received
        // Even a final in-window reading can contradict the supplied maximum.
        if let maximum, current.bpm > maximum, current.received >= window.start, current.received < window.end {
            exceedsMaximum = true
        }
        guard !startsSegment, wall <= LiveSession.maximumCoverageGap,
              elapsed <= LiveSession.maximumCoverageGap else {
            endSegment(at: previous.received, bpm: previous.bpm, recording: recording)
            return
        }
        include(previous, current, recording: recording, previousID: previousID)
    }

    // The phone query validates monotonic receipt order separately. A rejected
    // phone gap must not disqualify a band second spanning its first timestamp.
    private mutating func include(_ previous: Point, _ current: Point, recording: Int64?, previousID: Int64?) {
        let origin = window.start
        let start = max(origin, previous.received)
        let end = min(window.end, current.received)
        guard end > start else { return }
        if start < heart.end { overlap = true }
        // Only time between covered stretches counts as an internal gap.
        if start > heart.end && heart.end > .distantPast {
            let gap = DateInterval(start: heart.end, end: start)
            gapCount += 1
            if gap.duration > (longestGap?.duration ?? 0) { longestGap = gap }
        }
        if !overlap, let recording, recording > 0 {
            if start != heart.end || stretch?.recording != recording {
                stretch = (start, recording)
                interruptIntervals()
            }
            // Only whole receipt pairs qualify. Identical lists may be real or replayed.
            if quarterOrigin != nil, previous.received >= origin, current.received < window.end,
               let a = previous.intervalBytes, let b = current.intervalBytes, a != b {
                delivered.extend(from: start, to: end)
                if previous.contactConfirmed && current.contactConfirmed {
                    confirmed.extend(from: start, to: end)
                    if block.add(from: start, wall: current.received.timeIntervalSince(previous.received),
                                 seconds: current.elapsed - previous.elapsed, bpm: previous.bpm,
                                 bytes: b, checks: &beatChecks) {
                        let pairs = block.pairs - 1
                        if let previousID, previousID > pairs, previousID < Int64.max {
                            beatSpans.append(.init(recording: recording, first: previousID - pairs, last: previousID + 1))
                        }
                        if block.eligible, block.beats.width <= 2, block.binary.width <= 2, block.usableDifferences >= 30 {
                            squaredDifferences += block.squaredDifferences
                            differences += block.usableDifferences
                            rmssdBlocks += 1
                            // Elapsed time qualifies the block. Keep its actual receipt boundaries for display.
                            if block.pulseInRange, let first = block.start {
                                let time = DateInterval(start: first, end: end)
                                let rms = (block.squaredDifferences / Double(block.usableDifferences)).squareRoot()
                                beatMinutes.append(.init(time: time, bpm: block.weightedBPM / time.duration, rmssdMS: rms))
                            }
                            if block.spacing.count == block.pairs,
                               let peak = Self.respiratoryPeak(spacing: block.spacing, duration: block.ticks / 1024) {
                                breathPeaks.append(peak)
                            }
                        }
                        block = BeatBlock()
                    }
                } else {
                    confirmed.start = nil
                    block = BeatBlock()
                }
            } else {
                interruptIntervals()
            }
            if let stretch, end.timeIntervalSince(stretch.start) > (longestStretch?.duration ?? 0) {
                longestStretch = DateInterval(start: stretch.start, end: end)
            }
        } else {
            stretch = nil
        }
        heart.add(start, end, origin: origin, bpm: previous.bpm, recording: recording)
        if previous.hasRR && current.hasRR { intervals.add(start, end, origin: quarterOrigin) }
        // The earlier rate applies to the clipped pair, including at midnight.
        let weight = maximum.flatMap { Edwards.weight(bpm: previous.bpm, maximum: $0) }
        if maximum != nil && weight == nil { exceedsMaximum = true }
        // Overlapping sessions establish coverage but cannot establish a unique rate.
        guard !overlap else { return }
        minutes?.add(start, end, origin: origin, bpm: previous.bpm, width: 60, recording: recording)
        let seconds = end.timeIntervalSince(start)
        weighted += seconds * Double(previous.bpm)
        if let weight {
            loadProfile?.add(weight: weight, seconds: seconds, through: end.timeIntervalSince(origin))
        }
        if let zones, previous.received >= zones.effective {
            times[zones.zone(for: previous.bpm) - 1] += seconds
        }
    }

    var result: Summary? {
        guard valid, window.start > .distantPast, window.end < .distantFuture,
              (0...26 * 3600).contains(window.duration) else { return nil }
        let seconds = min(window.duration, heart.seconds)
        var summary = Summary(seconds: seconds, missing: window.duration - seconds,
                              intervalSeconds: min(seconds, intervals.seconds), overlap: overlap,
                              storedSeconds: storedSeconds, exceedsMaximum: exceedsMaximum,
                              longestStretch: overlap ? nil : longestStretch,
                              longestIntervalDelivery: overlap ? nil : delivered.longest,
                              longestBeatStretch: overlap ? nil : confirmed.longest,
                              beatChecks: overlap ? BeatChecks() : beatChecks,
                              beatSpans: overlap ? [] : beatSpans,
                              longestGap: longestGap, gapCount: gapCount)
        for (start, block) in heart.bins {
            if quarterOrigin != nil {
                summary.quarters[start] = Quarter(heart: block.seconds,
                                                  intervals: min(block.seconds, intervals.bins[start]?.seconds ?? 0))
            }
            // Touching recordings can cover 900 seconds without a continuous source.
            guard !overlap, block.seconds == RateWindow.quarterHour,
                  let recording = block.recording, recording > 0 else { continue }
            summary.completeQuarters += 1
            let value = BlockAverage(start: start, average: block.weighted / block.seconds)
            summary.quarters[start]?.average = value.average
            if start < (summary.firstBlock?.start ?? .distantFuture) { summary.firstBlock = value }
            if start > (summary.lastBlock?.start ?? .distantPast) { summary.lastBlock = value }
            if summary.peak.map({ value.average > $0.average || (value.average == $0.average && start < $0.start) }) ?? true {
                summary.peak = value
            }
            if summary.lowest.map({ value.average < $0.average || (value.average == $0.average && start < $0.start) }) ?? true {
                summary.lowest = value
            }
        }
        if !overlap && seconds > 0 {
            summary.average = weighted / seconds
            if differences > 0 {
                summary.experimentalRMSSD = (squaredDifferences / Double(differences)).squareRoot()
                summary.rmssdBlocks = rmssdBlocks
                summary.beatMinutes = beatMinutes
                if let breaths = Self.breathingConsensus(breathPeaks) {
                    summary.experimentalBreaths = breaths.rate
                    summary.breathBlocks = breaths.blocks
                }
            }
            if maximum != nil, !exceedsMaximum, seconds >= 60 {
                summary.loadProfile = loadProfile
            }
            if let minutes { summary.rises = sustainedRises(in: minutes.bins) }
            if let zones, times.contains(where: { $0 > 0 }) {
                summary.zones = zones
                summary.zoneTimes = times
            }
        }
        return summary
    }

    // A time selection for review only. Heart rate cannot identify a sport.
    private func sustainedRises(in bins: [Date: Union.Block]) -> [DateInterval] {
        var output: [DateInterval] = []
        var recent: [Double] = []
        var previous: (start: Date, recording: Int64)?
        var rise: (start: Date, threshold: Double)?
        var below: Date?
        for start in bins.keys.sorted() where !interruptedMinutes.contains(start) {
            guard let bin = bins[start], bin.seconds == 60, let id = bin.recording, id > 0 else { continue }
            if previous?.recording != id || previous?.start.addingTimeInterval(60) != start {
                recent.removeAll(keepingCapacity: true)
                rise = nil
                below = nil
            }
            previous = (start, id)
            // Compare equal-duration totals before division so the exact 20 bpm edge is inclusive.
            let total = bin.weighted * 5
            if let active = rise {
                if let end = below {
                    if total < active.threshold && end.timeIntervalSince(active.start) >= 600 {
                        output.append(DateInterval(start: active.start, end: end))
                    }
                    rise = nil
                    below = nil
                } else if total < active.threshold {
                    below = start
                }
            }
            if recent.count == 5 {
                let threshold = recent.reduce(0, +) + 20 * 5 * 60
                if rise == nil && total >= threshold { rise = (start, threshold) }
                recent.removeFirst()
            }
            recent.append(bin.weighted)
        }
        return output
    }
}
