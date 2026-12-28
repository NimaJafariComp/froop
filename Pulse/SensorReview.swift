import Foundation
import CryptoKit

/// Convert only for display. Band decoding and quality thresholds stay in Celsius.
enum SkinTemperature {
    static func fahrenheit(_ celsius: Double) -> Double { changeInFahrenheit(celsius) + 32 }
    static func changeInFahrenheit(_ deltaCelsius: Double) -> Double { deltaCelsius * 1.8 }

    struct Reference: Sendable {
        let count: Int
        let celsius: Double?

        func change(from current: Double) -> Double? {
            celsius.map { changeInFahrenheit(current - $0) }
        }
    }
}

/// One recording. Only the most recent packet per signal is kept in memory.
/// Device seconds describe packet headers, not wall time or the first sample.
struct SensorReview: Sendable {
    enum OpticalSource: Equatable {
        case empty, unknownRate, invalidClock, unscreened, noDrive, bothDrives, unknownSelector
        case selected(UInt8)

        fileprivate static func classify(_ frame: OpticalFrame, routes: [OpticalFrame.Route?]) -> [Self] {
            frame.blocks.indices.map { i in
                guard !frame.blocks[i].a.samples.isEmpty else { return .empty }
                guard frame.maverickRateHz != nil else { return .unknownRate }
                guard frame.seconds > 0, frame.seconds < .max, SensorStudy.gridPhase(frame.fraction)
                    else { return .invalidClock }
                guard let a = routes[2*i], let b = routes[2*i+1] else { return .unscreened }
                if a.settings.drive == 0 && a.peerDrive == 0 { return .noDrive }
                if a.settings.drive > 0 && a.peerDrive > 0 { return .bothDrives }
                guard let source = a.singleDriveSource, b.singleDriveSource == source else { return .unknownSelector }
                return .selected(source)
            }
        }

        static func blocks(_ frame: OpticalFrame) -> [Self] {
            let routes = OpticalFrame.screened(frame.blocks, count: frame.maverickRateHz ?? 0)
            return classify(frame, routes: routes)
        }
    }

    // Keep unsolicited records packet-local. A stored transport tag supplies no
    // evidence of a complete sync, and its clock must not advance live counters.
    struct StoredMotion: Sendable {
        struct Block: Sendable {
            let rate: UInt16
            let range, flags: UInt8
            let samples: [SIMD3<Int16>]
            let rails: Int

            init(_ frame: ArraySlice<UInt8>, at base: Int, samples: [SIMD3<Int16>]) {
                rate = UInt16(frame[base]) | UInt16(frame[base + 1]) << 8
                range = frame[base + 4]
                flags = frame[base + 5]
                self.samples = samples
                var counts = ChannelCounts()
                _ = counts.record(samples)
                rails = counts.rails
            }
        }
        let acceleration, gyro: Block
        let fraction: UInt16
        var full: Bool { acceleration.samples.count == 100 && gyro.samples.count == 100 }
        var clipped: Bool { acceleration.rails + gyro.rails > 0 }
        var onGrid: Bool { SensorStudy.gridPhase(fraction) }

        init?(_ frame: ArraySlice<UInt8>) {
            guard frame.startIndex == 0, frame.count == 1244, frame[8] == 47, case let .motion(a, g) = CandidateRecord.decode(frame) else { return nil }
            acceleration = Block(frame, at: 22, samples: a)
            gyro = Block(frame, at: 628, samples: g)
            guard acceleration.rate == 100, gyro.rate == 100 else { return nil }
            fraction = UInt16(frame[19]) | UInt16(frame[20]) << 8
        }
    }

    enum Detail: Sendable {
        case summary(StoredSummary)
        case electrical([Int], ElectricalStatus)
        case optical(OpticalFrame)
        case motion(StoredMotion)
        case research(ResearchRecord)
        case compact([Int64], UInt16, deltaRails: Int, motion: Float?)

        init?(_ frame: ArraySlice<UInt8>) {
            switch (frame[8], frame[9]) {
            case (47, 18):
                guard let row = StoredSummary(frame) else { return nil }
                self = .summary(row)
            case (43, 16...17), (47, 16...17):
                guard let status = ElectricalStatus(frame) else { return nil }
                switch CandidateRecord.decode(frame) {
                case .rawECG(let raw): self = .electrical(raw.map(Int.init), status)
                case .filteredECG(let filtered): self = .electrical(filtered.map(Int.init), status)
                default: return nil
                }
            case (47, 20):
                guard let row = OpticalFrame(frame) else { return nil }
                self = .optical(row)
            case (47, 21):
                guard let row = StoredMotion(frame) else { return nil }
                self = .motion(row)
            case (47, 22):
                guard let row = ResearchRecord(frame), row.recognized else { return nil }
                self = .research(row)
            case (47, 26):
                guard case let .optical(prefix, burst, rails) = CandidateRecord.decode(frame) else { return nil }
                self = .compact(prefix, burst, deltaRails: rails, motion: ResearchRecord.compactMotion(frame))
            default: return nil
            }
        }
    }

    // R246. Compare encoded time fields only. No conversion to phone or sample time.
    enum BufferedClock: Sendable {
        case earlier, sameSecond, later, invalid

        init?(_ row: ResearchRecord) {
            guard let second = row.embeddedSeconds, let fraction = row.embeddedFraction else { return nil }
            guard second > 0, second < .max, fraction < 32768, row.fraction < 32768 else {
                self = .invalid
                return
            }
            self = second < row.seconds ? .earlier : second == row.seconds ? .sameSecond : .later
        }
    }

    struct AdditionalRecord: Sendable {
        let transport: OpticalFrame.Transport
        let number: UInt8
        let index, seconds: UInt32
        let fraction: UInt16
        let detail: Detail

        var inputs: [StoredInput] {
            switch detail {
            case .summary: [.summary]
            case .electrical: [.electrical]
            case .motion: [.motion]
            case .compact, .optical: [.optical]
            case .research(let row):
                // Subtypes 4 and 6 carry step fields beside different sensor inputs.
                (row.optical.isEmpty ? [] : [.optical]) + (row.acceleration.isEmpty ? [] : [.motion]) +
                    (row.stepCount == nil ? [] : [.steps])
            }
        }

        init?(_ frame: ArraySlice<UInt8>) {
            guard frame.startIndex == 0, frame.count >= 24,
                  let route = OpticalFrame.Transport(rawValue: frame[8]),
                  let (index, seconds) = electricalKey(frame),
                  let detail = Detail(frame) else { return nil }
            transport = route
            number = frame[9]
            self.index = index
            self.seconds = seconds
            fraction = UInt16(frame[19]) | UInt16(frame[20]) << 8
            self.detail = detail
        }
    }

    // The 50.41 producer can publish rate without intervals. Its mode and
    // clipping flag cannot be recovered from a value at a possible limit.
    struct PulseFields: Sendable {
        enum Status { case absent, missing, outside, boundary, spread, usable }
        let status: Status
        let rate: UInt8
        let words: [UInt16]
        let candidateBPM: Double?

        init(_ row: StoredSummary) {
            self.init(row.intervals, rate: row.pulse, eligible: row.metricsKeyMS != nil)
        }

        init(_ words: [UInt16], rate: UInt8, eligible: Bool) {
            self.rate = rate
            self.words = words
            let low = words.min() ?? 0, high = words.max() ?? 0
            if words.isEmpty { status = .absent }
            else if low == 0 { status = .missing }
            else if words.count > 4 || low < 333 || high > 2400 { status = .outside }
            else if words.contains(333) || words.contains(500) || high == 2400 { status = .boundary }
            else if Int(high) * 2 > Int(low) * 3 { status = .spread }
            else { status = .usable }
            candidateBPM = status == .usable && eligible && (25...250).contains(rate)
                ? 60_000 * Double(words.count) / words.reduce(0.0) { $0 + Double($1) } : nil
        }
    }

    struct PulseComparison: Sendable {
        private(set) var rates = 0, nonzeroFields = 0, rateOnly = 0, incomplete = 0
        private(set) var atLimit = 0, rejected = 0, compared = 0
        private var difference = 0.0
        var meanAbsoluteDifference: Double? { compared > 0 ? difference / Double(compared) : nil }

        mutating func add(_ fields: PulseFields) {
            let rate = fields.rate
            if rate > 0 { rates += 1 }
            nonzeroFields += fields.words.filter { $0 != 0 }.count
            switch fields.status {
            case .absent: if rate > 0 { rateOnly += 1 }
            case .missing: incomplete += 1
            case .boundary: atLimit += 1
            case .outside, .spread: rejected += 1
            case .usable:
                guard let candidate = fields.candidateBPM else {
                    rejected += 1
                    return
                }
                compared += 1
                difference += abs(candidate - Double(rate))
            }
        }
    }

    enum HistoryMarker: Sendable {
        case start(SIMD4<UInt32>)
        case end(UInt32)

        init?(_ frame: ArraySlice<UInt8>) {
            if let start = PassiveHistory.startMetadata(frame) { self = .start(start.firmware) }
            else if let end = PassiveHistory.endMetadata(frame) { self = .end(end.count) }
            else { return nil }
        }
    }

    // Only CRC-checked type 48 notifications. E109 contains accessory identifiers
    // and must not enter the raw packet archive.
    enum ThermalReport: Sendable {
        case level(TemperatureLevelEvent)
        case transition(WearEvent)

        init?(_ frame: ArraySlice<UInt8>) {
            if let event = WearEvent(frame) { self = .transition(event) }
            else if let event = TemperatureLevelEvent(frame) { self = .level(event) }
            else { return nil }
        }

        var seconds: UInt32 {
            switch self {
            case .level(let event): event.seconds
            case .transition(let event): event.seconds
            }
        }
    }
    private(set) var thermalReport: ThermalReport?

    struct PowerReport: Sendable {
        let event: UInt8
        let seconds: UInt32
        let value: BandStatus

        init?(_ frame: ArraySlice<UInt8>) {
            guard frame.startIndex == 0, frame.count >= 24, frame.count.isMultiple(of: 4),
                  frame[8] == 48, frame[11] == 0, [3, 29, 63, 110, 117].contains(frame[10]) else { return nil }
            let length = Int(frame[18]) + 256 * Int(frame[19])
            guard (0...3).contains(frame.count - 24 - length),
                  frame[(20 + length)..<(frame.count - 4)].allSatisfy({ $0 == 0 }),
                  let reading = BandStatus.decode(frame[10], body: frame[20..<(20 + length)]) else { return nil }
            seconds = frame[12..<16].reversed().reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
            guard seconds > 0, seconds < .max else { return nil }
            event = frame[10]
            value = reading
        }
    }
    private(set) var power: PowerReport?
    private(set) var marker: HistoryMarker?
    var packetOrdinal: Int64? { last?.id }
    var markerOrdinal: Int64? { marker == nil ? nil : packetOrdinal }
    private(set) var additional: AdditionalRecord?
    // C40 revision 2 and R18 expose raw fields. Compare only unique headers
    // after the whole recording has been reviewed, since retries can arrive late.
    struct PulseMatches: Sendable {
        private struct Key: Hashable {
            let route: UInt8
            let revision: String
            let tick: UInt64
        }
        private struct Pair {
            var live, stored: PulseFields?
            var ambiguous = false
        }
        private var recording: Int64?
        private var pending = [Key: Pair]()
        private(set) var liveOnly = 0, storedOnly = 0, phaseOnlySeconds = 0
        private(set) var pairs = 0, rateMatches = 0, countMatches = 0
        private(set) var withWords = 0, wordMatches = 0, ambiguous = 0

        mutating func add(_ fields: PulseFields, tick: UInt64, receipt: SensorReceipt, stored: Bool, conflict: Bool = false) {
            if recording != receipt.recording { finish(); recording = receipt.recording }
            let key = Key(route: receipt.route, revision: receipt.revision, tick: tick)
            var pair = pending[key] ?? Pair()
            if conflict || (stored ? pair.stored : pair.live) != nil { pair.ambiguous = true }
            if stored { pair.stored = fields } else { pair.live = fields }
            pending[key] = pair
        }

        mutating func addStored(_ row: StoredSummary, receipt: SensorReceipt, conflict: Bool = false) {
            guard row.fraction < 32768 else { return }
            let tick = UInt64(row.seconds) * 32768 + UInt64(row.fraction)
            add(PulseFields(row), tick: tick, receipt: receipt, stored: true, conflict: conflict)
        }

        mutating func finish() {
            // A shared second can explain a near miss, never establish a pair.
            enum Coverage { case live, stored, differentTicks, sharedTick }
            var seconds = [Key: Coverage]()
            for (key, pair) in pending {
                let second = Key(route: key.route, revision: key.revision, tick: key.tick / 32768)
                guard let live = pair.live, let stored = pair.stored else {
                    let side: Coverage = pair.live == nil ? .stored : .live
                    if side == .live { liveOnly += 1 } else { storedOnly += 1 }
                    if let previous = seconds[second], previous != side {
                        if previous != .sharedTick { seconds[second] = .differentTicks }
                    } else {
                        seconds[second] = side
                    }
                    continue
                }
                seconds[second] = .sharedTick
                guard !pair.ambiguous else { ambiguous += 1; continue }
                pairs += 1
                if live.rate == stored.rate { rateMatches += 1 }
                if live.words.count == stored.words.count { countMatches += 1 }
                if !live.words.isEmpty && !stored.words.isEmpty {
                    withWords += 1
                    if live.words == stored.words { wordMatches += 1 }
                }
            }
            for coverage in seconds.values where coverage == .differentTicks { phaseOnlySeconds += 1 }
            pending = [:]
            recording = nil
        }
    }

    // Compare arrival order before inspecting values. A later row can reuse
    // the same heart receipt or repeat a compact timestamp.
    struct PulseNeighbors: Sendable {
        struct FiveMinutePulse: Sendable {
            let received: Date
            let meanBPM: Double
            let confirmedSeconds: Int
        }
        private(set) var fiveMinuteCount = 0
        private(set) var latestFiveMinute: FiveMinutePulse?

        // B227 pulse arithmetic only. Fix the first 300 source seconds in the
        // selected recording slice before looking at rates. Never hunt for a low.
        private struct PulseBlock {
            var start: Date?
            var firstSecond: UInt64?
            var firstElapsed = 0.0
            var last: (tick: UInt64, route: UInt8, elapsed: Double, received: Date, heart: Int64, heartTime: Double, heartDate: Date)?
            var count = 0, sum = 0, confirmed = 0
            var rejected = false

            mutating func observe(_ tick: UInt64) {
                let second = tick / 32768
                if firstSecond == nil { firstSecond = second }
                if let firstSecond, second < firstSecond + 300 {
                    if second != firstSecond + UInt64(count) { rejected = true }
                } else if count < 300 { rejected = true }
            }

            mutating func add(_ rate: UInt8, tick: UInt64, receipt: SensorReceipt, heart: HeartReceipt) {
                guard !rejected, count < 300 else { return }
                guard (30...220).contains(rate), Int(rate) == heart.bpm else { rejected = true; return }
                if let last, let start {
                    let elapsed = receipt.elapsed - firstElapsed
                    guard abs(elapsed - Double(count)) <= 2,
                          abs(receipt.received.timeIntervalSince(start) - elapsed) <= 1,
                          receipt.received > last.received, receipt.received.timeIntervalSince(last.received) <= 2,
                          heart.received > last.heartDate, heart.received.timeIntervalSince(last.heartDate) <= 2,
                          !heart.startsSegment, heart.id - last.heart == 1,
                          receipt.route == last.route, tick > last.tick, tick - last.tick <= 49152,
                          receipt.elapsed > last.elapsed, receipt.elapsed - last.elapsed <= 2,
                          heart.elapsed > last.heartTime, heart.elapsed - last.heartTime <= 2 else {
                        rejected = true
                        return
                    }
                } else {
                    start = receipt.received
                    firstElapsed = receipt.elapsed
                }
                last = (tick, receipt.route, receipt.elapsed, receipt.received, heart.id, heart.elapsed, heart.received)
                count += 1
                sum += Int(rate)
                if heart.contactConfirmed { confirmed += 1 }
            }
        }
        private var block = PulseBlock()

        mutating func interruptPulseBlock() {
            generation += 1
            if block.firstSecond != nil && block.count < 300 { block.rejected = true }
        }

        private enum Lists { case equal, different, bothEmpty, oneEmpty }
        private struct Match {
            let id: Int64, tick: UInt64
            let prior: Bool, sameRate: Bool
            let lists: Lists
            let generation: Int
            let elapsed: Double
            let clockEligible: Bool
        }
        private var generation = 0
        private var route: UInt8?
        private var revision: String?
        fileprivate var targets: [Int64: [Int64: Int64]] = [:]
        struct ClockReview: Equatable, Sendable {
            var total = 0
            var matched = 0
            var drift = 0
            var ambiguous = 0
            var different = 0
            var incomplete: Int { total - matched - drift - ambiguous - different }
        }
        fileprivate(set) var clocks = ClockReview()
        private var tied = Set<Int64>()
        private var recording: Int64?
        private var claims = [Int64: Int]()
        private var ticks = [UInt64: Int]()
        private var pending = [Match]()
        private(set) var before = 0, after = 0, rateMatches = 0, compared = 0, wordMatches = 0
        private(set) var bothEmpty = 0, oneEmpty = 0, ambiguous = 0, unmatched = 0

        mutating func add(_ fields: PulseFields, tick: UInt64, receipt: SensorReceipt,
                          worn: Bool, prior: HeartReceipt?, next: HeartReceipt?, in interval: DateInterval) {
            if recording != receipt.recording { finish(); recording = receipt.recording }
            if route != receipt.route || revision != receipt.revision { generation += 1 }
            route = receipt.route
            revision = receipt.revision
            ticks[tick, default: 0] += 1
            block.observe(tick)
            guard worn else { interruptPulseBlock(); return }
            guard let prior, prior.id == receipt.anchor, prior.elapsed <= receipt.elapsed,
                  prior.received <= receipt.received else { interruptPulseBlock(); unmatched += 1; return }
            func near(_ heart: HeartReceipt) -> Bool {
                heart.received >= interval.start && heart.received < interval.end &&
                abs(heart.elapsed - receipt.elapsed) <= 0.5 &&
                abs(heart.received.timeIntervalSince(receipt.received)) <= 0.5
            }
            let left = near(prior)
            let right = next.flatMap { row in
                !row.startsSegment && row.elapsed >= receipt.elapsed && row.received >= receipt.received &&
                near(row) ? row : nil
            }
            if left { claims[prior.id, default: 0] += 1 }
            if let right { claims[right.id, default: 0] += 1 }
            if left, let right {
                tied.insert(prior.id)
                tied.insert(right.id)
                interruptPulseBlock()
                ambiguous += 1
                return
            }
            guard let row = left ? prior : right, (1...65535).contains(row.bpm) else {
                interruptPulseBlock()
                unmatched += 1
                return
            }
            block.add(fields.rate, tick: tick, receipt: receipt, heart: row)
            guard let bytes = row.intervalBytes, IntervalQuality.tickSum(bytes) != nil,
                  !fields.words.contains(0) else { generation += 1; unmatched += 1; return }
            let lists: Lists
            if bytes.isEmpty && fields.words.isEmpty { lists = .bothEmpty }
            else if bytes.isEmpty || fields.words.isEmpty { lists = .oneEmpty }
            else {
                let compact = fields.words.map(\.littleEndian).withUnsafeBytes { Data($0) }
                lists = bytes == compact ? .equal : .different
            }
            if row.startsSegment { generation += 1 }
            pending.append(Match(id: row.id, tick: tick, prior: left,
                                 sameRate: row.bpm == Int(fields.rate), lists: lists,
                                 generation: generation, elapsed: row.elapsed,
                                 clockEligible: row.contactConfirmed && fields.candidateBPM != nil))
        }

        mutating func finish() {
            if !block.rejected, block.count == 300, let start = block.start, let last = block.last,
               (0..<300).allSatisfy({ claims[last.heart - Int64($0)] == 1 }) {
                fiveMinuteCount += 1
                if latestFiveMinute.map({ start > $0.received }) ?? true {
                    latestFiveMinute = FiveMinutePulse(received: start, meanBPM: Double(block.sum) / 300,
                                                      confirmedSeconds: block.confirmed)
                }
            }
            block = PulseBlock()
            if let recording, let spans = targets.removeValue(forKey: recording) {
                compareClocks(spans)
            }
            for match in pending {
                guard claims[match.id] == 1, ticks[match.tick] == 1 else {
                    ambiguous += 1
                    continue
                }
                if match.prior { before += 1 } else { after += 1 }
                if match.sameRate { rateMatches += 1 }
                switch match.lists {
                case .equal: compared += 1; wordMatches += 1
                case .different: compared += 1
                case .bothEmpty: bothEmpty += 1
                case .oneEmpty: oneEmpty += 1
                }
            }
            pending = []
            claims = [:]
            ticks = [:]
            tied = []
            recording = nil
        }

        // Resolve late duplicates before judging a whole span. Adjacent spans share an anchor.
        private mutating func compareClocks(_ spans: [Int64: Int64]) {
            var positions = [Int64: Int]()
            for (index, row) in pending.enumerated() {
                positions[row.id] = index
                if claims[row.id] != 1 || ticks[row.tick] != 1 { tied.insert(row.id) }
            }
            for (first, last) in spans where first > 0 && first < last {
                let ids = first...last
                if ids.contains(where: tied.contains) {
                    clocks.ambiguous += 1
                    continue
                }
                guard let start = positions[first], let end = positions[last],
                      end - start == last - first else { continue }
                let anchor = pending[start]
                var drift = false, different = false, complete = true
                for i in start...end {
                    let row = pending[i]
                    guard row.id == first + Int64(i - start), row.generation == anchor.generation,
                          row.clockEligible else { complete = false; break }
                    if !row.sameRate || row.lists != .equal { different = true }
                    if i == start { continue }
                    let previous = pending[i - 1]
                    guard row.tick / 32768 == previous.tick / 32768 + 1,
                          row.tick - previous.tick <= 49152 else { complete = false; break }
                    let seconds = Double(row.tick - anchor.tick) / 32768
                    if abs(seconds - (row.elapsed - anchor.elapsed)) > 1 { drift = true }
                }
                guard complete else { continue }
                if different { clocks.different += 1 }
                else if drift { clocks.drift += 1 }
                else { clocks.matched += 1 }
            }
        }
    }

    // Compare two proposed units against the same uninterrupted C40 run.
    // The first list may precede its header, so only later lists enter the sum.
    struct LiveIntervalClock: Sendable {
        private var previous: (tick: UInt64, route: UInt8, revision: String, words: [UInt16])?
        private var start: UInt64 = 0
        private var reports = 0, sum = 0
        private(set) var longestReports = 0, duration = 0.0, units = 0

        mutating func interrupt() {
            previous = nil
            reports = 0
            sum = 0
        }

        mutating func add(_ fields: PulseFields, tick: UInt64, receipt: SensorReceipt) {
            guard fields.candidateBPM != nil else { interrupt(); return }
            if let last = previous {
                if last.route != receipt.route || last.revision != receipt.revision {
                    interrupt()
                } else if tick <= last.tick || fields.words == last.words {
                    interrupt()
                    return
                } else if tick / 32768 != last.tick / 32768 + 1 || tick - last.tick > 49152 {
                    interrupt()
                }
            }
            if previous == nil { start = tick }
            else { sum += fields.words.reduce(0) { $0 + Int($1) } }
            previous = (tick, receipt.route, receipt.revision, fields.words)
            reports += 1
            if reports > longestReports {
                longestReports = reports
                duration = Double(tick - start) / 32768
                units = sum
            }
        }
    }

    // R224. Test the 50.41 millisecond hypothesis against source seconds.
    // A matching sum cannot establish beat order, contact or clinical HRV.
    struct StoredIntervals: Sendable {
        private(set) var repeats = 0, breaks = 0, missingSlots = 0
        private(set) var indexGaps = 0, timeGaps = 0, nonadvancing = 0
        private(set) var longestReports = 0, longestFields = 0
        private(set) var summedMilliseconds = 0, residualSpan = 0
        private var reports = 0, fields = 0, sum = 0, low = 0, high = 0

        mutating func interrupt() {
            reports = 0
            fields = 0
            sum = 0
            low = 0
            high = 0
        }

        mutating func add(_ packet: PulseFields, row: StoredSummary, adjacent: Bool, prior: StoredSummary?) {
            missingSlots += packet.words.filter { $0 == 0 }.count
            if !adjacent {
                interrupt()
                if let prior {
                    breaks += 1
                    let indexStep = Int(row.index) - Int(prior.index)
                    let timeStep = Int(row.seconds) - Int(prior.seconds)
                    if indexStep > 1 { indexGaps += 1 }
                    if timeStep > 1 { timeGaps += 1 }
                    if indexStep <= 0 || timeStep <= 0 {
                        nonadvancing += 1
                        return
                    }
                }
            }
            if adjacent, !packet.words.isEmpty, packet.words == prior?.intervals {
                repeats += 1
                interrupt()
                return
            }
            guard packet.candidateBPM != nil else { interrupt(); return }
            // Only reports after the first anchor cover a header-to-header span.
            if reports > 0 {
                sum += packet.words.reduce(0) { $0 + Int($1) }
                let residual = sum - reports * 1000
                low = min(low, residual)
                high = max(high, residual)
            }
            reports += 1
            fields += packet.words.count
            if reports > longestReports {
                longestReports = reports
                longestFields = fields
                summedMilliseconds = sum
                residualSpan = high - low
            }
        }
    }

    // B97 uses the selected IMU slot, which can move between firmware layouts.
    fileprivate struct StoredMovement: Sendable {
        private(set) var change: Int? = 0
        private(set) var activityPairs = 0

        mutating func add(_ row: StoredSummary, after prior: StoredSummary, adjacent: Bool) {
            guard adjacent, row.fraction < 32768, row.maverickCounterSource == prior.maverickCounterSource,
                  let a = prior.maverickIMUCounter, let b = row.maverickIMUCounter,
                  b >= a, Int(b - a) <= StepDay.maxRise else { change = nil; return }
            change? += Int(b - a)
            if b > a, row.activity == 1 || row.activity == 2 { activityPairs += 1 }
        }
    }

    // Count adjacent reports only. A cached temperature and an unchanged
    // fresh reading can have identical values.
    struct ThermalContinuity: Sendable {
        private(set) var repeats = 0, changes = 0, longestUnchanged = 0
        private(set) var repeatsWithPulseChange = 0, repeatsWithAuxiliaryChange = 0
        private var run = 0

        mutating func add(_ row: StoredSummary, after prior: StoredSummary?) {
            guard row.fraction < 32768, row.pairedThermalCandidate else {
                run = 0
                return
            }
            if let prior, run > 0 {
                if prior.skin == row.skin {
                    repeats += 1
                    run += 1
                    if prior.pulse != row.pulse { repeatsWithPulseChange += 1 }
                    if prior.thermalA != row.thermalA || prior.thermalB != row.thermalB {
                        repeatsWithAuxiliaryChange += 1
                    }
                } else {
                    changes += 1
                    run = 1
                }
            } else {
                run = 1
            }
            longestUnchanged = max(longestUnchanged, run)
        }
    }

    // Only retain screened headers for one checked transfer. Never sort
    // disordered data into an apparently continuous run.
    struct HistoryOptics: Sendable {
        struct Header: Sendable {
            let index: UInt32
            let phase: UInt16
            let rate: Int
            let context: [UInt8]
            let routes: [OpticalFrame.Route?]

            func differs(from other: Header) -> Bool {
                context != other.context || routes != other.routes
            }
        }

        private(set) var headers = [UInt32: Header]()
        private var last: (index: UInt32, second: UInt32)?
        private(set) var disordered = false

        mutating func add(_ frame: OpticalFrame) {
            guard !disordered else { return }
            if let last, frame.index <= last.index || frame.seconds <= last.second {
                disordered = true
                headers.removeAll()
                return
            }
            last = (frame.index, frame.seconds)
            guard let hz = frame.maverickRateHz, SensorStudy.gridPhase(frame.fraction) else { return }
            let routes = OpticalFrame.screened(frame.blocks, count: hz)
            let populated = frame.blocks.filter { !$0.a.samples.isEmpty }.count
            guard populated > 0, routes.compactMap({ $0 }).count == populated * 2 else { return }
            headers[frame.seconds] = Header(index: frame.index, phase: frame.fraction, rate: hz,
                                           context: frame.context, routes: routes)
        }
    }

    struct OxygenAlignment: Sendable {
        private(set) var sameSecond = 0, exactTicks = 0, covered = 0
        private(set) var entryChanges = 0, exitChanges = 0, interiorChanges = 0
        private(set) var latestOffsetTicks: Int?
        private(set) var overlaps = [Range<Int>]()

        // 30 nonzero reports and a zero on either side, in source order.
        mutating func compare(_ run: [StoredSummary], with optical: HistoryOptics, end: Int, inContext: Bool) {
            let headers = run.compactMap { row -> HistoryOptics.Header? in
                guard let header = optical.headers[row.seconds] else { return nil }
                if row.code82 != 0 {
                    sameSecond += 1
                    if header.phase == row.fraction { exactTicks += 1 }
                }
                return header
            }
            guard headers.count == 32, zip(headers, headers.dropFirst()).allSatisfy({
                $0.phase == $1.phase && Int($1.index) - Int($0.index) == 1
            }) else { return }
            covered += 1
            if inContext { overlaps.append((end - 30)..<end) }
            latestOffsetTicks = Int(headers[1].phase) - Int(run[1].fraction)
            if headers[1].differs(from: headers[0]) { entryChanges += 1 }
            if headers[31].differs(from: headers[30]) { exitChanges += 1 }
            if (2...30).contains(where: { headers[$0].differs(from: headers[$0-1]) }) { interiorChanges += 1 }
        }
    }

    // The first selected report anchors both comparisons. Never borrow a preceding row.
    struct StoredSelection: Sendable {
        struct FiveMinute: Sendable {
            let rateSeconds, sleepCodeSeconds, stateChanges: Int
            let motionSeconds, activeSeconds, unknownActivitySeconds: Int
            let meanBPM: Double?
            let pulseSpread: Int
        }
        private(set) var thermal = ThermalContinuity()
        private(set) var oxygenWindows = Window.OxygenWindows()
        struct Timeline: Sendable {
            let rates: [Int?]
            let peakIndex: Int?
            let firstAverage, lastAverage: Double?

            func index(at fraction: Double) -> Int {
                guard fraction.isFinite else { return peakIndex ?? 0 }
                return min(rates.count - 1, Int(max(0, min(1, fraction)) * Double(rates.count)))
            }

            func gap(at index: Int) -> Range<Int>? {
                rates[index] == nil ? RateBins.selection(in: rates, at: index) : nil
            }

            init(_ rows: ArraySlice<StoredSummary>) {
                let limits = rows.count == 300 ? 30...220 : 25...250
                let values = rows.map { limits.contains(Int($0.pulse)) ? Int($0.pulse) : nil }
                rates = values
                peakIndex = values.compactMap { $0 }.max().flatMap { values.firstIndex(of: $0) }
                let first = values.prefix(30).compactMap { $0 }
                let last = values.suffix(30).compactMap { $0 }
                if rows.count >= 60, first.count == 30, last.count == 30 {
                    firstAverage = Double(first.reduce(0, +)) / 30
                    lastAverage = Double(last.reduce(0, +)) / 30
                } else {
                    firstAverage = nil
                    lastAverage = nil
                }
            }
        }

        let timeline: Timeline
        let hasFullTemperatureCoverage: Bool
        let fiveMinute: FiveMinute?
        let segment: StoredSummary.Segment
        let meanRate: Double?
        let counterChange: Int?
        let activityPairs: Int
        private(set) var stateDifferences = 0
        private(set) var rateCount = 0
        private(set) var pulse = PulseComparison()
        private(set) var intervals = StoredIntervals()

        init?(_ rows: ArraySlice<StoredSummary>, optical: HistoryOptics? = nil) {
            guard let first = rows.first, first.fraction < 32768,
                  rows.allSatisfy({ $0.fraction == first.fraction }),
                  let segment = StoredSummary.inspect82(Array(rows)) else { return nil }
            self.segment = segment
            timeline = Timeline(rows)
            hasFullTemperatureCoverage = rows.count >= 300 && segment.screenedSkinCount == rows.count
            var previous: StoredSummary?
            var movement = StoredMovement()
            var sum = 0
            var rates = 0, changes = 0, motion = 0, active = 0, unknown = 0
            var lowest = UInt8.max, highest = UInt8.min
            for (offset, row) in rows.enumerated() {
                if !row.maverickStatesAgree { stateDifferences += 1 }
                let fields = PulseFields(row)
                pulse.add(fields)
                thermal.add(row, after: previous)
                oxygenWindows.add(row, adjacent: previous != nil, optical: optical, offset: offset)
                intervals.add(fields, row: row, adjacent: previous != nil, prior: previous)
                if (25...250).contains(row.pulse) {
                    sum += Int(row.pulse)
                    rateCount += 1
                }
                if rows.count == 300 {
                    lowest = min(lowest, row.pulse)
                    highest = max(highest, row.pulse)
                    if (30...220).contains(row.pulse) { rates += 1 }
                    if let previous, previous.maverickState != row.maverickState { changes += 1 }
                    if row.motionCandidate != nil { motion += 1 }
                    if let code = row.maverickActivityCode {
                        if code != 0 { active += 1 }
                    } else { unknown += 1 }
                }
                if let previous { movement.add(row, after: previous, adjacent: true) }
                previous = row
            }
            meanRate = rateCount > 0 ? Double(sum) / Double(rateCount) : nil
            // The general mean includes a wider range. Reuse it only when every
            // second also passes the stricter five-minute pulse screen.
            fiveMinute = rows.count == 300 ? FiveMinute(
                rateSeconds: rates, sleepCodeSeconds: segment.state2Rows, stateChanges: changes,
                motionSeconds: motion, activeSeconds: active, unknownActivitySeconds: unknown,
                meanBPM: rates == 300 ? meanRate : nil, pulseSpread: Int(highest - lowest)) : nil
            counterChange = rows.count > 1 ? movement.change : nil
            activityPairs = movement.activityPairs
        }
    }

    // B282 compares the body including flags, fraction and unknown bytes.
    // Scope the result to one database read. Raw packets remain available in sensorReplay.
    enum StoredInput: Hashable, Sendable { case summary, electrical, optical, motion, steps }

    struct StoredReplay {
        struct Key: Hashable {
            let recording: Int64
            let route: UInt8
            let revision: String
            let index, seconds: UInt32

            let layout: UInt8

            init(_ receipt: SensorReceipt, _ row: AdditionalRecord) {
                layout = row.number
                recording = receipt.recording
                route = receipt.route
                revision = receipt.revision
                index = row.index
                seconds = row.seconds
            }
        }
        enum Decision { case keepFirst(Int64), conflict }
        private var first: (key: Key, id: Int64, body: Data)?
        private(set) var collisions = [Key: Decision]()

        // Input is ordered by key and receipt ordinal. Only one body is retained.
        mutating func inspect(_ receipt: SensorReceipt) {
            var review = SensorReview()
            review.append(receipt)
            guard let row = review.additional, row.transport == .stored else { return }
            let key = Key(receipt, row)
            let body = receipt.frame.dropFirst(8).dropLast(4)
            guard let first, first.key == key else {
                self.first = (key, receipt.id, body)
                return
            }
            if first.body != body { collisions[key] = .conflict }
            else if collisions[key] == nil { collisions[key] = .keepFirst(first.id) }
        }
    }

    // These are packet counts by phone receipt time. Never combine them with
    // HRS coverage or assign a stored packet's measurement to its arrival day.
    struct Window: Sendable {
        mutating func checkClocks(_ spans: [WindowCoverage.BeatSpan]) {
            for span in spans {
                if pulseNeighbors.targets[span.recording, default: [:]].updateValue(span.last, forKey: span.first) == nil {
                    pulseNeighbors.clocks.total += 1
                }
            }
        }
        private(set) var pulseMatches = PulseMatches()
        private(set) var pulseNeighbors = PulseNeighbors()
        private(set) var liveClock = LiveIntervalClock()
        private(set) var storedIntervals = StoredIntervals()
        private(set) var repeatsByInput = [StoredInput: Int]()
        private(set) var conflictsByInput = [StoredInput: Int]()
        private(set) var summaries = 0, thermalCandidates = 0
        private(set) var thermal = ThermalContinuity()
        var repeatedThermal: Int { thermal.repeats }
        private(set) var livePulse = PulseComparison(), storedPulse = PulseComparison()
        private(set) var storedSleepFlags = 0
        private(set) var storedCounterReports = 0, alternateSources = 0
        private(set) var unknownCadence = 0
        private var movement = StoredMovement()
        var activityPairs: Int { movement.activityPairs }
        private(set) var activityCodes = [Int](repeating: 0, count: 4) // 0, 1, 2, unknown
        var storedCounterChange: Int? {
            continuous && summaries >= 2 ? movement.change : nil
        }
        // B402. Consume the first nonzero run even when it is too short or too long.
        struct FirstBurst: Sendable {
            private var entry: StoredSummary?
            private var length = 0
            private var hasCandidate = false
            private var delay: Int64?
            private(set) var entries = 0, complete = 0, eligible = 0, timed = 0, near = 0
            private(set) var latestTicks: Int64?

            mutating func interrupt() {
                entry = nil
                length = 0
                delay = nil
                hasCandidate = false
            }

            mutating func add(_ row: StoredSummary, after prior: StoredSummary?) {
                guard let prior else { interrupt(); return }
                if length == 30 && row.code82 == 0 {
                    complete += 1
                    if hasCandidate { eligible += 1 }
                    if let delay {
                        timed += 1
                        latestTicks = delay
                        if (1173 * 32768 ..< 1179 * 32768).contains(delay) { near += 1 }
                    }
                }
                guard row.restCode == 2 else { interrupt(); return }
                if prior.restCode != 2 {
                    entries += 1
                    entry = row
                }
                if let entry, row.code82 != 0 {
                    self.entry = nil
                    guard prior.code82 == 0 else { return }
                    if entry.fraction < 32768 && row.fraction < 32768 {
                        delay = (Int64(row.seconds) - Int64(entry.seconds)) * 32768
                            + Int64(row.fraction) - Int64(entry.fraction)
                    }
                } else if length == 0 { return }
                guard row.code82 != 0, length < 30 else { interrupt(); return }
                length += 1
                hasCandidate = hasCandidate || row.inBand82
            }
        }

        // B23/B76. Keep at most one zero-delimited candidate, including both boundaries.
        struct OxygenWindows: Sendable {
            private var rows = [StoredSummary]()
            private var lastEnd: UInt32?
            private(set) var alignment = OxygenAlignment()
            private(set) var pairs = 0, shortGap = 0, longGap = 0
            private(set) var latestSpacingSeconds: Int?
            private(set) var latestGapSeconds: Int?
            var firstBurst = FirstBurst()
            private(set) var complete = 0, candidates = 0, markers = 0, transitions = 0, periodic = 0
            private(set) var overTwenty = 0, overTwentyInContext = 0, dependentOn98 = 0
            private(set) var latestCandidate: Double?

            mutating func interrupt() {
                rows = []
                lastEnd = nil
            }

            mutating func add(_ row: StoredSummary, adjacent: Bool, optical: HistoryOptics? = nil, offset: Int = 0) {
                if !adjacent { interrupt() }
                guard row.fraction < 32768 else { return }
                if row.code82 != 0 {
                    if rows.count > 30 { interrupt() }
                    if !rows.isEmpty { rows.append(row) }
                    return
                }
                defer { rows = [row] }
                if rows.count == 1 { return }
                guard rows.count == 31 else { lastEnd = nil; return }
                let run = rows + [row]
                guard let segment = StoredSummary.inspect82(run), segment.complete == 1 else { lastEnd = nil; return }
                var inContext = false
                latestCandidate = nil
                complete += 1
                candidates += segment.candidates
                // Compare stored reports to the 50.41 scheduler. These rows
                // cannot establish the internal queue or sampling cadence.
                if segment.eligible82 > 20 {
                    overTwenty += 1
                    let context = rows.dropFirst().filter { $0.inBand82 && $0.maverickState.oxygenContext }
                    if context.count > 20 {
                        inContext = true
                        overTwentyInContext += 1
                        let codes = context.compactMap(\.maverickOxygenCandidate)
                        if codes.count <= 20 { dependentOn98 += 1 }
                        else {
                            // Lower median keeps the result an observed code, never an interpolated 98.
                            latestCandidate = Double(codes.sorted()[(codes.count - 1) / 2])
                        }
                    }
                }
                if let optical { alignment.compare(run, with: optical, end: offset, inContext: inContext) }
                markers += segment.withContext
                transitions += segment.statusTransitions
                if let lastEnd {
                    // Both runs last 30 seconds. The trailing zero starts the gap.
                    let spacing = Int(row.seconds) - Int(lastEnd)
                    let gap = Int(rows[1].seconds) - Int(lastEnd)
                    pairs += 1
                    latestSpacingSeconds = spacing
                    latestGapSeconds = gap
                    if gap == 570 { shortGap += 1 }
                    if gap == 1170 { longGap += 1 }
                    if (1199...1200).contains(spacing) { periodic += 1 }
                }
                lastEnd = row.seconds
            }
        }
        private(set) var oxygenWindows = OxygenWindows()
        private(set) var oxygenCandidates = 0, ambiguousOxygen = 0, oxygenContext = 0
        private(set) var oxygenZero = 0, oxygenOther = 0, repeatedOxygen = 0
        private(set) var oxygenInside = 0, oxygenOutside = 0
        private(set) var sourceBits = [Int](repeating: 0, count: 4)
        private(set) var pulsePackets = 0, onBodyPulsePackets = 0
        struct PowerWindow: Sendable {
            private(set) var counts = [UInt8: Int]()
            private(set) var latest = [UInt8: (received: Date, report: PowerReport)]()
            private(set) var pairedSeconds = 0
            private var source: (recording: Int64, route: UInt8)?
            private var levelSecond: UInt32?, gaugeSecond: UInt32?, pairedThrough: UInt32?

            mutating func interrupt() {
                levelSecond = nil
                gaugeSecond = nil
            }

            mutating func add(_ report: PowerReport, _ receipt: SensorReceipt) {
                let code = report.event
                counts[code, default: 0] += 1
                if latest[code].map({ $0.received < receipt.received }) ?? true {
                    latest[code] = (receipt.received, report)
                }
                guard code == 3 || code == 63 else { return }
                if source?.recording != receipt.recording || source?.route != receipt.route {
                    interrupt()
                    if source?.recording != receipt.recording { pairedThrough = nil }
                    source = (receipt.recording, receipt.route)
                }
                if code == 3 { levelSecond = report.seconds } else { gaugeSecond = report.seconds }
                if levelSecond == gaugeSecond, report.seconds > (pairedThrough ?? 0) {
                    pairedThrough = report.seconds
                    pairedSeconds += 1
                }
            }
        }
        // R235. Delayed history can arrive after a live event. Compare header seconds
        // in either order, never receipt times or inferred physiological sample times.
        private struct ThermalClock: Hashable {
            let route: UInt8
            let second: UInt32
        }
        private struct ThermalSource: OptionSet, Sendable {
            let rawValue: UInt8
            static let level = Self(rawValue: 1)
            static let transition = Self(rawValue: 2)
            static let summary = Self(rawValue: 4)
        }
        private var thermalClocks = [ThermalClock: ThermalSource]()
        private(set) var levelOverlap = 0, transitionOverlap = 0

        private mutating func noteThermal(_ source: ThermalSource, route: UInt8, second: UInt32) {
            let key = ThermalClock(route: route, second: second)
            guard thermalClocks[key, default: []].insert(source).inserted,
                  let seen = thermalClocks[key], seen.contains(.summary) else { return }
            if source != .transition && seen.contains(.level) { levelOverlap += 1 }
            if source != .level && seen.contains(.transition) { transitionOverlap += 1 }
        }

        private(set) var lastTransition: (received: Date, report: ThermalReport)?
        private(set) var lastLevel: (received: Date, report: ThermalReport)?
        private(set) var power = PowerWindow()
        private(set) var wearEvents = 0
        // B229. Count full packet runs without retaining their waveform samples.
        struct ElectricalContinuity: Sendable {
            private var last: (route: UInt8, index: UInt32, second: UInt32, fraction: UInt16, progress: UInt8)?
            private var run = 0, segmentBest = 0, savedBest = 0
            private var disordered = false
            private(set) var full = 0, partial = 0, invalidPhase = 0, excludedSegments = 0
            var longest: Int { max(savedBest, segmentBest) }

            mutating func interrupt() {
                savedBest = longest
                segmentBest = 0
                run = 0
                disordered = false
                last = nil
            }

            mutating func add(_ record: AdditionalRecord, _ receipt: SensorReceipt, count: Int, progress: UInt8) {
                if let last, last.route != receipt.route { interrupt() }
                let fraction = record.fraction
                let complete = count == (record.number == 16 ? 500 : 100)
                if complete { full += 1 } else { partial += 1 }
                if fraction >= 32768 { invalidPhase += 1 }
                guard !disordered else { return }
                if let last {
                    guard record.index > last.index, record.seconds > last.second else {
                        disordered = true
                        excludedSegments += 1
                        segmentBest = 0
                        return
                    }
                    if record.index - last.index != 1 || record.seconds - last.second != 1 ||
                        fraction != last.fraction || progress < last.progress { run = 0 }
                }
                last = (receipt.route, record.index, record.seconds, fraction, progress)
                run = complete && fraction < 32768 ? run + 1 : 0
                segmentBest = max(segmentBest, run)
            }
        }

        struct ElectricalReports: Sendable {
            private(set) var reviewSamples: [Int]?
            private(set) var filteredBlock: [Int]?
            private(set) var rawBlock: [Int]?
            private(set) var raw = 0, filtered = 0, flagged = 0, leadPairs = 0
            private(set) var reports = 0, leadsOn = 0, running = 0, withReasons = 0, unknownReasons = 0

            private(set) var rawTiming = ElectricalContinuity(), filteredTiming = ElectricalContinuity()
            private(set) var attempts = 0, interruptions = 0, reviews = 0, reviewBlocks = 0
            private(set) var afterReview = 0, continuousAfterReview = 0, withheld = 0
            // Bound the temporary live R17 trace. Never classify a truncated prefix as an attempt.
            fileprivate private(set) var trace = ElectricalTrace(.liveFiltered)
            private var channel: UInt8?
            private var traceCount = 0
            fileprivate static let limit = 120

            private mutating func endTrace() {
                guard traceCount > 0 else { return }
                defer { trace = ElectricalTrace(.liveFiltered); traceCount = 0; channel = nil }
                guard traceCount <= Self.limit else { withheld += 1; return }
                let guide = ElectricalGuide(trace)
                if guide.state == .unavailable { withheld += 1; return }
                attempts += guide.starts
                interruptions += guide.interruptions
                if let packets = guide.reviewPackets {
                    reviews += 1
                    if let samples = guide.reviewSamples { reviewSamples = samples.map(Int.init) }
                    reviewBlocks += packets.count
                    afterReview += guide.afterReview
                    continuousAfterReview += guide.continuousAfterReview
                }
            }

            mutating func interrupt() {
                rawTiming.interrupt()
                filteredTiming.interrupt()
                endTrace()
            }

            mutating func add(_ record: AdditionalRecord, _ receipt: SensorReceipt,
                              _ status: ElectricalStatus, codes: [Int]) {
                let count = codes.count
                if let flags = status.r17 {
                    if count == 100 && record.fraction < 32768 && flags.leadsOn && flags.unreadableReason == 0 && flags.unknownReasonBits == 0 {
                        filteredBlock = codes
                    }
                    filteredTiming.add(record, receipt, count: count, progress: status.progress)
                    if record.transport == .live {
                        if let channel, channel != receipt.route { endTrace() }
                        channel = receipt.route
                        traceCount += 1
                        if traceCount <= Self.limit { trace.receive(Array(receipt.frame)[...]) }
                        else if traceCount == Self.limit + 1 { trace = ElectricalTrace(.liveFiltered) }
                    }
                    filtered += count
                    reports += 1
                    if flags.leadsOn { leadsOn += 1 }
                    if flags.algorithmRunning { running += 1 }
                    if flags.unreadableReason != 0 { withReasons += 1 }
                    if flags.unknownReasonBits != 0 { unknownReasons += 1 }
                } else {
                    if count == 500 && record.fraction < 32768 && status.sampleFlags.allSatisfy({ $0 == 0 }) {
                        rawBlock = codes
                    }
                    rawTiming.add(record, receipt, count: count, progress: status.progress)
                    raw += count
                    flagged += status.sampleFlags.filter { $0 != 0 }.count
                    leadPairs += status.maverickLeadIQ.count
                }
            }
        }
        private(set) var liveECG = ElectricalReports(), storedECG = ElectricalReports()
        // B293. Only a stored raw trace and a live filtered trace from one
        // uninterrupted route can be compared. Neither arrival order is required.
        struct ElectricalAlignment: Sendable {
            private var raw = ElectricalTrace(.storedRaw)
            private var channel: UInt8?
            private var rawCount = 0, filteredCount = 0
            private var ambiguous = false
            private(set) var blocks = 0, withheld = 0
            private var correlationSum = 0.0
            var meanCorrelation: Double? { blocks > 0 ? correlationSum / Double(blocks) : nil }

            mutating func observe(_ record: AdditionalRecord, _ receipt: SensorReceipt) {
                let storedRaw = record.transport == .stored && record.number == 16
                guard storedRaw || (record.transport == .live && record.number == 17) else { return }
                if let channel, channel != receipt.route { ambiguous = true }
                channel = receipt.route
                if storedRaw {
                    rawCount += 1
                    if rawCount <= ElectricalReports.limit && !ambiguous { raw.receive(Array(receipt.frame)[...]) }
                } else { filteredCount += 1 }
            }

            mutating func conflict() { ambiguous = true }

            mutating func close(filtered: ElectricalTrace) {
                defer {
                    raw = ElectricalTrace(.storedRaw)
                    rawCount = 0
                    filteredCount = 0
                    channel = nil
                    ambiguous = false
                }
                guard rawCount > 0 && filteredCount > 0 else { return }
                guard !ambiguous, rawCount <= ElectricalReports.limit, filteredCount <= ElectricalReports.limit,
                      !raw.invalid, !filtered.invalid else { withheld += 1; return }
                for pair in raw.pairedCodes(with: filtered) {
                    let x = pair.raw.map(Double.init), y = pair.filtered.map(Double.init)
                    let meanX = x.reduce(0, +) / Double(x.count)
                    let meanY = y.reduce(0, +) / Double(y.count)
                    var xx = 0.0, xy = 0.0, yy = 0.0
                    for i in x.indices {
                        let a = x[i] - meanX, b = y[i] - meanY
                        xx += a * a
                        xy += a * b
                        yy += b * b
                    }
                    guard xx > 0, yy > 0 else { continue }
                    correlationSum += xy / (xx * yy).squareRoot()
                    blocks += 1
                }
            }
        }
        private(set) var ecgAlignment = ElectricalAlignment()

        private mutating func closeElectrical() {
            ecgAlignment.close(filtered: liveECG.trace)
            liveECG.interrupt()
            storedECG.interrupt()
        }

        struct BufferedTiming: Sendable {
            private struct Key: Hashable, Sendable {
                let route: UInt8
                let second: UInt32
                let fraction: UInt16
            }
            private enum Observation: Sendable { case screened, other, repeated, excluded }
            private var seen = [Key: Observation]()
            private var recording: Int64?
            private(set) var earlier = 0, sameSecond = 0, later = 0, invalid = 0
            private(set) var repeatedKeys = 0, uniqueScreened = 0
            var total: Int { earlier + sameSecond + later + invalid }

            mutating func finish() {
                seen = [:]
                recording = nil
            }

            mutating func add(_ row: ResearchRecord, _ receipt: SensorReceipt, excluded: Bool = false) {
                guard let order = BufferedClock(row), let second = row.embeddedSeconds,
                      let fraction = row.embeddedFraction, let column = row.optical.first else { return }
                if recording != receipt.recording { finish(); recording = receipt.recording }
                if !excluded {
                    switch order {
                    case .earlier: earlier += 1
                    case .sameSecond: sameSecond += 1
                    case .later: later += 1
                    case .invalid: invalid += 1
                    }
                }
                guard second > 0, second < .max, fraction < 32768 else { return }
                // A second carrier can compete even when its column or outer fraction fails.
                let key = Key(route: receipt.route, second: second, fraction: fraction)
                if excluded && (seen[key] == nil || seen[key] == .excluded) {
                    seen[key] = .excluded
                    return
                }
                if let prior = seen[key] {
                    if prior == .screened { uniqueScreened -= 1 }
                    if prior != .repeated { repeatedKeys += 1 }
                    seen[key] = .repeated
                    return
                }
                // B75's delayed profile applies only to tag 5. Tag 9 has no qualified lag.
                let timing = row.subtype == 5 ? row.flags == 0x80 && order == .earlier : order != .invalid
                let screened = timing && StoredOptical.fullAndVarying(column.prefix, count: row.subtype == 5 ? 25 : 50)
                seen[key] = screened ? .screened : .other
                if screened { uniqueScreened += 1 }
            }
        }

        private(set) var buffered5 = BufferedTiming(), buffered9 = BufferedTiming()
        // Compare the legacy rounded key without changing Froop's packet identity.
        // B72. The database replay has already removed retries and conflicting keys.
        struct CompactMatches: Sendable {
            private enum Pending: Sendable { case summary(StoredSummary), optical(Data) }
            private var pending = [UInt64: Pending]()
            private var source: (route: UInt8, revision: String)?
            private(set) var eligible = 0, pairs = 0, motion = 0, status = 0, flags = 0

            mutating func interrupt() {
                pending = [:]
                source = nil
            }

            mutating func observeSource(_ receipt: SensorReceipt) {
                if let source, source.route != receipt.route || source.revision != receipt.revision { interrupt() }
                source = (receipt.route, receipt.revision)
            }

            mutating func add(_ record: AdditionalRecord, _ receipt: SensorReceipt) {
                guard record.fraction < 32768 else { return }
                let key = UInt64(record.index) << 32 | UInt64(record.seconds)
                let frame: Data, summary: StoredSummary
                switch record.detail {
                case .summary(let row) where row.motionCandidate != nil:
                    guard case .optical(let data) = pending[key] else {
                        pending[key] = .summary(row)
                        return
                    }
                    frame = data
                    summary = row
                case .compact(let codes, _, _, _) where codes.count == 25:
                    eligible += 1
                    guard case .summary(let row) = pending[key] else {
                        pending[key] = .optical(receipt.frame)
                        return
                    }
                    frame = receipt.frame
                    summary = row
                default: return
                }
                pending.removeValue(forKey: key)
                guard let match = StoredOptical.compare(Array(frame)[...], with: summary) else { return }
                pairs += 1
                if match.motion { motion += 1 }
                if match.status { status += 1 }
                if match.flags { flags += 1 }
            }
        }
        private(set) var compactMatches = CompactMatches()

        struct CompactTiming: Sendable {
            private var keys = Set<UInt64>()
            private var previous: (route: UInt8, index: UInt32, seconds: UInt32, burst: UInt16)?
            private(set) var projected = 0, collisions = 0, invalid = 0, partial = 0
            private(set) var same = 0, advanced = 0, other = 0

            mutating func interrupt() {
                previous = nil
                keys = []
            }

            mutating func add(_ record: AdditionalRecord, route: UInt8, count: Int, burst: UInt16) {
                guard count == 25 else { partial += 1; interrupt(); return }
                guard let key = StoredSummary.androidMilliseconds(seconds: record.seconds, fraction: record.fraction)
                else { invalid += 1; interrupt(); return }
                if let previous, previous.route != route { interrupt() }
                projected += 1
                if !keys.insert(key).inserted { collisions += 1 }
                if let previous, record.index > previous.index, record.index - previous.index == 1,
                   record.seconds > previous.seconds, record.seconds - previous.seconds == 1 {
                    switch burst &- previous.burst {
                    case 0: same += 1
                    case 1: advanced += 1
                    default: other += 1
                    }
                }
                previous = (route, record.index, record.seconds, burst)
            }
        }
        private(set) var compactTiming = CompactTiming()

        struct StoredOptics: Sendable {
            var r20 = 0, r22 = 0, r26 = 0
            var codes = 0, incomplete = 0, ambiguous = 0, atLimit = 0, outside = 0
            var packets: Int { r20 + r22 + r26 }

            mutating func add(_ prefix: [Int64], expected: Int, rails: Int) {
                codes += prefix.count
                if prefix.count < expected { incomplete += 1 }
                ambiguous += rails
                atLimit += prefix.filter { $0 == -524288 || $0 == 524287 }.count
            }
        }
        private(set) var storedOptics = StoredOptics()
        private(set) var researchSteps = 0, researchCadence = 0
        private(set) var researchMotion = 0, researchVectors = 0, researchRails = 0
        private(set) var storedMotion = 0, partialMotion = 0, clippedMotion = 0, offGridMotion = 0
        // R238. Header cadence only. A rate hypothesis never enables a waveform model.
        struct OpticalTiming: Sendable {
            private(set) var pairActivity = OpticalFrame.PairActivity()
            private(set) var configured25 = 0, configured50 = 0, unknown = 0
            private(set) var stable25 = 0, stable50 = 0
            private(set) var screenedPackets = 0, singleSelector = 0, multipleSelectors = 0
            private var prior: (index: UInt32, second: UInt32, phase: UInt16, channel: UInt8,
                                context: [UInt8], routes: [OpticalFrame.Route?], elapsed: Double, allScreened: Bool)?

            // B249–250. Overlapping pairs share samples. Keep each path's longest
            // run separately and never add their header spans together.
            struct Path: Hashable, Sendable {
                let first, second, rate: Int
            }
            private var active = [Path: Int]()
            private var segment = [Path: Int]()
            private var completed = [Path: Int]()
            private(set) var excludedSegments = 0
            private var disordered = false
            var longestRuns: [Path: Int] { completed.merging(segment, uniquingKeysWith: max) }

            private var lastHeader: (channel: UInt8, index: UInt32, second: UInt32)?
            private var lastPairHz: Int?

            mutating func interrupt() {
                pairActivity.interrupt()
                completed.merge(segment, uniquingKeysWith: max)
                segment.removeAll()
                active.removeAll()
                disordered = false
                prior = nil
                lastHeader = nil
                lastPairHz = nil
            }

            mutating func add(_ frame: OpticalFrame, _ receipt: SensorReceipt) {
                let rate = frame.maverickRateHz
                switch rate {
                case 25: configured25 += 1
                case 50: configured50 += 1
                default: unknown += 1
                }
                if let lastHeader, lastHeader.channel != receipt.route { interrupt() }
                pairActivity.add(frame, channel: receipt.route)
                if let lastHeader, frame.index <= lastHeader.index || frame.seconds <= lastHeader.second {
                    // Late copies can invalidate a run that ended before the current frame.
                    if !disordered { excludedSegments += 1 }
                    disordered = true
                    segment.removeAll()
                    active.removeAll()
                    if frame.transport == .live {
                        if frame.index == lastHeader.index || frame.seconds == lastHeader.second {
                            if lastPairHz == 25 { stable25 -= 1 }
                            if lastPairHz == 50 { stable50 -= 1 }
                        }
                        lastPairHz = nil
                        prior = nil
                        return
                    }
                }
                lastHeader = (receipt.route, frame.index, frame.seconds)
                lastPairHz = nil
                guard let hz = rate, frame.seconds > 0, frame.seconds < .max,
                      SensorStudy.gridPhase(frame.fraction) else { prior = nil; active.removeAll(); return }
                let routes = OpticalFrame.screened(frame.blocks, count: hz)
                let populated = frame.blocks.filter { !$0.a.samples.isEmpty }.count
                let allScreened = populated > 0 && routes.compactMap({ $0 }).count == 2 * populated
                let sources = OpticalSource.classify(frame, routes: routes).enumerated().compactMap { i, state -> (Int, UInt8)? in
                    guard case .selected(let source) = state else { return nil }
                    return (2*i, source)
                }
                if allScreened {
                    screenedPackets += 1
                    let selectors = Set(sources.map { $0.1 })
                    if selectors.count == 1 { singleSelector += 1 }
                    if selectors.count > 1 { multipleSelectors += 1 }
                }
                var previousRoutes: [OpticalFrame.Route?]?
                if let prior, prior.channel == receipt.route, prior.context == frame.context,
                   frame.fraction == prior.phase,
                   frame.index > prior.index, frame.index - prior.index == 1,
                   frame.seconds > prior.second, frame.seconds - prior.second == 1,
                   frame.transport == .stored || (receipt.elapsed > prior.elapsed && receipt.elapsed - prior.elapsed <= 2) {
                    previousRoutes = prior.routes
                    if allScreened && prior.allScreened && prior.routes == routes {
                        lastPairHz = hz
                        if hz == 25 { stable25 += 1 } else { stable50 += 1 }
                    }
                }
                var next = [Path: Int]()
                if !disordered {
                    for (i, a) in sources {
                        for (j, b) in sources where i < j && a != b {
                            let path = Path(first: i/2 + 1, second: j/2 + 1, rate: hz)
                            let unchanged = [i, i+1, j, j+1].allSatisfy { previousRoutes?[$0] == routes[$0] }
                            let length = unchanged ? active[path, default: 0] + 1 : 1
                            next[path] = length
                            segment[path] = max(segment[path, default: 0], length)
                        }
                    }
                }
                active = next
                prior = (frame.index, frame.seconds, frame.fraction, receipt.route, frame.context, routes, receipt.elapsed, allScreened)
            }
        }
        private(set) var liveTiming = OpticalTiming(), storedTiming = OpticalTiming()

        private(set) var opticalPackets = 0, motionPackets = 0, stepPackets = 0
        private(set) var invalid = 0
        private var previous: (row: StoredSummary, receipt: SensorReceipt)?
        private var lastStep: (sample: CompactReport, receipt: SensorReceipt)?
        private var stepRise = 0, stepRunIntact = true

        // A six-minute observation bounds this buffer. Only aggregate evidence
        // survives finish(). Never map a receipt or candidate axis to a sleep label.
        private struct MotionRow {
            let record: SensorStudy.Record
            let elapsed: Double
            let heart: HeartReceipt?
        }
        private struct PulseRow {
            let tick: UInt64
            let elapsed: Double
            let route: UInt8
            let bpm: UInt8
        }
        private var compactRows = [PulseRow]()
        private var compactDisordered = false
        private(set) var sourceWindows = 0
        private var sourceRateSum = 0
        var matchedMeanBPM: Double? {
            sourceWindows > 0 ? Double(sourceRateSum) / Double(5 * sourceWindows) : nil
        }
        private var run = [MotionRow]()
        private var lights = [(frame: OpticalFrame, elapsed: Double, route: UInt8, anchor: Int64)]()
        struct QuietSpan {
            let recording, first: Int64
            let start: Double
            var last: Int64
            var end: Double
        }
        private var quietSpans = [QuietSpan]()
        private(set) var quietSpanCount = 0
        fileprivate(set) var quietIntervals = QuietIntervals()
        private var lightDisordered = false
        private var previousLight: (index: UInt32, second: UInt32)?
        private(set) var opticalWindows = 0

        struct OpticalComparison {
            let quietCount, otherCount: Int
            let quietCorrelation, otherCorrelation, controlAdvantage: Double?
            var count: Int { quietCount + otherCount }
        }
        private(set) var opticalComparison: OpticalComparison?

        // B183 uses four contiguous headers and three seconds of differences.
        // Keep the largest run separate so recordings never share a baseline.
        private mutating func compareLight(_ records: [SensorStudy.Record]) {
            guard lights.count >= 4, !lightDisordered, let route = priorMotion?.route else { return }
            var quiet = [OpticalShape.Comparison](), other = [OpticalShape.Comparison]()
            var previousQuiet: OpticalFrame?
            var cursor = 0
            for start in stride(from: 0, through: records.count - 4, by: 4) {
                let rows = records[start..<(start + 4)]
                while cursor < lights.count && lights[cursor].frame.index < records[start].index { cursor += 1 }
                guard cursor + 4 <= lights.count else { break }
                let group = lights[cursor..<(cursor + 4)]
                guard group.enumerated().allSatisfy({ j, light in
                    let record = records[start + j]
                    let frame = light.frame
                    guard case let .motion(_, _, phase) = record.codes,
                          frame.index == record.index, frame.seconds == record.seconds, frame.fraction == phase,
                          light.route == route, abs(light.elapsed - run[start + j].elapsed) <= 2 else { return false }
                    if j == 0 { return true }
                    let gap = light.elapsed - lights[cursor + j - 1].elapsed
                    return gap > 0 && gap <= 2
                }) else { continue }
                let frames = group.map(\.frame)
                guard OpticalShape.stable(frames), let result = OpticalShape.compare(frames) else { continue }
                guard SensorStudy.quietNorm(rows) != nil else { other.append(result); continue }
                quiet.append(result)
                guard let recording = lastReceipt?.recording, let first = group.first, let last = group.last,
                      zip(group, group.dropFirst()).allSatisfy({ $0.anchor <= $1.anchor }) else { continue }
                if let previousQuiet, let span = quietSpans.last,
                   first.frame.index - previousQuiet.index == 1, OpticalShape.stable([previousQuiet, first.frame]),
                   first.elapsed > span.end, first.elapsed - span.end <= 2, first.anchor >= span.last {
                    quietSpans[quietSpans.count - 1].last = last.anchor
                    quietSpans[quietSpans.count - 1].end = last.elapsed
                } else {
                    quietSpans.append(QuietSpan(recording: recording, first: first.anchor, start: first.elapsed,
                                                last: last.anchor, end: last.elapsed))
                }
                previousQuiet = last.frame
            }
            opticalWindows += quiet.count + other.count
            guard quiet.count + other.count > (opticalComparison?.count ?? 0) else { return }
            opticalComparison = OpticalComparison(quietCount: quiet.count, otherCount: other.count,
                quietCorrelation: quiet.count >= 6 ? OpticalShape.median(quiet, \.same) : nil,
                otherCorrelation: other.count >= 6 ? OpticalShape.median(other, \.same) : nil,
                controlAdvantage: quiet.count >= 6 ? OpticalShape.median(quiet, \.advantage) : nil)
        }
        private var lastReceipt: (recording: Int64, ordinal: Int64, elapsed: Double)?
        private var priorMotion: (route: UInt8, index: UInt32, second: UInt32, phase: UInt16, elapsed: Double)?
        private var startup = 2
        private var disordered = false
        private(set) var motionWindows = 0, pulseBrackets = 0, contactWindows = 0
        private(set) var peakVariationG: Double?
        private(set) var peakRotationDPS: Double?

        // Compare headers only. B215 rules out treating R21 as a known first-sample clock.
        private func matchedRateSum(at i: Int, cursor: inout Int) -> Int? {
            guard !compactDisordered, let route = priorMotion?.route,
                  case let .motion(_, _, phase) = run[i].record.codes else { return nil }
            let start = UInt64(run[i].record.seconds) * 32768 + UInt64(phase)
            while cursor < compactRows.count && compactRows[cursor].tick < start { cursor += 1 }
            let end = start + 5 * 32768
            let first = cursor
            while cursor < compactRows.count && compactRows[cursor].tick < end { cursor += 1 }
            guard cursor - first == 5 else { return nil }
            var sum = 0
            for (j, pulse) in compactRows[first..<cursor].enumerated() {
                guard (pulse.tick - start) / 32768 == UInt64(j), pulse.route == route,
                      (25...250).contains(pulse.bpm),
                      abs(pulse.elapsed - run[i + j].elapsed) <= 2 else { return nil }
                if j > 0 {
                    let prev = compactRows[first + j - 1]
                    guard pulse.tick / 32768 == prev.tick / 32768 + 1,
                          pulse.tick - prev.tick <= 49152,
                          pulse.elapsed > prev.elapsed, pulse.elapsed - prev.elapsed <= 2 else { return nil }
                }
                sum += Int(pulse.bpm)
            }
            return sum
        }

        private mutating func closeMotionRun() {
            defer {
                run.removeAll(keepingCapacity: true)
                compactRows.removeAll(keepingCapacity: true)
                compactDisordered = false
                lights.removeAll(keepingCapacity: true)
                lightDisordered = false
                previousLight = nil
            }
            var cursor = 0
            guard run.count >= 60 else { return }
            let records = run.map(\.record)
            guard SensorStudy.period(records) != nil else { return }
            compareLight(records)
            for i in stride(from: 0, through: run.count - 5, by: 5) {
                let block = run[i..<(i + 5)]
                guard let features = DetectionEpoch.summarizeMotion(block, sampleOrderKnown: false, samples: {
                    guard case let .motion(a, g, _) = $0.record.codes else { return ([], nil) }
                    let axes = SensorStudy.candidateAxes(a, g)
                    return (axes.a, axes.g)
                }), let spin = features.rotationDPS else { continue }
                motionWindows += 1
                peakVariationG = max(peakVariationG ?? 0, features.accelerationG)
                peakRotationDPS = max(peakRotationDPS ?? 0, spin)

                // Each sensor anchor is the most recent heart receipt, not a
                // sensor timestamp. Require the sixth packet to close interval five.
                guard i + 5 < run.count else { continue }
                if let sum = matchedRateSum(at: i, cursor: &cursor) {
                    sourceWindows += 1
                    sourceRateSum += sum
                }
                let matched = (i..<(i + 5)).allSatisfy { j in
                    let left = run[j], right = run[j + 1]
                    guard let a = left.heart, let b = right.heart else { return false }
                    return b.id - a.id == 1 && !b.startsSegment && (25...250).contains(b.bpm) &&
                        a.elapsed >= 0 && a.elapsed < left.elapsed && b.elapsed > left.elapsed &&
                        b.elapsed < right.elapsed && b.elapsed - a.elapsed <= LiveSession.maximumCoverageGap
                }
                guard matched else { continue }
                pulseBrackets += 1
                // The first anchor precedes the window. The next five fall inside it.
                if run[(i + 1)...(i + 5)].allSatisfy({ $0.heart?.contactConfirmed == true }) {
                    contactWindows += 1
                }
            }
        }

        private mutating func breakMotion() {
            closeMotionRun()
            priorMotion = nil
            startup = 2
            disordered = false
        }

        private mutating func motion(_ packet: Packet, _ receipt: SensorReceipt, _ heart: HeartReceipt?) {
            guard !disordered, let index = packet.index else { return }
            defer { priorMotion = (receipt.route, index, packet.seconds, packet.phase, receipt.elapsed) }
            if let prior = priorMotion {
                guard prior.route == receipt.route, index > prior.index, packet.seconds > prior.second else {
                    run.removeAll()
                    disordered = true
                    return
                }
                let delta = receipt.elapsed - prior.elapsed
                if index - prior.index != 1 || packet.seconds - prior.second != 1 ||
                    packet.phase != prior.phase || delta <= 0 || delta > 2 {
                    // R20 can arrive before the R21 that reveals a new motion run.
                    let pending = lightDisordered ? [] : lights.filter {
                        $0.frame.index >= index && $0.frame.seconds >= packet.seconds &&
                            $0.route == receipt.route && receipt.elapsed - $0.elapsed <= 2
                    }
                    closeMotionRun()
                    lights = pending
                    if let last = pending.last { previousLight = (last.frame.index, last.frame.seconds) }
                }
            }
            if startup > 0 { startup -= 1; return }
            guard packet.screened else { closeMotionRun(); return }
            guard run.count < 360 else { run.removeAll(); disordered = true; return }
            let ms = Int(((receipt.elapsed - (run.first?.elapsed ?? receipt.elapsed)) * 1000).rounded())
            let row = SensorStudy.Record(index: index, seconds: packet.seconds, ms: ms,
                codes: .motion(packet.acceleration, packet.gyro, fraction: packet.phase))
            run.append(MotionRow(record: row, elapsed: receipt.elapsed, heart: heart))
        }


        // Only a single unbroken sequence supports a net change. A report
        // count never supplies a step total or coverage outside this series.
        var counterChange: Int? { stepPackets >= 2 && stepRunIntact ? stepRise : nil }
        private var continuous = true
        private var thermalSum = 0.0

        // B401. Only state 2, with separate denominators. Code 98 remains ambiguous.
        private var stateSkin = [Int16]()
        private var stateCodeSum = 0
        private(set) var stateTemperatures = 0, stateCodes = 0, stateAmbiguous = 0
        private(set) var stateMedian: Double?
        var stateCodeMean: Double? {
            continuous && stateCodes > 0 ? Double(stateCodeSum) / Double(stateCodes) : nil
        }

        // Same minimum as B405, with stricter continuity because there is
        // no verified sleep label or completed history transfer on the phone.
        var experimentalMean: Double? {
            guard continuous, summaries >= 300, thermalCandidates == summaries else { return nil }
            return thermalSum / Double(summaries) / 100
        }

        @discardableResult
        mutating func finish() -> [QuietSpan] {
            // Only aggregate fields leave the database actor.
            if continuous && !stateSkin.isEmpty {
                stateSkin.sort()
                let n = stateSkin.count
                stateMedian = Double(Int(stateSkin[(n - 1) / 2]) + Int(stateSkin[n / 2])) / 200
            }
            stateSkin = []
            breakMotion()
            run = []
            compactRows = []
            lights = []
            lastReceipt = nil
            thermalClocks = [:]
            pulseMatches.finish()
            pulseNeighbors.finish()
            liveClock.interrupt()
            buffered5.finish()
            buffered9.finish()
            liveTiming.interrupt()
            storedTiming.interrupt()
            compactTiming.interrupt()
            compactMatches.interrupt()
            closeElectrical()
            previous = nil
            oxygenWindows.interrupt()
            oxygenWindows.firstBurst.interrupt()
            storedIntervals.interrupt()
            lastStep = nil
            defer { quietSpans = [] }
            guard zip(quietSpans, quietSpans.dropFirst()).allSatisfy({
                $0.recording != $1.recording || $0.end < $1.start
            }) else { return [] }
            quietSpanCount = quietSpans.count
            return quietSpans
        }

        mutating func append(_ receipt: SensorReceipt, heart: HeartReceipt? = nil,
                             following: HeartReceipt? = nil, interval: DateInterval? = nil,
                             collisions: [StoredReplay.Key: StoredReplay.Decision] = [:]) {
            if let lastReceipt, receipt.recording != lastReceipt.recording ||
                !receipt.valid || receipt.id - lastReceipt.ordinal != 1 || receipt.elapsed < lastReceipt.elapsed {
                power.interrupt()
                pulseNeighbors.interruptPulseBlock()
                liveClock.interrupt()
                liveTiming.interrupt()
                storedTiming.interrupt()
                compactTiming.interrupt()
                compactMatches.interrupt()
                closeElectrical()
                thermalClocks.removeAll(keepingCapacity: true)
                breakMotion()
            }
            compactMatches.observeSource(receipt)
            lastReceipt = receipt.valid ? (receipt.recording, receipt.id, receipt.elapsed) : nil
            var single = SensorReview()
            single.append(receipt)
            if single.rows[.pulse]?.packet.compact?.sourceTicks32768 == nil { liveClock.interrupt() }
            if single.additional?.number != 18 { storedIntervals.interrupt() }
            if single.frames != 1 { thermalClocks.removeAll(keepingCapacity: true) }
            if let report = single.thermalReport {
                switch report {
                case .transition(let event):
                    if event.previous != event.next { pulseNeighbors.interruptPulseBlock() }
                    noteThermal(.transition, route: receipt.route, second: report.seconds)
                    if receipt.received >= (lastTransition?.received ?? .distantPast) {
                        lastTransition = (receipt.received, report)
                    }
                case .level:
                    noteThermal(.level, route: receipt.route, second: report.seconds)
                    if receipt.received >= (lastLevel?.received ?? .distantPast) {
                        lastLevel = (receipt.received, report)
                    }
                }
                return
            }
            if let report = single.power {
                power.add(report, receipt)
                return
            }
            if single.marker != nil || single.frames != 1 {
                power.interrupt()
                pulseNeighbors.interruptPulseBlock()
                liveClock.interrupt()
                liveTiming.interrupt()
                storedTiming.interrupt()
                compactTiming.interrupt()
                compactMatches.interrupt()
                closeElectrical()
            }
            if single.marker != nil {
                breakMotion()
                if lastStep != nil { stepRunIntact = false }
                return
            }
            guard single.frames == 1 else {
                breakMotion()
                if !receipt.frame.isEmpty { invalid += 1 }
                if previous != nil { continuous = false }
                if lastStep != nil { stepRunIntact = false }
                return
            }
            // A transition breaks continuity. Never carry an on-body report forward.
            if single.wearEvent != nil {
                pulseNeighbors.interruptPulseBlock()
                wearEvents += 1
                breakMotion()
            }
            if single.pulseSeconds != nil {
                if single.rows[.pulse]?.packet.compact?.sourceTicks32768 == nil { pulseNeighbors.interruptPulseBlock() }
                pulsePackets += 1
                if single.reportedOnBody == true { onBodyPulsePackets += 1 }
                if let report = single.rows[.pulse]?.packet.compact,
                   case let .pulse(_, _, rate, _, wear) = report, let tick = report.sourceTicks32768 {
                    if let fields = single.compactFields {
                        livePulse.add(fields)
                        if let interval {
                            pulseNeighbors.add(fields, tick: tick, receipt: receipt, worn: wear?.code == 1,
                                               prior: heart, next: following, in: interval)
                        }
                        liveClock.add(fields, tick: tick, receipt: receipt)
                        pulseMatches.add(fields, tick: tick, receipt: receipt, stored: false)
                    }
                    if compactRows.count >= 360 || tick <= (compactRows.last?.tick ?? 0) {
                        compactDisordered = true
                    } else {
                        compactRows.append(PulseRow(tick: tick, elapsed: receipt.elapsed,
                            route: receipt.route, bpm: wear?.code == 1 ? rate : 0))
                    }
                }
                // A late off-body correction can contradict a buffered on-body tick.
                if single.reportedOnBody == false { breakMotion() }
            }
            if let packet = single.rows[.optical]?.packet, let frame = packet.light {
                opticalPackets += 1
                liveTiming.add(frame, receipt)
                if lights.count >= 360 || previousLight.map({ frame.index <= $0.index || frame.seconds <= $0.second }) == true {
                    lightDisordered = true
                } else if packet.screened {
                    lights.append((frame, receipt.elapsed, receipt.route, receipt.anchor))
                }
                previousLight = (frame.index, frame.seconds)
            }
            if let packet = single.rows[.motion]?.packet {
                motionPackets += 1
                motion(packet, receipt, heart)
            }
            if let sample = single.rows[.steps]?.packet.compact {
                stepPackets += 1
                if let prior = lastStep {
                    let elapsed = receipt.elapsed - prior.receipt.elapsed
                    if receipt.recording == prior.receipt.recording,
                       receipt.id - prior.receipt.id == 1, receipt.route == prior.receipt.route,
                       receipt.anchor >= prior.receipt.anchor, receipt.received >= prior.receipt.received,
                       elapsed > 0, elapsed <= 2,
                       let rise = sample.counterRise(after: prior.sample), rise <= StepDay.maxRise {
                        stepRise += rise
                    } else {
                        stepRunIntact = false
                    }
                }
                lastStep = (sample, receipt)
            }
            guard let extra = single.additional else { return }
            if extra.transport == .stored, let decision = collisions[StoredReplay.Key(receipt, extra)] {
                switch decision {
                case .keepFirst(let id) where id == receipt.id: break
                case .keepFirst:
                    for input in extra.inputs { repeatsByInput[input, default: 0] += 1 }
                    return
                case .conflict:
                    if extra.number == 20 { storedTiming.interrupt() }
                    if extra.number == 26 { compactTiming.interrupt() }
                    if case .research(let row) = extra.detail {
                        if row.subtype == 5 { buffered5.add(row, receipt, excluded: true) }
                        if row.subtype == 9 { buffered9.add(row, receipt, excluded: true) }
                    }
                    if extra.inputs.contains(.electrical) {
                        if extra.number == 16 { ecgAlignment.conflict() }
                        storedECG.interrupt()
                    }
                    for input in extra.inputs { conflictsByInput[input, default: 0] += 1 }
                    if case .summary(let row) = extra.detail {
                        pulseMatches.addStored(row, receipt: receipt, conflict: true)
                        continuous = false
                        storedIntervals.interrupt()
                    }
                    return
                }
            }
            switch extra.detail {
            case .optical(let row):
                storedTiming.add(row, receipt)
                storedOptics.r20 += 1
                for block in row.blocks {
                    for slot in [block.a, block.b] {
                        var counts = ChannelCounts()
                        _ = counts.record(slot)
                        storedOptics.codes += slot.samples.count
                        storedOptics.atLimit += counts.rails
                        storedOptics.outside += counts.outside
                    }
                }
            case .research(let row):
                if row.subtype == 5 { buffered5.add(row, receipt) }
                if row.subtype == 9 { buffered9.add(row, receipt) }
                if row.stepCount != nil { researchSteps += 1 }
                if row.cadence != nil { researchCadence += 1 }
                if !row.acceleration.isEmpty {
                    researchMotion += 1
                    researchVectors += row.acceleration.count
                    var counts = ChannelCounts()
                    _ = counts.record(row.acceleration)
                    researchRails += counts.rails
                }
                if !row.optical.isEmpty { storedOptics.r22 += 1 }
                for column in row.optical {
                    storedOptics.add(column.prefix, expected: column.deltas.count + 1, rails: column.rails)
                }
            case .compact(let prefix, let burst, let rails, _):
                compactMatches.add(extra, receipt)
                compactTiming.add(extra, route: receipt.route, count: prefix.count, burst: burst)
                storedOptics.r26 += 1
                storedOptics.add(prefix, expected: 25, rails: rails)
            case .motion(let row):
                storedMotion += 1
                if !row.full { partialMotion += 1 }
                if row.clipped { clippedMotion += 1 }
                if !row.onGrid { offGridMotion += 1 }
            case .summary(let row):
                compactMatches.add(extra, receipt)
                pulseMatches.addStored(row, receipt: receipt)
                if row.fraction < 32768 && row.pairedThermalCandidate {
                    noteThermal(.summary, route: receipt.route, second: row.seconds)
                }
                let fields = PulseFields(row)
                var sameRun = false
                var adjacentSummary: StoredSummary?
                if let prior = previous {
                    let adjacent = receipt.recording == prior.receipt.recording &&
                        receipt.id - prior.receipt.id == 1 && receipt.route == prior.receipt.route &&
                        receipt.anchor >= prior.receipt.anchor && receipt.elapsed >= prior.receipt.elapsed &&
                        receipt.received >= prior.receipt.received && row.follows(prior.row)
                    if adjacent && receipt.revision == prior.receipt.revision { adjacentSummary = prior.row }
                    sameRun = adjacent && row.fraction == prior.row.fraction
                    if !sameRun || adjacentSummary == nil { continuous = false }
                    movement.add(row, after: prior.row, adjacent: sameRun && adjacentSummary != nil)
                    // The estimator can cache its output. Equality cannot prove reuse.
                    if sameRun, adjacentSummary != nil, row.fraction < 32768, row.code82 != 0, row.code82 == prior.row.code82 {
                        repeatedOxygen += 1
                    }
                }
                thermal.add(row, after: sameRun ? adjacentSummary : nil)
                // Different routes and recordings have independent sequence domains.
                let priorSource = previous.flatMap {
                    $0.receipt.recording == receipt.recording && $0.receipt.route == receipt.route ? $0.row : nil
                }
                oxygenWindows.firstBurst.add(row, after: adjacentSummary)
                oxygenWindows.add(row, adjacent: sameRun && adjacentSummary != nil)
                storedIntervals.add(fields, row: row, adjacent: sameRun && row.fraction < 32768, prior: priorSource)
                previous = (row, receipt)
                summaries += 1
                storedPulse.add(fields)
                if row.maverickState == .sleep { storedSleepFlags += 1 }
                if row.maverickIMUCounter != nil { storedCounterReports += 1 }
                if row.maverickCounterSource == .alternate { alternateSources += 1 }
                activityCodes[Int(row.maverickActivityCode ?? 3)] += 1
                if row.maverickCadenceCode == nil { unknownCadence += 1 }
                if row.fraction >= 32768 { continuous = false }
                if continuous && row.restCode == 2 {
                    if row.thermalHypothesis.skin != nil {
                        stateSkin.append(row.skinSigned)
                        stateTemperatures += 1
                    }
                    if row.inBand82 {
                        stateCodeSum += Int(row.code82)
                        stateCodes += 1
                        if row.ambiguousOxygenCode { stateAmbiguous += 1 }
                    }
                }
                if row.pairedThermalCandidate {
                    thermalCandidates += 1
                    thermalSum += Double(row.skinSigned)
                }
                sourceBits[Int(row.sourceBits.rawValue)] += 1
                if row.maverickState.oxygenContext { oxygenContext += 1 }
                if row.code82 == 0 { oxygenZero += 1 }
                else if row.maverickState.oxygenContext { oxygenInside += 1 }
                else { oxygenOutside += 1 }
                if row.ambiguousOxygenCode { ambiguousOxygen += 1 }
                else if row.inBand82 { oxygenCandidates += 1 }
                else if row.code82 != 0 { oxygenOther += 1 }
            case .electrical(let codes, let status):
                ecgAlignment.observe(extra, receipt)
                switch extra.transport {
                case .live: liveECG.add(extra, receipt, status, codes: codes)
                case .stored: storedECG.add(extra, receipt, status, codes: codes)
                }
            }
        }
    }

    private enum Kind { case motion, optical, steps, pulse, wear }
    private struct Packet: Sendable {
        let kind: Kind
        let seconds: UInt32
        var index: UInt32?
        var phase: UInt16 = 0
        var compact: CompactReport?
        var wear: Bool?
        var acceleration = [SIMD3<Int16>]()
        var gyro = [SIMD3<Int16>]()
        var light: OpticalFrame?
        var optical = [[Int32]]()
        var labels = [String]()
        var routes: [OpticalFrame.Route?] = []
        var context = [UInt8]()
        var screened = true

        // Called only after StreamFrames has checked direction, size and both CRCs.
        init?(_ frame: ArraySlice<UInt8>, revision: String) {
            guard revision == "50.44.1.0", frame.startIndex == 0, frame.count >= 24 else { return nil }
            func word(_ offset: Int) -> UInt32 {
                frame[offset..<(offset + 4)].reversed().reduce(0) { $0 << 8 | UInt32($1) }
            }
            switch (frame[8], frame[9]) {
            case (43, 21):
                guard case let .motion(a, g, fraction) = LiveCodes.decode(frame) else { return nil }
                kind = .motion
                index = word(11)
                seconds = word(15)
                phase = fraction
                acceleration = a
                gyro = g
                var counts = ChannelCounts()
                _ = counts.record(a)
                _ = counts.record(g)
                screened = a.count == 100 && g.count == 100 && counts.rails == 0 && SensorStudy.gridPhase(phase)
            case (43, 20):
                guard let row = OpticalFrame(frame) else { return nil }
                kind = .optical
                light = row
                index = row.index
                seconds = row.seconds
                phase = row.fraction
                routes = OpticalFrame.screened(row.blocks)
                context = row.context
                for (i, block) in row.blocks.enumerated() where !block.a.samples.isEmpty {
                    for (letter, slot) in [("A", block.a), ("B", block.b)] {
                        let config = slot.settings.configuration
                        labels.append("\(i + 1)\(letter) · S\(slot.source) D\(slot.detector)" + (config == 0 ? "" : " · config \(config)"))
                        optical.append(slot.samples)
                    }
                }
                guard !optical.isEmpty else { return nil }
                screened = row.rateCode == 25 && SensorStudy.gridPhase(phase) &&
                    routes.compactMap { $0 }.count == optical.count
            case (40, 2), (41, 1):
                guard let report = CompactReport(frame), report.sourceTicks32768 != nil else { return nil }
                compact = report
                switch report {
                case let .steps(id, time, fraction, _, status):
                    kind = .steps
                    index = id
                    seconds = time
                    phase = fraction
                    screened = status == 1
                case let .pulse(time, fraction, _, _, _):
                    kind = .pulse
                    seconds = time
                    phase = fraction
                }
            case (48, _) where frame.count == 24 && [9, 10].contains(frame[10]):
                guard frame[11] == 0, frame[18] == 0, frame[19] == 0 else { return nil }
                kind = .wear
                seconds = word(12)
                wear = frame[10] == 9
            default: return nil
            }
            guard seconds > 0, seconds < .max else { return nil }
        }
    }

    static func accepts(_ frame: ArraySlice<UInt8>, revision: String) -> Bool {
        Packet(frame, revision: revision) != nil
    }

    private var rows = [Kind: (packet: Packet, receipt: SensorReceipt)]()
    private var lastPair: UInt32?
    private var last: SensorReceipt?
    private(set) var frames = 0, gaps = 0, duplicates = 0, rejected = 0, alignedPairs = 0, unscreened = 0
    private(set) var stepChange: Int?
    private(set) var latest: Date?
    private(set) var sourceSeconds: UInt32?
    private(set) var reportedOnBody: Bool?

    var acceleration: [SIMD3<Int16>] { rows[.motion]?.packet.acceleration ?? [] }
    var gyro: [SIMD3<Int16>] { rows[.motion]?.packet.gyro ?? [] }
    var optical: [[Int32]] { rows[.optical]?.packet.optical ?? [] }
    var liveOpticalFrame: OpticalFrame? { rows[.optical]?.packet.light }
    var opticalLabels: [String] { rows[.optical]?.packet.labels ?? [] }
    var motionSeconds: UInt32? { rows[.motion]?.packet.seconds }
    var opticalSeconds: UInt32? { rows[.optical]?.packet.seconds }
    var stepSeconds: UInt32? { rows[.steps]?.packet.seconds }
    fileprivate var liveStep: CompactReport? { rows[.steps]?.packet.compact }
    var wearSeconds: UInt32? { rows[.wear]?.packet.seconds }
    var pulseSeconds: UInt32? { rows[.pulse]?.packet.seconds }
    var wearEvent: Bool? { rows[.wear]?.packet.wear }
    var stepCounter: UInt16? {
        guard case let .steps(_, _, _, value, _) = rows[.steps]?.packet.compact else { return nil }
        return value
    }
    var compactRate: UInt8? {
        guard case let .pulse(_, _, rate, _, _) = rows[.pulse]?.packet.compact, rate != 0 else { return nil }
        return rate
    }

    // The older producer can clip intervals and omit them even with a rate.
    // Never infer missing beats, HRV or the standard Bluetooth HR tick scale.
    var compactFields: PulseFields? {
        guard case let .pulse(_, _, rate, values, wear) = rows[.pulse]?.packet.compact else { return nil }
        return PulseFields(values, rate: rate, eligible: wear?.code == 1)
    }

    private mutating func interrupt() {
        gaps += 1
        additional = nil
        marker = nil
        power = nil
        thermalReport = nil
        rows.removeAll()
        lastPair = nil
        latest = nil
        sourceSeconds = nil
        stepChange = nil
        reportedOnBody = nil
    }

    mutating func append(_ receipt: SensorReceipt) {
        guard receipt.valid else { rejected += 1; interrupt(); return }
        if let last {
            if receipt.recording != last.recording {
                self = Self()
            } else if receipt.id <= last.id || receipt.elapsed < last.elapsed || receipt.anchor < last.anchor {
                if receipt == last { duplicates += 1 } else { rejected += 1; interrupt() }
                return
            } else if receipt.id - last.id != 1 {
                interrupt()
            }
        }
        additional = nil
        marker = nil
        power = nil
        thermalReport = nil
        last = receipt
        guard !receipt.frame.isEmpty else { interrupt(); return }

        // Recheck the persisted bytes. Never admit a valid prefix followed by another packet or a fragment.
        var parser = StreamFrames(), packet: Packet?
        var record: AdditionalRecord?
        let bytes = receipt.frame
        for offset in stride(from: 0, to: bytes.count, by: 512) {
            let valid = parser.receive(bytes.dropFirst(offset).prefix(512)) { frame in
                guard frame.count == bytes.count, receipt.revision == "50.44.1.0" else { return }
                packet = Packet(frame, revision: receipt.revision)
                if packet == nil {
                    record = AdditionalRecord(frame)
                    if frame[8] == 49 { marker = HistoryMarker(frame) }
                    if frame[8] == 48 {
                        power = PowerReport(frame)
                        thermalReport = ThermalReport(frame)
                    }
                }
            }
            if !valid { break }
        }
        if let second = power?.seconds ?? thermalReport?.seconds, !parser.partial {
            frames += 1
            unscreened += 1
            latest = receipt.received
            sourceSeconds = second
            return
        }
        if marker != nil, !parser.partial {
            rows.removeAll()
            lastPair = nil
            stepChange = nil
            reportedOnBody = nil
            sourceSeconds = nil
            frames += 1
            latest = receipt.received
            return
        }
        if let record, !parser.partial {
            additional = record
            frames += 1
            unscreened += 1
            latest = receipt.received
            sourceSeconds = record.seconds
            return
        }
        guard let packet, !parser.partial else { rejected += 1; interrupt(); return }

        if packet.kind == .steps { stepChange = nil }
        if let prior = rows[packet.kind] {
            let before = prior.packet
            let elapsed = receipt.elapsed - prior.receipt.elapsed
            let seconds = Int(packet.seconds) - Int(before.seconds)
            let indices = Int(packet.index ?? 0) - Int(before.index ?? 0)
            let ticks = seconds * 32768 + Int(packet.phase) - Int(before.phase)
            guard ticks > 0, packet.index == nil || indices > 0 else {
                // A repeated or conflicting header cannot corroborate either copy (B170).
                if packet.kind == .motion || packet.kind == .optical, packet.index == lastPair {
                    alignedPairs -= 1
                    lastPair = nil
                }
                if receipt.frame == prior.receipt.frame {
                    duplicates += 1
                    rows[packet.kind]?.packet.screened = false
                } else {
                    rejected += 1
                    interrupt()
                }
                return
            }
            var adjacent = receipt.route == prior.receipt.route
            if packet.kind != .wear {
                adjacent = adjacent && elapsed > 0 && elapsed <= 2 &&
                    (packet.kind == .pulse ? ticks <= 49152 : seconds == 1 && indices == 1)
            }
            if packet.kind == .motion || packet.kind == .optical {
                adjacent = adjacent && packet.phase == before.phase &&
                    packet.routes == before.routes && packet.context == before.context
            }
            if packet.kind == .steps, adjacent, let previous = before.compact {
                if before.screened, let rise = packet.compact?.counterRise(after: previous), rise <= StepDay.maxRise {
                    stepChange = rise
                } else {
                    adjacent = false
                }
            }
            if !adjacent { gaps += 1 }
        }
        frames += 1
        if !packet.screened { unscreened += 1 }
        latest = receipt.received
        sourceSeconds = packet.seconds
        if let flag = packet.compact?.reportedOnBody { reportedOnBody = flag }
        rows[packet.kind] = (packet, receipt)
        if packet.kind == .motion || packet.kind == .optical,
           let other = rows[packet.kind == .motion ? .optical : .motion],
           packet.screened, other.packet.screened, other.receipt.route == receipt.route,
           receipt.elapsed - other.receipt.elapsed <= 2,
           other.packet.seconds == packet.seconds, other.packet.index == packet.index,
           other.packet.phase == packet.phase {
            alignedPairs += 1
            lastPair = packet.index
        }
    }
}

/// Experimental envelope of the band's coarse sleep state. No stage or diary inference.
struct StoredSleep: Sendable {
    let asleep: TimeInterval
    let inBed: DateInterval
    private(set) var rates = [Double]()
}

extension StoredSleep {
    init?(bySecond rows: [UInt32: StoredSummary], conflicts: Set<UInt32>, includeRates: Bool = false) {
        guard conflicts.isEmpty else { return nil }
        let sleep = rows.values.lazy.filter { $0.maverickState == .sleep }.map(\.seconds)
        guard let first = sleep.min(), first > 0, let last = sleep.max(), last < .max,
              var prior = rows[first - 1], prior.fraction < 32768, (30...220).contains(prior.pulse)
        else { return nil }
        // Require both transitions. Each observed second, including brief awakenings,
        // must follow the preceding band index and clock even across transfer boundaries.
        var seconds = 0, awake = 0
        for second in first...(last + 1) {
            guard let row = rows[second], row.follows(prior), row.fraction == prior.fraction,
                  (30...220).contains(row.pulse) else { return nil }
            // Keep awakenings inside the span, excluding the two boundary reports.
            if includeRates && second <= last { rates.append(Double(row.pulse)) }
            if row.maverickState == .sleep {
                seconds += 1
                awake = 0
            } else {
                awake += 1
                guard awake <= 15 * 60 else { return nil }
            }
            prior = row
        }
        guard seconds >= 2 * 3600 else { return nil }
        let start = Date(timeIntervalSince1970: Double(first) + Double(prior.fraction) / 32768)
        inBed = DateInterval(start: start, duration: Double(last - first + 1))
        asleep = Double(seconds)
    }
}

extension LiveDatabase {
    enum HistoryCheck: Equatable, Sendable {
        case incomplete, ambiguousEvent, differentCapture, summaryDiscontinuity
        case savedCount(Int)
        case matchedCapture(records: Int, events: Int)
    }

    struct HistoryTransfer: Identifiable, Sendable {
        let id: Int64
        let received: Date
    }

    enum LatestHistory: Sendable {
        case unfinished(Date)
        case unverified(Date)
        case saved(recording: Int64, transfer: HistoryTransfer, records: Int, period: ClosedRange<Date>?)
    }

    func latestHistory() throws -> LatestHistory? {
        guard let row = try latestHistoryMarker() else { return nil }
        var review = SensorReview()
        review.append(row)
        switch review.marker {
        case .start: return .unfinished(row.received)
        case .end:
            let saved = try historyReview(in: row.recording, endingAt: row.id)
            guard case .savedCount(let count) = saved.check else { return .unverified(row.received) }
            func date(_ summary: StoredSummary) -> Date {
                Date(timeIntervalSince1970: Double(summary.seconds) + Double(summary.fraction) / 32768)
            }
            var period: ClosedRange<Date>?
            if let first = saved.summaries.first, let last = saved.summaries.last,
               first.seconds > 0, last.seconds < .max, date(first) <= date(last) {
                period = date(first)...date(last)
            }
            return .saved(recording: row.recording, transfer: HistoryTransfer(id: row.id, received: row.received),
                          records: count, period: period)
        case nil: return .unverified(row.received)
        }
    }

    // A jump target identifies an END packet. Only historyReview can qualify its contents.
    func historyEnds(in recording: Int64) throws -> [Int64] {
        try historyTransfers(in: recording).map(\.id)
    }

    func historyTransfers(in recording: Int64) throws -> [HistoryTransfer] {
        var ends = [HistoryTransfer]()
        try forEachHistoryEndCandidate(in: recording) { row in
            var review = SensorReview()
            review.append(row)
            if case .end(let count) = review.marker, (1...4096).contains(count) { ends.append(HistoryTransfer(id: row.id, received: row.received)) }
        }
        return ends
    }

    // R230. One strictly bounded transfer. No inference from device sequence bytes,
    // no mixing routes, no acknowledgment or cursor changes.
    func checkHistory(in recording: Int64, endingAt end: Int64,
                      received: [SensorReceipt]? = nil,
                      historicalEvents: Set<Int64> = []) throws -> HistoryCheck {
        try validateHistory(in: recording, endingAt: end, received: received, historicalEvents: historicalEvents) { _, _ in }
    }

    // Keep tentative rows local until the final count, identity and clock checks pass.
    func historyReview(in recording: Int64, endingAt end: Int64) throws
        -> (check: HistoryCheck, summaries: [StoredSummary], optical: SensorReview.HistoryOptics) {
        var rows = [StoredSummary]()
        var optical = SensorReview.HistoryOptics()
        let check = try validateHistory(in: recording, endingAt: end, received: nil, historicalEvents: []) { detail, _ in
            switch detail {
            case .summary(let summary): rows.append(summary)
            case .optical(let frame): optical.add(frame)
            default: break
            }
        }
        guard case .savedCount = check else { return (check, [], .init()) }
        return (check, rows, optical)
    }

    private func validateHistory(in recording: Int64, endingAt end: Int64, received: [SensorReceipt]?,
                                 historicalEvents: Set<Int64>, onRecord: (SensorReview.Detail, Data) -> Void) throws -> HistoryCheck {
        guard end >= 3, let last = try sensors(in: recording, after: end - 1, limit: 1).first,
              last.id == end else { return .incomplete }
        var review = SensorReview()
        review.append(last)
        guard case .end(let count) = review.marker, (1...4096).contains(count),
              end > Int64(count) + 1 else { return .incomplete }
        let start = end - Int64(count) - 1
        if let received, received.count != Int(count) + 2 { return .differentCapture }
        guard historicalEvents.isEmpty || received != nil else { return .ambiguousEvent }
        var tally = HistoryReceipts()
        var previousSummary: StoredSummary?
        var summaryBreak = false
        var cursor = start - 1
        var prior: SensorReceipt?
        while cursor < end {
            let page = try sensors(in: recording, after: cursor, limit: min(512, Int(end - cursor)))
            guard !page.isEmpty else { return .incomplete }
            for row in page {
                guard row.id == cursor + 1, row.route == last.route, row.revision == last.revision,
                      row.elapsed >= (prior?.elapsed ?? 0), row.anchor >= (prior?.anchor ?? 1),
                      row.received >= (prior?.received ?? row.received) else { return .incomplete }
                if let received {
                    let expected = received[Int(row.id - start)]
                    guard expected.valid, expected.id == row.id, expected.recording == row.recording,
                          expected.received.timeIntervalSince1970 == row.received.timeIntervalSince1970,
                          expected.route == row.route, expected.revision == row.revision,
                          expected.anchor == row.anchor, expected.elapsed == row.elapsed,
                          expected.frame == row.frame else { return .differentCapture }
                }
                var parser = StreamFrames(), accepted = false
                for offset in stride(from: 0, to: row.frame.count, by: 512) {
                    guard parser.receive(row.frame.dropFirst(offset).prefix(512), consume: { f in
                        guard f.count == row.frame.count else { return }
                        if row.id == start {
                            accepted = PassiveHistory.startMetadata(f)?.firmware == SIMD4<UInt32>(50,44,1,0)
                        } else if row.id == end {
                            accepted = row == last
                        } else if f[8] == 47, let packet = SensorReview.AdditionalRecord(f) {
                            if case .summary(let summary) = packet.detail {
                                if summary.fraction >= 32768 { summaryBreak = true }
                                if let previousSummary, !summary.follows(previousSummary) ||
                                    summary.fraction != previousSummary.fraction { summaryBreak = true }
                                previousSummary = summary
                            }
                            onRecord(packet.detail, row.frame)
                            tally.receive(f, source: .unknown)
                            accepted = true
                        } else if f[8] == 48 || f[8] == 50 {
                            tally.receive(f, source: historicalEvents.contains(row.id) ? .historical : .unknown)
                            accepted = true
                        }
                    }) else { return .incomplete }
                }
                guard accepted, !parser.partial else { return .incomplete }
                prior = row
                cursor = row.id
            }
        }
        guard tally.unresolved == 0, tally.events == historicalEvents.count else { return .ambiguousEvent }
        guard tally.matches(count) else { return .incomplete }
        if summaryBreak { return .summaryDiscontinuity }
        return received == nil ? .savedCount(tally.records) : .matchedCapture(records: tally.records, events: tally.events)
    }

    // Historical events stay available for transfer verification. Never promote
    // their contents into the wear or condition display, even across page cuts.
    private func displayReceipt(_ row: SensorReceipt) throws -> SensorReceipt {
        guard row.frame.count > 8, row.frame[8] == 48,
              let prior = try precedingHistoryMarker(for: row) else { return row }
        var review = SensorReview()
        review.append(prior)
        if case .end = review.marker { return row }
        return SensorReceipt(recording: row.recording, id: row.id, anchor: row.anchor,
                             received: row.received, elapsed: row.elapsed, route: row.route,
                             revision: row.revision, frame: Data())
    }

    private func checkedSummaries(in recording: Int64, endingAt end: Int64, includeOptics: Bool = false) throws
        -> (rows: [(StoredSummary, Data)], optical: SensorReview.HistoryOptics) {
        var optical = SensorReview.HistoryOptics()
        try Task.checkCancellation()
        var rows = [(StoredSummary, Data)]()
        let check = try validateHistory(in: recording, endingAt: end, received: nil, historicalEvents: []) { detail, frame in
            if case .summary(let row) = detail { rows.append((row, frame)) }
            if includeOptics, case .optical(let packet) = detail { optical.add(packet) }
        }
        guard case .savedCount = check else { return ([], .init()) }
        return (rows, optical)
    }

    // Calendar dots indicate saved reports. Resolve conflicting copies before displaying a range.
    func storedPulseDays(before cutoff: Date, calendar: Calendar = .current) async throws -> Set<Date> {
        var ends = [(Int64, Int64)]()
        try forEachHistoryEndCandidate(in: nil) { row in
            try Task.checkCancellation()
            ends.append((row.recording, row.id))
        }
        var days = Set<Date>()
        for (recording, end) in ends {
            await Task.yield()
            for (row, _) in try checkedSummaries(in: recording, endingAt: end).rows where (30...220).contains(row.pulse) {
                let date = Date(timeIntervalSince1970: Double(row.seconds) + Double(row.fraction) / 32768)
                if date < cutoff { days.insert(calendar.startOfDay(for: date)) }
            }
        }
        return days
    }

    struct StoredPulse: Sendable {
        let windows: [RateWindow]
        let conflicts: Int

        var range: String? {
            guard let low = windows.map(\.low).min(), let high = windows.map(\.high).max() else { return nil }
            return low == high ? "\(low) bpm" : "\(low)–\(high) bpm"
        }
    }

    // Keep each transfer in its recorded order. A different copy invalidates the second everywhere.
    private func checkedTransfers(in window: DateInterval, includeOptics: Bool = false,
                                  consume: ([StoredSummary], SensorReview.HistoryOptics, Int64) -> Void) throws -> Set<UInt32> {
        var bodies = [UInt32: Data]()
        var conflicts = Set<UInt32>()
        for transfer in try sourceTransfers(in: window) {
            var rows = [StoredSummary]()
            let saved = try checkedSummaries(in: transfer.recording, endingAt: transfer.end, includeOptics: includeOptics)
            for (row, frame) in saved.rows {
                let time = Double(row.seconds) + Double(row.fraction) / 32768
                let offset = time - window.start.timeIntervalSince1970
                guard offset >= 0, offset < window.duration else { continue }
                let body = frame.dropFirst(8).dropLast(4)
                if let prior = bodies.updateValue(body, forKey: row.seconds), prior != body {
                    conflicts.insert(row.seconds)
                }
                rows.append(row)
            }
            consume(rows, saved.optical, transfer.recording)
        }
        return conflicts
    }

    struct OpticalMinute: Sendable {
        let start: Date
        let sixSlots: Bool
    }

    // R20 packet timing only. The live receiver clock cannot qualify a delayed transfer.
    func storedOpticalMinutes(in window: DateInterval) throws -> [OpticalMinute] {
        guard let start = UInt32(exactly: window.start.timeIntervalSince1970) else { return [] }
        var seen = [UInt32: SHA256.Digest]()
        var conflicts = Set<UInt32>(), minutes = [UInt32: OpticalMinute]()
        for transfer in try sourceTransfers(in: window, optical: true) {
            try Task.checkCancellation()
            var optics = SensorReview.HistoryOptics()
            var copies = [UInt32: SHA256.Digest]()
            let check = try validateHistory(in: transfer.recording, endingAt: transfer.end, received: nil,
                                            historicalEvents: []) { detail, frame in
                guard case .optical(let packet) = detail else { return }
                optics.add(packet)
                let time = Double(packet.seconds) + Double(packet.fraction) / 32768
                guard packet.seconds >= start, time < window.end.timeIntervalSince1970 else { return }
                copies[packet.seconds] = SHA256.hash(data: frame.dropFirst(8).dropLast(4))
            }
            guard case .savedCount = check, !optics.disordered else { continue }
            for (second, body) in copies {
                if let prior = seen.updateValue(body, forKey: second), prior != body {
                    conflicts.insert(second - (second - start) % 60)
                }
                guard (second - start).isMultiple(of: 60), second <= UInt32.max - 59,
                      let first = optics.headers[second], first.rate == 25,
                      (0..<60).allSatisfy({ offset in
                          let key = second + UInt32(offset)
                          guard copies[key] != nil, let header = optics.headers[key] else { return false }
                          return Int(header.index) == Int(first.index) + offset && header.phase == first.phase &&
                              !header.differs(from: first)
                      }) else { continue }
                // B220 has two driven detector pairs and one unlit pair in blocks 1, 4 and 5.
                let routes = first.routes
                let six = routes.indices.filter { routes[$0] != nil } == [0, 1, 6, 7, 8, 9] &&
                    [0, 8].allSatisfy { i in
                        guard let route = routes[i] else { return false }
                        return route.settings.drive > 0 || route.peerDrive > 0
                    } && routes[6]?.settings.drive == 0 && routes[6]?.peerDrive == 0
                minutes[second] = OpticalMinute(start: Date(timeIntervalSince1970: Double(second)), sixSlots: six)
            }
        }
        return minutes.filter { !conflicts.contains($0.key) }.values.sorted { $0.start < $1.start }
    }

    struct BeatMinute: Sendable {
        let start: Date
        let countMatches: Bool
        let timingMatches: Bool
        var consistent: Bool { countMatches && timingMatches }

        // One anchor plus 60 consecutive one-second reports, all in a single transfer.
        init?(_ rows: ArraySlice<StoredSummary>) {
            guard rows.count == 61, let first = rows.first else { return nil }
            var timing = SensorReview.StoredIntervals()
            var previous: StoredSummary?
            var difference = 0, low = 0, high = 0
            for row in rows {
                if let previous {
                    guard row.follows(previous), row.fraction == previous.fraction else { return nil }
                    difference += 60 * row.intervals.count - Int(row.pulse)
                    low = min(low, difference)
                    high = max(high, difference)
                }
                timing.add(SensorReview.PulseFields(row), row: row, adjacent: previous != nil, prior: previous)
                previous = row
            }
            guard timing.longestReports == rows.count else { return nil }
            start = Date(timeIntervalSince1970: Double(first.seconds) + Double(first.fraction) / 32768)
            // Apply the existing two-beat and two-second tolerances under the R18 millisecond hypothesis only.
            countMatches = high - low <= 120
            timingMatches = timing.residualSpan <= 2000
        }
    }

    // Separate from the strict diagnostic above. A one-second report can
    // legitimately contain no beat intervals or two in the same packet.
    private struct VariabilityMinute {
        var squared = 0, differences = 0
        var respiratoryPeak: Int?

        init?(_ rows: ArraySlice<StoredSummary>, breathing: Bool) {
            guard rows.count == 61, var prior = rows.first, prior.metricsKeyMS != nil else { return nil }
            var previousMS: Int?
            var count = 0, lowCount = 0, highCount = 0
            var elapsed = 0, lowMS = 0, highMS = 0
            // The anchor belongs to the preceding minute. Never form a difference across it.
            for row in rows.dropFirst() {
                let words = row.intervals
                guard row.follows(prior), row.fraction == prior.fraction, (30...220).contains(row.pulse),
                      words.isEmpty || (words != prior.intervals && words.count <= 2 &&
                          SensorReview.PulseFields(row).candidateBPM != nil && words.allSatisfy({ $0 <= 2000 })) else { return nil }
                prior = row
                count += 60 * words.count - Int(row.pulse)
                lowCount = min(lowCount, count)
                highCount = max(highCount, count)
                elapsed += words.reduce(0) { $0 + Int($1) } - 1000
                lowMS = min(lowMS, elapsed)
                highMS = max(highMS, elapsed)
                guard highCount - lowCount <= 120, highMS - lowMS <= 2000 else { return nil }

                guard let first = words.first else { previousMS = nil; continue }
                let ms = Int(first)
                // Pair order is unknown, but its squared difference is symmetric.
                if let other = words.count == 2 ? Int(words[1]) : previousMS {
                    let delta = ms - other
                    guard abs(delta) * 5 <= min(ms, other) else { return nil }
                    squared += delta * delta
                    differences += 1
                }
                previousMS = words.count == 1 ? ms : nil
            }
            guard differences >= 30 else { return nil }
            // A two-word packet has no established beat order. Empty seconds can
            // occur at lower rates, but the ordered intervals must still span the minute.
            if breathing, rows.dropFirst().allSatisfy({ $0.intervals.count <= 1 }) {
                let spacing = rows.dropFirst().compactMap { $0.intervals.first.map { Double($0) / 1000 } }
                guard zip(spacing, spacing.dropFirst()).allSatisfy({ abs($0 - $1) <= 0.2 * min($0, $1) }) else { return }
                respiratoryPeak = WindowCoverage.respiratoryPeak(spacing: spacing, duration: Double(60000 + elapsed) / 1000)
            }
        }
    }

    struct OxygenReport: Sendable {
        let start: Date
        let hasContext: Bool
        let opticalMatch: Bool
        var candidate: Double?
        let sleepCodes: [UInt8]
        let estimateCodes: [UInt8]

        private func median(_ values: [UInt8]) -> Double {
            let codes = values.sorted()
            return (Double(codes[(codes.count - 1) / 2]) + Double(codes[codes.count / 2])) / 2
        }

        // Retain the stricter code diagnostic separately from the experimental estimate.
        var sleepMedian: Double? { sleepCodes.count > 20 ? median(sleepCodes) : nil }

        // A window containing only the ambiguous code 98 cannot support an estimate.
        var estimatedPercent: Double? {
            guard estimateCodes.count >= 5, !sleepCodes.isEmpty else { return nil }
            return median(estimateCodes)
        }
    }

    // Exploratory R18 mapping. Average window medians so sparse and dense reports
    // each have one vote. Agreement with the vendor's app is not clinical validation.
    struct OxygenEstimate: Equatable, Sendable {
        let reports, seconds: Int
        let percent: Double

        init?(_ screened: [OxygenReport]) {
            var total = 0.0, accepted = 0, count = 0
            for report in screened {
                guard let median = report.estimatedPercent else { continue }
                total += median
                accepted += 1
                count += report.estimateCodes.count
            }
            guard accepted > 0 else { return nil }
            reports = accepted
            seconds = count
            percent = total / Double(accepted)
        }
    }

    struct OxygenComparison: Equatable, Sendable {
        let reports, seconds: Int
        let reportMean, readingMean: Double

        init?(_ screened: [OxygenReport]) {
            var sum = 0, count = 0, accepted = 0
            var medians = 0.0
            for report in screened {
                guard let median = report.sleepMedian else { continue }
                medians += median
                accepted += 1
                count += report.sleepCodes.count
                sum += report.sleepCodes.reduce(0) { $0 + Int($1) }
            }
            guard accepted > 0 else { return nil }
            reports = accepted
            seconds = count
            reportMean = medians / Double(accepted)
            readingMean = Double(sum) / Double(count)
        }
    }

    enum FiveMinuteMetric: Sendable { case heartRate, temperature }

    struct StoredAverage: Sendable {
        let start: Date
        let mean: Double
        let unchanged: Bool
        var resting = false
    }

    struct NightCoverage: Sendable, Equatable {
        let pulseMinutes, beatMinutes, opticalMinutes, oxygenReports, temperatureMinutes: Int
        var skinCelsius, restingBPM, oxygenCandidate: Double?
        var oxygenComparison: OxygenComparison?
        var oxygenEstimate: OxygenEstimate?
        var storedRMSSD, storedLowBPM: Double?
        var storedRMSSDMinutes = 0
        var experimentalBreaths: Double?
        var breathBlocks = 0
    }

    private func overnightMedian(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }

    private func skinMedian(_ blocks: [StoredAverage]) -> Double? {
        overnightMedian(blocks.filter { !$0.unchanged }.map(\.mean))
    }

    // Each earlier night gets one vote, regardless of how many blocks were received.
    func skinReference(endingOn day: Date, calendar: Calendar = .current) async throws -> SkinTemperature.Reference {
        let morning = calendar.startOfDay(for: day)
        var nights = [Double]()
        for offset in 1...7 {
            await Task.yield()
            try Task.checkCancellation()
            guard let date = calendar.date(byAdding: .day, value: -offset, to: morning),
                  let period = RateWindow.overnight(endingOn: date, calendar: calendar) else { continue }
            if let value = skinMedian(try storedAverages(.temperature, in: period)) { nights.append(value) }
        }
        return .init(count: nights.count, celsius: nights.count >= 3 ? overnightMedian(nights) : nil)
    }

    func nightCoverage(in window: DateInterval) throws -> NightCoverage {
        let summary = try overnightSummaries(in: window, selecting: .overview)
        let optical = try storedOpticalMinutes(in: window)
        let codes = summary.oxygen.compactMap(\.candidate).sorted()
        return NightCoverage(pulseMinutes: summary.pulse.count * 5, beatMinutes: summary.beats.count,
                             opticalMinutes: optical.count, oxygenReports: summary.oxygen.count,
                             temperatureMinutes: summary.temperature.count * 5,
                             skinCelsius: skinMedian(summary.temperature),
                             restingBPM: overnightMedian(summary.pulse.filter(\.resting).map(\.mean)),
                             oxygenCandidate: codes.isEmpty ? nil : codes[(codes.count - 1) / 2],
                             oxygenComparison: OxygenComparison(summary.oxygen),
                             oxygenEstimate: OxygenEstimate(summary.oxygen),
                             storedRMSSD: summary.rmssd, storedLowBPM: summary.lowBPM,
                             storedRMSSDMinutes: summary.rmssdMinutes, experimentalBreaths: summary.breathing?.rate,
                             breathBlocks: summary.breathing?.blocks ?? 0)
    }

    func storedBreathing(in window: DateInterval) throws -> (rate: Double, blocks: Int)? {
        try overnightSummaries(in: window, selecting: .breathing).breathing
    }

    func storedRecovery(in window: DateInterval) throws -> (lowBPM: Double, variability: Double)? {
        let summary = try overnightSummaries(in: window, selecting: .recovery)
        guard let low = summary.lowBPM, let ms = summary.rmssd else { return nil }
        return (low, ms)
    }

    func storedAverages(_ metric: FiveMinuteMetric, in window: DateInterval) throws -> [StoredAverage] {
        let summary = try overnightSummaries(in: window, selecting: .averages)
        return metric == .heartRate ? summary.pulse : summary.temperature
    }

    func storedStressMinutes(in window: DateInterval) throws -> [WindowCoverage.BeatMinute] {
        guard let start = UInt32(exactly: window.start.timeIntervalSince1970) else { return [] }
        var minutes = [UInt32: WindowCoverage.BeatMinute]()
        let conflicts = try checkedTransfers(in: window) { rows, _, _ in
            for i in rows.indices where (rows[i].seconds - start).isMultiple(of: 60) {
                guard i + 61 <= rows.count else { continue }
                let block = rows[i..<(i + 61)]
                guard let minute = VariabilityMinute(block, breathing: false) else { continue }
                let time = Double(rows[i].seconds) + Double(rows[i].fraction) / 32768
                let pulse = block.dropFirst().reduce(0) { $0 + Int($1.pulse) }
                minutes[rows[i].seconds] = .init(
                    time: DateInterval(start: Date(timeIntervalSince1970: time), duration: 60),
                    bpm: Double(pulse) / 60, rmssdMS: (Double(minute.squared) / Double(minute.differences)).squareRoot())
            }
        }
        return minutes.compactMap { second, minute in
            conflicts.isDisjoint(with: second...(second + 60)) ? minute : nil
        }.sorted { $0.time.start < $1.time.start }
    }

    func storedBeatMinutes(in window: DateInterval) throws -> [BeatMinute] {
        try overnightSummaries(in: window, selecting: .beats).beats
    }

    func storedOxygenReports(in window: DateInterval) throws -> [OxygenReport] {
        try overnightSummaries(in: window, selecting: .oxygen).oxygen
    }

    private enum NightSelection { case overview, averages, beats, oxygen, recovery, breathing }
    private struct NightSummaries {
        var pulse = [StoredAverage](), temperature = [StoredAverage]()
        var beats = [BeatMinute](), oxygen = [OxygenReport]()
        var lowBPM, rmssd: Double?
        var rmssdMinutes = 0
        var breathing: (rate: Double, blocks: Int)?
    }

    // Share a single R18 pass on the overview. Only oxygen detail needs optical alignment.
    private func overnightSummaries(in window: DateInterval, selecting mode: NightSelection) throws -> NightSummaries {
        guard let start = UInt32(exactly: window.start.timeIntervalSince1970) else { return .init() }
        var minutes = [UInt32: BeatMinute](), reports = [UInt32: OxygenReport]()
        var variability = [UInt32: VariabilityMinute]()
        var pulse = [UInt32: (first: StoredSummary, average: StoredAverage)](), temperature = [UInt32: StoredAverage]()
        let conflicts = try checkedTransfers(in: window, includeOptics: mode == .oxygen) { rows, optical, _ in
            if mode == .overview || mode == .beats || mode == .recovery || mode == .breathing {
                for i in rows.indices where (rows[i].seconds - start).isMultiple(of: 60) {
                    guard i + 61 <= rows.count else { continue }
                    let block = rows[i..<(i + 61)]
                    if mode == .overview || mode == .beats { minutes[rows[i].seconds] = BeatMinute(block) }
                    if mode != .beats {
                        variability[rows[i].seconds] = VariabilityMinute(block, breathing: mode != .recovery)
                    }
                }
            }
            if mode == .overview || mode == .oxygen {
                var runs = SensorReview.Window.OxygenWindows()
                for (i, row) in rows.enumerated() {
                    let completed = runs.complete
                    let supported = runs.overTwentyInContext - runs.dependentOn98
                    let covered = runs.alignment.covered
                    runs.add(row, adjacent: i > 0, optical: optical, offset: i)
                    guard runs.complete > completed else { continue }
                    let first = rows[i - 30]
                    let time = Double(first.seconds) + Double(first.fraction) / 32768
                    let context = runs.overTwentyInContext - runs.dependentOn98 > supported
                    let matched = runs.alignment.covered > covered && runs.alignment.latestOffsetTicks == 0
                    // A match must exist within one transfer, never assembled across copies.
                    let sleep = rows[(i - 30)..<i].filter { $0.maverickState == .sleep && $0.inBand82 }
                    reports[first.seconds] = OxygenReport(start: Date(timeIntervalSince1970: time),
                        hasContext: context, opticalMatch: matched || reports[first.seconds]?.opticalMatch == true,
                        candidate: runs.latestCandidate,
                        sleepCodes: sleep.compactMap(\.maverickOxygenCandidate),
                        estimateCodes: sleep.map(\.code82))
                }
            }
            if mode == .overview || mode == .averages || mode == .recovery {
                for i in rows.indices where (rows[i].seconds - start).isMultiple(of: 300) {
                    guard i + 300 <= rows.count,
                          let selection = SensorReview.StoredSelection(rows[i..<(i + 300)]) else { continue }
                    let second = rows[i].seconds
                    let date = Date(timeIntervalSince1970: Double(second))
                    if let block = selection.fiveMinute, let mean = block.meanBPM {
                        // Experimental stability screen on a single complete sleep-state block.
                        let resting = block.sleepCodeSeconds == 300 && block.activeSeconds == 0 &&
                            block.unknownActivitySeconds == 0 && block.pulseSpread <= 10
                        pulse[second] = (rows[i], StoredAverage(start: date, mean: mean, unchanged: false, resting: resting))
                    }
                    if selection.hasFullTemperatureCoverage, let mean = selection.segment.screenedSkin {
                        temperature[second] = StoredAverage(start: date, mean: mean, unchanged: selection.thermal.changes == 0)
                    }
                }
            }
        }
        for second in conflicts {
            let block = second - (second - start) % 300
            pulse.removeValue(forKey: block)
            temperature.removeValue(forKey: block)
        }
        var result = NightSummaries()
        result.pulse = pulse.values.map(\.average).sorted { $0.start < $1.start }
        result.temperature = temperature.values.sorted { $0.start < $1.start }
        result.beats = minutes.compactMap { second, minute in
            conflicts.isDisjoint(with: second...(second + 60)) ? minute : nil
        }.sorted { $0.start < $1.start }
        if !variability.isEmpty {
            var squared = 0, differences = 0
            var peaks = [Int]()
            for (second, minute) in variability where conflicts.isDisjoint(with: second...(second + 60)) {
                if let peak = minute.respiratoryPeak { peaks.append(peak) }
                result.rmssdMinutes += 1
                squared += minute.squared
                differences += minute.differences
            }
            if result.rmssdMinutes >= 5 { result.rmssd = (Double(squared) / Double(differences)).squareRoot() }
            result.breathing = WindowCoverage.breathingConsensus(peaks)
        }
        if mode == .overview || mode == .recovery {
            var quarters = [Double]()
            for (second, a) in pulse where (second - start).isMultiple(of: 900) && second <= UInt32.max - 600 {
                guard let b = pulse[second + 300], let c = pulse[second + 600],
                      a.first.fraction == b.first.fraction, b.first.fraction == c.first.fraction,
                      Int(b.first.index) - Int(a.first.index) == 300,
                      Int(c.first.index) - Int(b.first.index) == 300 else { continue }
                quarters.append((a.average.mean + b.average.mean + c.average.mean) / 3)
            }
            if quarters.count >= 8 { result.lowBPM = quarters.min() }
        }
        result.oxygen = reports.compactMap { first, report in
            // Both zero boundaries are part of the evidence for the 30 interior reports.
            conflicts.isDisjoint(with: (first - 1)...(first + 30)) ? report : nil
        }.sorted { $0.start < $1.start }
        return result
    }

    // Experimental R18 interpretation. Dates use the band clock and cadence
    // is a counter rate. Neither proves footfalls or a particular sport.
    struct StoredActivity: Sendable, Identifiable {
        let interval: DateInterval
        let averageBPM: Double
        let movement: Int
        var id: Date { interval.start }
        var cadence: Double { Double(movement) * 60 / interval.duration }
    }

    private struct ActivitySample {
        let row: StoredSummary
        let recording: Int64
        var date: Date { Date(timeIntervalSince1970: Double(row.seconds) + Double(row.fraction) / 32768) }

        func change(after prior: Self) -> Int? {
            var movement = SensorReview.StoredMovement()
            movement.add(row, after: prior.row, adjacent: row.follows(prior.row) && row.fraction == prior.row.fraction)
            return movement.change
        }
    }

    private func activitySamples(in window: DateInterval) throws -> [ActivitySample] {
        // Query whole source seconds to catch conflicting phases at either boundary.
        let start = window.start.timeIntervalSince1970.rounded(.down)
        let end = window.end.timeIntervalSince1970.rounded(.down) + 1
        let search = DateInterval(start: Date(timeIntervalSince1970: start), duration: end - start)
        var samples = [UInt32: ActivitySample]()
        let conflicts = try checkedTransfers(in: search) { rows, _, recording in
            for row in rows where row.fraction < 32768 && (30...220).contains(row.pulse) &&
                row.maverickState != .sleep && row.maverickActivityCode != nil && row.maverickIMUCounter != nil {
                let sample = ActivitySample(row: row, recording: recording)
                if window.contains(sample.date), recording < (samples[row.seconds]?.recording ?? .max) {
                    samples[row.seconds] = sample
                }
            }
        }
        for second in conflicts { samples[second] = nil }
        return samples.keys.sorted().compactMap { samples[$0] }
    }

    func storedActivities(in window: DateInterval) throws -> [StoredActivity] {
        guard window.duration <= 26 * 3600 - 2 else { return [] }
        let samples = try activitySamples(in: window)
        var results = [StoredActivity]()
        var quiet = 0, onset: Int?
        // Open only after five quiet minutes. Close retrospectively after a
        // full quiet minute. Missing seconds and counter resets discard the bout.
        for i in samples.indices.dropFirst() {
            guard let change = samples[i].change(after: samples[i - 1]) else {
                quiet = 0
                onset = nil
                continue
            }
            if change == 0 && samples[i].row.activity == 0 {
                quiet += 1
                if quiet == 60, let first = onset {
                    if let activity = Self.storedActivity(samples, from: first, to: i - quiet) {
                        results.append(activity)
                    }
                    onset = nil
                }
            } else {
                if quiet >= 300, change > 0, samples[i].row.activity != 0 { onset = i - 1 }
                quiet = 0
            }
        }
        return results
    }

    private static func storedActivity(_ samples: [ActivitySample], from start: Int, to end: Int) -> StoredActivity? {
        let duration = end - start
        guard duration >= 600 else { return nil }
        let baseline = samples[(start - 300)..<start].map { Int($0.row.pulse) }.sorted()
        guard baseline[269] - baseline[29] <= 20 else { return nil }
        let threshold = baseline[269] + 20
        var pulse = 0, movement = 0, matched = 0, missed = 0
        // At least 80% of the time needs elevated pulse and two supported
        // increases per five seconds. Never bridge a minute without agreement.
        for block in stride(from: start, to: end, by: 5) {
            var supported = 0, sum = 0
            for i in block..<min(block + 5, end) {
                guard let delta = samples[i + 1].change(after: samples[i]) else { return nil }
                if delta > 0 && samples[i + 1].row.activity != 0 { supported += 1 }
                movement += delta
                sum += Int(samples[i].row.pulse)
            }
            pulse += sum
            if block + 5 <= end {
                if sum >= threshold * 5 && supported >= 2 {
                    matched += 5
                    missed = 0
                } else {
                    missed += 5
                    if missed >= 60 { return nil }
                }
            }
        }
        guard matched * 5 >= duration * 4 else { return nil }
        return StoredActivity(interval: DateInterval(start: samples[start].date, end: samples[end].date),
                              averageBPM: Double(pulse) / Double(duration), movement: movement)
    }

    // Re-read the full selected interval, including the closing sample. A
    // suggestion may have become stale after another transfer was saved.
    func storedWorkout(in interval: DateInterval, zones: HeartZones?) throws -> RunRecord? {
        guard interval.end <= .now, (1...25 * 3600).contains(interval.duration) else { return nil }
        // Edited times may fall between reports. Clip the weighting at each
        // edge only when the adjacent reports bracket that time.
        let padded = DateInterval(start: interval.start.addingTimeInterval(-1), duration: interval.duration + 2)
        let samples = try activitySamples(in: padded)
        guard let first = samples.lastIndex(where: { $0.date <= interval.start }),
              let last = samples.firstIndex(where: { $0.date >= interval.end }),
              samples[last].date <= .now else { return nil }
        var effort = RunEffort(zones: zones.flatMap { $0.effective <= interval.start ? $0 : nil })
        var seen = Set<Int64>(), sources = [Int64]()
        for i in first...last {
            let sample = samples[i]
            guard i == first || sample.change(after: samples[i - 1]) != nil else { return nil }
            if seen.insert(sample.recording).inserted { sources.append(sample.recording) }
            let elapsed = min(interval.duration, max(0, sample.date.timeIntervalSince(interval.start)))
            let pulse = sample.date > interval.end ? samples[i - 1].row.pulse : sample.row.pulse
            effort.receive(bpm: Int(pulse), elapsed: elapsed, startsSegment: i == first)
        }
        guard effort.tracked == interval.duration else { return nil }
        var run = RunRecord(start: interval.start, end: interval.end, seconds: interval.duration,
                            source: .recording, effort: effort, recordingIDs: sources)
        run.storedBand = true
        guard run.valid else { throw RunError.inconsistent }
        return run
    }

    func storedSleep(in interval: DateInterval, includeRates: Bool = false) throws -> StoredSleep? {
        var bySecond = [UInt32: StoredSummary]()
        let conflicts = try checkedTransfers(in: interval) { rows, _, _ in
            for row in rows { bySecond[row.seconds] = row }
        }
        return StoredSleep(bySecond: bySecond, conflicts: conflicts, includeRates: includeRates)
    }

    func stageInput(in interval: DateInterval) throws -> (window: DateInterval, rates: [Double])? {
        guard let night = try storedSleep(in: interval, includeRates: true) else { return nil }
        return (night.inBed, night.rates)
    }

    /// Load and zones only. Live recording and overnight beat coverage stay independent.
    func dailyCoverage(in window: DateInterval, zones: HeartZones? = nil, reviewRises: Bool = false,
                       maximum: Int? = nil) throws -> WindowCoverage.Summary? {
        guard window.duration <= 25 * 3600 else { return nil }
        // The sample exactly at midnight can close the preceding second.
        let search = DateInterval(start: window.start, end: window.end.addingTimeInterval(1))
        var rows = [UInt32: StoredSummary]()
        let conflicts = try checkedTransfers(in: search) { batch, _, _ in
            for row in batch { rows[row.seconds] = row }
        }
        for second in conflicts { rows[second] = nil }
        var pairs = [WindowCoverage.StoredPair]()
        for key in rows.keys.sorted() {
            guard key < .max, let a = rows[key], let b = rows[key + 1],
                  b.follows(a), a.fraction == b.fraction else { continue }
            let start = Date(timeIntervalSince1970: Double(key) + Double(a.fraction) / 32768)
            pairs.append(.init(start: start, bpm: Int(a.pulse), nextBPM: Int(b.pulse)))
        }
        return try windowCoverage(in: window, zones: zones, includeIntervals: false,
                                  reviewRises: reviewRises, maximum: maximum, storedPairs: pairs)
    }

    func storedTrend(in period: DateInterval, through now: Date, calendar: Calendar = .current)
        async throws -> (trend: RateTrend, conflicts: Int) {
        guard let today = calendar.dateInterval(of: .day, for: now),
              period.start <= now, period.end <= today.end,
              period.start == calendar.startOfDay(for: period.start),
              period.end == calendar.startOfDay(for: period.end),
              let count = calendar.dateComponents([.day], from: period.start, to: period.end).day,
              (1...RateTrend.maximumDays).contains(count) else { throw Failure.storage }
        let cutoff = min(now, period.end)
        // Avoid decoding the entire archive when Health needs only the past week.
        let candidates = count > 7 ? try await storedPulseDays(before: cutoff, calendar: calendar) : nil
        var days = [RateWindow](), quarters = [RateWindow]()
        var conflicts = 0
        var date = period.start
        while date < cutoff {
            try Task.checkCancellation()
            guard let day = calendar.dateInterval(of: .day, for: date), day.end > date else { throw Failure.storage }
            defer { date = day.end }
            if let candidates, !candidates.contains(date) { continue }
            await Task.yield()
            let saved = try storedPulse(in: DateInterval(start: date, end: min(day.end, cutoff)))
            conflicts += saved.conflicts
            if day == period { quarters = saved.windows }
            if let low = saved.windows.map(\.low).min(), let high = saved.windows.map(\.high).max() {
                days.append(RateWindow(start: date, low: low, high: high,
                                       count: saved.windows.reduce(0) { $0 + $1.count }))
            }
        }
        return (RateTrend(period: period, days: days, dayCount: count, quarters: quarters), conflicts)
    }

    func recordingStreak(through cutoff: Date, calendar: Calendar = .current) async throws -> RecordingStreak {
        try await RecordingStreak.read(from: self, through: cutoff, calendar: calendar) { interval in
            // Calendar dots can include disputed copies. Count only usable pulse readings.
            try await !self.storedPulse(in: interval).windows.isEmpty
        }
    }

    // Keep one clock per chart. Coverage can still fill phone gaps with complete band pairs.
    func chartRates(in window: DateInterval, allowHistory: Bool) throws
        -> (windows: [RateWindow], bandOnly: Bool, conflicts: Int) {
        let phone = try dailyRates(in: window)
        guard allowHistory, phone.isEmpty else { return (phone, false, 0) }
        let saved = try storedPulse(in: window)
        return (saved.windows, true, saved.conflicts)
    }

    func storedPulse(in window: DateInterval) throws -> StoredPulse {
        var readings = [UInt32: (slot: Int, bpm: Int)]()
        let conflicts = try checkedTransfers(in: window) { rows, _, _ in
            for row in rows where (30...220).contains(row.pulse) {
                let offset = Double(row.seconds) + Double(row.fraction) / 32768 - window.start.timeIntervalSince1970
                readings[row.seconds] = (Int(offset / RateWindow.quarterHour), Int(row.pulse))
            }
        }
        var bins = [Int: (low: Int, high: Int, count: Int)]()
        for (second, reading) in readings where !conflicts.contains(second) {
            let (slot, bpm) = reading
            let old = bins[slot] ?? (bpm, bpm, 0)
            bins[slot] = (min(old.0, bpm), max(old.1, bpm), old.2 + 1)
        }
        let windows = bins.map { slot, bin in
            RateWindow(start: window.start.addingTimeInterval(Double(slot) * RateWindow.quarterHour),
                       low: bin.low, high: bin.high, count: bin.count)
        }.sorted { $0.start < $1.start }
        return StoredPulse(windows: windows, conflicts: conflicts.count)
    }

    struct StepHour: Sendable {
        var outsideWorkout = 0
        let start: Date
        var change: Int?
        var seconds = 0
        var storedChange: Int?
        var storedSeconds = 0
        var overlapSeconds = 0
    }

    struct StepTotals: Sendable {
        let live, stored: Int?
        let liveSeconds, storedSeconds, overlapSeconds: Int

        init(hours: [StepHour]) {
            liveSeconds = hours.reduce(0) { $0 + $1.seconds }
            storedSeconds = hours.reduce(0) { $0 + $1.storedSeconds }
            overlapSeconds = hours.reduce(0) { $0 + $1.overlapSeconds }
            live = liveSeconds > 0 ? hours.compactMap(\.change).reduce(0, +) : nil
            stored = storedSeconds > 0 ? hours.compactMap(\.storedChange).reduce(0, +) : nil
        }
    }

    // A second is counted once per source. A conflicting endpoint invalidates both neighbors.
    private struct CounterSeries {
        var bodies = [UInt32: (body: Data, phase: UInt16)]()
        var conflicts = Set<UInt32>()
        var changes = [UInt32: Int]()

        mutating func add(second: UInt32, phase: UInt16, frame: Data, rise: Int?) {
            let body = frame.dropFirst(8).dropLast(4)
            if let seen = bodies[second], seen.body != body { conflicts.insert(second) }
            bodies[second] = (body, phase)
            if let rise, (0...StepDay.maxRise).contains(rise) { changes[second] = rise }
        }

        func valid(_ second: UInt32) -> Bool {
            // A full band second needs matching fractional timestamps on both ends.
            guard second > 0, let phase = bodies[second]?.phase, bodies[second - 1]?.phase == phase else { return false }
            return !conflicts.contains(second) && !conflicts.contains(second - 1)
        }
    }

    func stepHours(on date: Date, through now: Date, calendar: Calendar = .current,
                   excluding workouts: [DateInterval] = []) throws -> [StepHour] {
        guard let day = calendar.dateInterval(of: .day, for: date), day.start < now else { return [] }
        let window = DateInterval(start: day.start, end: min(now, day.end))
        var hours = (0..<Int(ceil(window.duration / 3600))).map {
            StepHour(start: day.start.addingTimeInterval(Double($0) * 3600))
        }
        var live = CounterSeries(), stored = CounterSeries()
        var prior: (receipt: SensorReceipt, sample: CompactReport)?
        // An on-time closing anchor may arrive just after midnight.
        let latest = window.end.addingTimeInterval(2).timeIntervalSinceReferenceDate.nextUp
        let receipts = DateInterval(start: window.start.addingTimeInterval(-2),
                                    end: min(now, Date(timeIntervalSinceReferenceDate: latest)))
        try forEachSensor(in: receipts, stepsOnly: true) { row, _, _ in
            try Task.checkCancellation()
            var packet = SensorReview()
            packet.append(row)
            guard let sample = packet.liveStep, let second = packet.stepSeconds,
                  let ticks = sample.sourceTicks32768 else { prior = nil; return }
            let source = Date(timeIntervalSince1970: Double(ticks) / 32768)
            guard source >= day.start, source <= window.end, abs(row.received.timeIntervalSince(source)) <= 2 else {
                prior = nil
                return
            }
            var change: Int?
            if let prior {
                let old = prior.receipt
                if row.recording == old.recording, row.id - old.id == 1, row.route == old.route,
                   row.revision == old.revision, row.anchor >= old.anchor, row.received >= old.received,
                   row.received.timeIntervalSince(old.received) <= 2, row.elapsed > old.elapsed, row.elapsed - old.elapsed <= 2 {
                    change = sample.counterRise(after: prior.sample)
                }
            }
            live.add(second: second, phase: UInt16(ticks % 32768), frame: row.frame, rise: change)
            prior = (row, sample)
        }
        for transfer in try sourceTransfers(in: window) {
            let rows = try checkedSummaries(in: transfer.recording, endingAt: transfer.end).rows
            var previous: StoredSummary?
            for (row, frame) in rows {
                let time = Double(row.seconds) + Double(row.fraction) / 32768
                guard time >= window.start.timeIntervalSince1970, time <= window.end.timeIntervalSince1970 else { continue }
                var movement = SensorReview.StoredMovement()
                if let previous { movement.add(row, after: previous, adjacent: row.follows(previous)) }
                stored.add(second: row.seconds, phase: row.fraction, frame: frame, rise: previous == nil ? nil : movement.change)
                previous = row
            }
        }
        // Use the beginning of each covered second, including the interval ending on the hour.
        func hour(_ second: UInt32) -> Int { Int(Double(second) - day.start.timeIntervalSince1970 - 1) / 3600 }
        for (second, rise) in live.changes where live.valid(second) {
            let i = hour(second)
            // A counter delta covers the second ending at this band timestamp.
            // Exclude even partial overlap while preserving the full steps display.
            if rise > 0, let phase = live.bodies[second]?.phase {
                let end = Date(timeIntervalSince1970: Double(second) + Double(phase) / 32768)
                if !workouts.contains(where: { $0.start < end && $0.end > end.addingTimeInterval(-1) }) {
                    hours[i].outsideWorkout += rise
                }
            }
            hours[i].change = (hours[i].change ?? 0) + rise
            hours[i].seconds += 1
        }
        for (second, rise) in stored.changes where stored.valid(second) {
            let i = hour(second)
            hours[i].storedChange = (hours[i].storedChange ?? 0) + rise
            hours[i].storedSeconds += 1
            if live.changes[second] != nil, live.valid(second),
               live.bodies[second]?.phase == stored.bodies[second]?.phase,
               live.bodies[second - 1]?.phase == stored.bodies[second - 1]?.phase {
                hours[i].overlapSeconds += 1
            }
        }
        return hours
    }

    func sensorWindow(in interval: DateInterval, checking spans: [WindowCoverage.BeatSpan] = []) throws -> SensorReview.Window {
        var window = SensorReview.Window()
        window.checkClocks(spans)
        var replay = SensorReview.StoredReplay()
        try forEachReplayCandidate(in: interval) { replay.inspect($0) }
        try forEachSensor(in: interval) { sensor, prior, next in
            window.append(try displayReceipt(sensor), heart: prior, following: next,
                          interval: interval, collisions: replay.collisions)
        }
        for span in window.finish() {
            try addQuietIntervals(recording: span.recording, anchors: span.first...span.last,
                                  elapsed: span.start...span.end, in: interval, to: &window.quietIntervals)
        }
        return window
    }

    // Decode a bounded page off the main actor. A new page starts a new comparison window.
    func sensorReplay(in recording: Int64, after ordinal: Int64, limit: Int) throws -> [SensorReview] {
        var review = SensorReview()
        return try sensors(in: recording, after: ordinal, limit: limit).map { row in
            review.append(try displayReceipt(row))
            return review
        }
    }
}
