import Foundation
import zlib

// Temporary live delivery only. Steps use a separate 50.44 trial and wire format.
enum StreamKind: UInt8, CaseIterable {
    case motion = 106, optical = 108, steps = 160, pulse = 3, ecg = 139

    // B115. Keep the original marker format for B12. Tag 50.44 recovery locally.
    static func marker(_ streams: Set<Self>, updated: Bool) -> Data {
        Data((updated ? [44] : []) + streams.map(\.rawValue).sorted())
    }

    static func pending(_ data: Data, updated: Bool) -> Set<Self>? {
        let codes = data.dropFirst(updated ? 1 : 0)
        guard (!updated || data.first == 44), (1...2).contains(codes.count) else { return nil }
        let streams = Set(codes.compactMap(Self.init(rawValue:)))
        if !streams.isDisjoint(with: [.steps, .pulse, .ecg]) && (!updated || codes.count != 1) { return nil }
        return streams.count == codes.count ? streams : nil
    }

    // Recognize the envelope before parsing so a malformed packet still triggers cleanup.
    func matchesReport(_ frame: ArraySlice<UInt8>) -> Bool {
        guard frame.startIndex == 0, frame.count >= 10 else { return false }
        switch self {
        case .ecg: return frame[8] == 43 && frame[9] == 17
        case .pulse: return frame[8] == 40
        case .steps: return frame[8] == 41
        case .optical: return frame[8] == 43 && frame[9] == 20
        case .motion: return frame[8] == 43 && frame[9] == 21
        }
    }

    func request(on: Bool, sequence: UInt8) -> Data {
        Self.packet(command: rawValue, argument: on ? 1 : 0, sequence: sequence)
    }

    static func packet(command: UInt8, argument: UInt8, sequence: UInt8) -> Data {
        let compact = command == Self.steps.rawValue || command == Self.pulse.rawValue
        let header: [UInt8] = compact ? [170, 1, 8, 0, 0, 1, 230, 113] : [170, 1, 12, 0, 0, 1, 231, 65]
        let payload: [UInt8] = compact ? [argument] : [1, argument, 0, 0, 0]
        let body = [35, sequence, command] + payload
        let checksum = body.withUnsafeBufferPointer { UInt32(truncatingIfNeeded: crc32(0, $0.baseAddress, UInt32($0.count))) }
        return Data(header + body + withUnsafeBytes(of: checksum.littleEndian, Array.init))
    }
}

struct StreamReply {
    let command: UInt8
    let sequence: UInt8
    var written = false
    private(set) var result: UInt8?
    private(set) var invalid = false

    mutating func receive(_ frame: ArraySlice<UInt8>) {
        guard frame.startIndex == 0, frame.count >= 20, frame.count.isMultiple(of: 4),
              frame[8] == 36, frame[10] == command, frame[11] == sequence,
              result == nil, frame[12] <= 3 else { invalid = true; return }
        if frame[12] != 2 { result = frame[12] }
    }

    var accepted: Bool { written && !invalid && result == 1 }

    // B98. After a missing transport callback a later callback on the same handle is
    // ambiguous. Still attempt cleanup, but never claim success on that connection.
    func outcome(linkIntact: Bool, deliveryDuringStart: Bool = false) -> Outcome {
        guard linkIntact, written, !invalid else { return .uncertain }
        if accepted { return .accepted }
        if deliveryDuringStart { return .uncertain }
        return result == 0 || result == 3 ? .refused : .uncertain
    }
}

// One deframer per characteristic. Reuse Track A's length, direction and two CRC checks.
// No complete frame is retained. B17 keeps decoded columns in bounded RAM until release.
struct StreamFrames {
    private var buffer: [UInt8] = []
    var partial: Bool { !buffer.isEmpty }
    mutating func receive(_ fragment: Data, consume: (ArraySlice<UInt8>) -> Void) -> Bool {
        guard (1...512).contains(fragment.count) else { buffer.removeAll(); return false }
        buffer.append(contentsOf: fragment)
        while buffer.count >= 8 {
            let length = 8 + Int(buffer[2]) + 256 * Int(buffer[3])
            guard buffer[0] == 170, buffer[1] == 1, (16...8192).contains(length),
                  length.isMultiple(of: 4) else { buffer.removeAll(); return false }
            guard buffer.count >= length else { break }
            var check = NotificationAudit()
            for start in stride(from: 0, to: length, by: 512) {
                check.receive(Data(buffer[start..<min(start + 512, length)]))
            }
            guard check.inbound == 1, check.rejected == 0, !check.partial else {
                buffer.removeAll()
                return false
            }
            consume(buffer.prefix(length))
            buffer.removeFirst(length)
        }
        return true
    }
}

// B206. Legacy garment codes label the device report. They cannot establish fit or laterality.
enum ReportedSite: UInt8 {
    case unknown = 0, wrist, bicep, calf, sideTorso, glute, ankle = 7
    case inconclusive = 128, unknownGarment = 160
}

// B49–50. Receive only, after StreamFrames. Neither shape is a stored R18 or a 2A37 notification.
enum CompactReport: Equatable {
    struct Wear: Equatable {
        let code: UInt8
        let site: ReportedSite?
    }
    case pulse(seconds: UInt32, auxiliary: UInt16, rate: UInt8, intervals: [UInt16], wear: Wear?)
    case steps(index: UInt32, seconds: UInt32, auxiliary: UInt16, counter: UInt16, status: UInt8)

    init?(_ frame: ArraySlice<UInt8>) {
        guard frame.startIndex == 0, frame.count >= 28 else { return nil }
        func word(_ i: Int) -> UInt16 { UInt16(frame[i]) | UInt16(frame[i + 1]) << 8 }
        func wide(_ i: Int) -> UInt32 { UInt32(word(i)) | UInt32(word(i + 2)) << 16 }
        switch (frame[8], frame[9], frame.count) {
        case (40, 2, 32), (40, 0, 28):
            let count = Int(frame[17]), seconds = wide(10)
            let end = min(26, frame.count - 4)
            guard seconds != 0, seconds != .max, 18 + 2 * count <= end,
                  frame[(18 + 2 * count)..<end].allSatisfy({ $0 == 0 }) else { return nil }
            self = .pulse(seconds: seconds, auxiliary: word(14), rate: frame[16],
                          intervals: (0..<count).map { word(18 + 2 * $0) },
                          wear: frame.count == 32 ? Wear(code: frame[26], site: ReportedSite(rawValue: frame[27])) : nil)
        case (41, 1, 36):
            let seconds = wide(14)
            guard seconds != 0, seconds != .max, frame[23..<32].allSatisfy({ $0 == 0 }) else { return nil }
            self = .steps(index: wide(10), seconds: seconds, auxiliary: word(18), counter: word(20), status: frame[22])
        default: return nil
        }
    }

    // B201. Android legacy C40 rev 2 and C41. This clock does not set RR units.
    var sourceTicks32768: UInt64? {
        let second: UInt32, fraction: UInt16
        switch self {
        case let .pulse(t, f, _, _, .some), let .steps(_, t, f, _, _): (second, fraction) = (t, f)
        case .pulse: return nil
        }
        guard second > 0, second < .max, fraction < 32768 else { return nil }
        return UInt64(second) * 32768 + UInt64(fraction)
    }

    var reportedOnBody: Bool? {
        switch self {
        case let .pulse(_, _, _, _, wear): return wear.map { $0.code != 0 }
        case let .steps(_, _, _, _, code): return code != 0
        }
    }

    func counterRise(after prior: Self) -> Int? {
        guard case let .steps(i, t, _, value, 1) = self,
              case let .steps(j, s, _, previous, 1) = prior,
              sourceTicks32768 != nil, prior.sourceTicks32768 != nil,
              Int(i) - Int(j) == 1, Int(t) - Int(s) == 1, value >= previous else { return nil }
        return Int(value) - Int(previous)
    }
}

// B117. Track a single type 41 delivery, separately from R18 and motion.
// A reset or missing second invalidates the whole comparison, including its total.
struct StepWindow {
    private var prior: CompactReport?
    private var channel: Int?
    private var firstMS = 0, lastMS = 0, changeMS: Int?
    private var rise = 0, lastChangeReport = 1
    struct Minute {
        private(set) var rise = 0, screened = 0
        mutating func add(_ delta: Int) {
            rise += delta
            if delta <= StepDay.maxRise { screened += delta }
        }
    }
    private var firstMinute = Minute(), armMinute = Minute(), recoveryChanged = false
    private(set) var tailBurst = false
    private(set) var auxiliaryChanged = false, firstRiseGrouped = false
    private var firstWall: Double?
    private(set) var timed = 0, nearClock = 0, wallBreaks = 0
    private var minLag = Double.infinity, maxLag = -Double.infinity
    private(set) var reports = 0, maxGapMS = 0, largestRise = 0
    private(set) var invalid = 0, channelChanges = 0, indexBreaks = 0, timeBreaks = 0, decreases = 0
    private(set) var late = 0, nonadvancing = 0
    var sourceBreaks: Int { invalid + channelChanges + indexBreaks + timeBreaks + decreases }
    var breaks: Int { sourceBreaks + late + nonadvancing }

    mutating func receive(_ frame: ArraySlice<UInt8>, elapsed: Int, channel: Int, wall: Double? = nil) {
        reports += 1
        guard let sample = CompactReport(frame), sample.sourceTicks32768 != nil,
              case let .steps(index, second, auxiliary, count, 1) = sample else {
            invalid += 1
            prior = nil
            return
        }
        if let previous = self.channel, previous != channel { channelChanges += 1 }
        self.channel = channel
        if let wall, wall.isFinite {
            let lag = wall - Double(second)
            timed += 1
            if abs(lag) <= 2 { nearClock += 1 }
            minLag = min(minLag, lag)
            maxLag = max(maxLag, lag)
            if let firstWall {
                if abs((wall - firstWall) * 1000 - Double(elapsed - firstMS)) > 100 { wallBreaks += 1 }
            } else { firstWall = wall }
        }
        defer { prior = sample; lastMS = elapsed }
        guard let prior, case let .steps(i, t, previousAuxiliary, value, _) = prior else { firstMS = elapsed; return }
        let gap = elapsed - lastMS
        maxGapMS = max(maxGapMS, gap)
        if gap > 2000 { late += 1 }
        if gap <= 0 { nonadvancing += 1 }
        guard let delta = sample.counterRise(after: prior) else {
            if Int(index) - Int(i) != 1 { indexBreaks += 1 }
            if Int(second) - Int(t) != 1 { timeBreaks += 1 }
            if count < value { decreases += 1 }
            return
        }
        if auxiliary != previousAuxiliary { auxiliaryChanged = true }
        if delta > 0 {
            if changeMS == nil { firstRiseGrouped = delta > 1 }
            changeMS = elapsed
            lastChangeReport = reports
        }
        rise += delta
        if reports > 61 && delta > StepDay.maxRise { tailBurst = true }
        // Each delta ends at this source second. Leave 20 s for each chat cue.
        switch reports - 1 {
        case 1...60: firstMinute.add(delta)
        case 81...140: armMinute.add(delta)
        case 161...180: if delta > 0 { recoveryChanged = true }
        default: break
        }
        largestRise = max(largestRise, delta)
    }

    var spanMS: Int { lastMS - firstMS }
    var stableTailMS: Int { lastMS - (changeMS ?? firstMS) }
    var sourceSpan: Int? { reports >= 2 && sourceBreaks == 0 ? reports - 1 : nil }
    var clockAligned: Bool { sourceSpan != nil && nearClock == reports && wallBreaks == 0 }
    var lagRangeMS: [Int] {
        guard timed == reports, timed > 0, minLag >= -10, maxLag <= 10 else { return [] }
        return [minLag, maxLag].map { Int(($0 * 1000).rounded()) }
    }
    var controlMinute: Minute? {
        reports >= 61 && breaks == 0 && clockAligned ? firstMinute : nil
    }
    var gestureControl: (minute: Minute, recoveryChanged: Bool)? {
        reports >= 181 && controlMinute != nil ? (armMinute, recoveryChanged) : nil
    }
    // Diagnostic only. A complete source timeline can still fail live delivery.
    var settledChange: Int? {
        guard let sourceSpan, sourceSpan >= 60, reports - lastChangeReport >= 10 else { return nil }
        return rise
    }

    func continuous(through ms: Int) -> Bool {
        reports >= 2 && breaks == 0 && (0...2000).contains(firstMS) &&
            (0...2000).contains(ms - lastMS) && abs(spanMS - 1000 * (reports - 1)) <= 1000
    }

    func change(through ms: Int) -> Int? { continuous(through: ms) ? rise : nil }

    // B128. Descriptive bands for the visible 40-footfall experiment only.
    static func fortyBand(_ change: Int) -> String {
        for center in [20, 30, 40] where (center - 2...center + 2).contains(change) {
            return "near \(center)"
        }
        return "outside"
    }
}

// B119. Only type 41 from one selected band. Split runs at each connection,
// characteristic or clock change. A pair covers [earlier second, later second).
struct StepDay {
    static let maxRise = 4 // Provisional B97 screen. Larger jumps leave gaps.
    let observedChange: Int?
    let coveredSeconds: Int
    let missingSeconds: Int
    var completeChange: Int? { missingSeconds == 0 ? observedChange : nil }

    init?(containing date: Date, calendar: Calendar, runs: [[CompactReport]]) {
        guard let day = calendar.dateInterval(of: .day, for: date),
              let start = UInt32(exactly: day.start.timeIntervalSince1970),
              let end = UInt32(exactly: day.end.timeIntervalSince1970),
              start > 0, start < end, end < .max else { return nil }
        var samples = [UInt32: CompactReport](), conflicts = Set<UInt32>()
        var changes = [UInt32: Int]()
        for run in runs {
            var previous: CompactReport?
            for sample in run {
                defer { previous = sample }
                guard case let .steps(_, t, _, _, _) = sample, (start...end).contains(t) else { continue }
                if let seen = samples[t], seen != sample { conflicts.insert(t) }
                samples[t] = sample
                guard t > start, let previous, let rise = sample.counterRise(after: previous),
                      rise <= Self.maxRise else { continue }
                changes[t] = rise
            }
        }
        // Conflicting copies make both adjacent changes ambiguous, regardless of input order.
        for t in conflicts {
            changes[t] = nil
            changes[t + 1] = nil
        }
        coveredSeconds = changes.count
        missingSeconds = Int(end - start) - coveredSeconds
        observedChange = changes.isEmpty ? nil : changes.values.reduce(0, +)
    }
}

// B15. Post-integrity only. C28 describes historical fields on another revision.
// Test that layout on live traffic without relabeling a record as history.
enum LiveCodes {
    struct Block {
        struct Settings: Equatable {
            let drive: UInt16
            let range: UInt32
            let offset: Int16
            let routeBit: UInt8
            var configuration: UInt8 = 0
        }
        struct Slot {
            let source, detector: UInt8
            let settings: Settings
            let samples: [Int32]
        }
        let a, b: Slot
    }
    case optical([Block], fraction: UInt16)
    case motion([SIMD3<Int16>], [SIMD3<Int16>], fraction: UInt16)

    static func decode(_ frame: ArraySlice<UInt8>) -> Self? {
        guard frame.startIndex == 0, frame.count >= 16, frame[8] == 43 else { return nil }
        if frame[9] == 20 {
            guard let optical = OpticalFrame(frame), optical.transport == .live else { return nil }
            return .optical(optical.blocks, fraction: optical.fraction)
        }
        guard case let .motion(accel, gyro) = CandidateRecord.decode(frame) else { return nil }
        return .motion(accel, gyro, fraction: UInt16(frame[19]) | UInt16(frame[20]) << 8)
    }
}

// B102. After StreamFrames only. Retain transport even when every selector is identical.
struct OpticalFrame {
    enum Transport: UInt8 { case live = 43, stored = 47 }
    let transport: Transport
    let index, seconds: UInt32
    let fraction: UInt16
    let rateCode: UInt16
    let context: [UInt8]
    let blocks: [LiveCodes.Block]

    // Maverick 50.41.1.0 configuration, independent of observed sample timing.
    var maverickRateHz: Int? {
        switch (rateCode, context[0]) {
        case (25, 0x80): return 25
        case (50, 0): return 50
        default: return nil
        }
    }

    // 50.41 writer input groups, in wire-block order. These are not LED selectors.
    var inputs: [Int] { [1, 2, 3, blocks[3].a.settings.routeBit == 1 ? 6 : 4, 5] }

    var ambientCandidate: Bool {
        let fourth = blocks[3]
        return maverickRateHz != nil && fourth.a.settings.configuration == 0 &&
            fourth.a.settings.routeBit == 1 && !fourth.a.samples.isEmpty &&
            fourth.a.settings.drive == 0 && fourth.b.settings.drive == 0
    }

    init?(_ frame: ArraySlice<UInt8>) {
        guard frame.startIndex == 0, frame.count == 2140, frame[9] == 20,
              let kind = Transport(rawValue: frame[8]) else { return nil }
        let stored: [CandidateRecord.OpticalBlock]?
        switch CandidateRecord.decode(frame) {
        case .liveR20Shape: stored = nil
        case let .opticalBlocks(parsed): stored = parsed
        default: return nil
        }
        func word(_ i: Int) -> UInt16 { UInt16(frame[i]) | UInt16(frame[i + 1]) << 8 }
        func wide(_ i: Int) -> UInt32 { UInt32(word(i)) | UInt32(word(i + 2)) << 16 }
        transport = kind
        index = wide(11)
        seconds = wide(15)
        fraction = word(19)
        rateCode = word(23)
        // Bit zero is compared on block four. Preserve the other unqualified header fields.
        context = [frame[10] & 0xfe] + frame[21...24] + CandidateRecord.OpticalBlock.offsets.map { frame[$0 - 1] }
        blocks = CandidateRecord.OpticalBlock.offsets.enumerated().map { i, base in
            func slot(_ column: Int, _ source: Int, _ detector: Int, _ values: [Int32]?) -> LiveCodes.Block.Slot {
                let settings = LiveCodes.Block.Settings(
                    drive: word(base + source + 1), range: wide(base + detector + 1),
                    offset: Int16(bitPattern: word(base + detector + 5)),
                    routeBit: i == 3 ? frame[10] & 1 : 0,
                    configuration: stored?[i].configuration ?? frame[base - 1])
                let samples = values ?? (0..<Int(frame[base])).map { Int32(bitPattern: wide(base + column + 4 * $0)) }
                return .init(source: frame[base + source], detector: frame[base + detector],
                             settings: settings, samples: samples)
            }
            return .init(a: slot(21, 1, 7, stored?[i].a.samples), b: slot(221, 4, 14, stored?[i].b.samples))
        }
    }

    // Count intermittent activity in blocks 2 and 3 separately from the fixed-gain
    // waveform checks below. Neither the selector order nor a wavelength is inferred.
    struct PairActivity: Sendable {
        private struct Counts {
            var screened = 0, longest = 0, bounded = 0, longestBounded = 0
        }
        private var completed = Counts(), current = Counts()
        private var prior: (transport: Transport, channel: UInt8, index: UInt32, second: UInt32,
                            phase: UInt16, rate: Int?, off: Bool, path: [UInt8]?)?
        private var run = 0, startedAfterOff = false, disordered = false
        private(set) var pairedFrames = 0
        var screenedFrames: Int { completed.screened + current.screened }
        var longestRun: Int { max(completed.longest, current.longest) }
        var boundedRuns: Int { completed.bounded + current.bounded }
        var longestBoundedRun: Int { max(completed.longestBounded, current.longestBounded) }

        mutating func interrupt() {
            completed = Counts(screened: screenedFrames, longest: longestRun,
                               bounded: boundedRuns, longestBounded: longestBoundedRun)
            current = Counts()
            prior = nil
            run = 0
            startedAfterOff = false
            disordered = false
        }

        mutating func add(_ frame: OpticalFrame, channel: UInt8) {
            let pair = Array(frame.blocks[1...2])
            if pair.allSatisfy({ !$0.a.samples.isEmpty }) { pairedFrames += 1 }
            if let prior, prior.transport != frame.transport || prior.channel != channel { interrupt() }
            if let prior, frame.index <= prior.index || frame.seconds <= prior.second {
                // A reordered copy may contradict a previously complete run in this segment.
                disordered = true
                current = Counts()
            }
            guard !disordered else { return }
            let rate = frame.maverickRateHz
            let valid = rate != nil && frame.seconds > 0 && frame.seconds < .max && SensorStudy.gridPhase(frame.fraction)
            let contiguous = valid && prior.map {
                frame.index - $0.index == 1 && frame.seconds - $0.second == 1 &&
                frame.fraction == $0.phase && rate == $0.rate
            } == true
            // An empty packet or a single populated member cannot bracket a burst.
            let off = valid && pair.allSatisfy { $0.a.samples.isEmpty && $0.a.settings.configuration == 0 } &&
                frame.blocks.contains { $0.a.samples.count == rate }
            let routes = OpticalFrame.screened(pair, count: rate ?? 0)
            var path: [UInt8]?
            defer {
                prior = (frame.transport, channel, frame.index, frame.seconds, frame.fraction, rate, off, path)
            }
            guard valid, let a = routes[0]?.singleDriveSource, let b = routes[2]?.singleDriveSource,
                  routes[1]?.singleDriveSource == a, routes[3]?.singleDriveSource == b, a != b else {
                if contiguous && off && startedAfterOff && run > 0 {
                    current.bounded += 1
                    current.longestBounded = max(current.longestBounded, run)
                }
                run = 0
                startedAfterOff = false
                return
            }
            // Allow gain and offset adjustments, but split if illumination or readout changes.
            path = [a, b] + pair.flatMap { [$0.a.detector, $0.b.detector] }
            if !contiguous || prior?.path != path {
                run = 0
                startedAfterOff = contiguous && prior?.off == true
            }
            run += 1
            current.screened += 1
            current.longest = max(current.longest, run)
        }
    }

    // Both emitters can affect either detector. A change in the other detector alone is independent.
    struct Route: Equatable {
        let source, detector, peerSource: UInt8
        let peerDrive: UInt16
        let settings: LiveCodes.Block.Settings

        // B243. A detector may see the other drive in its block. Selector only,
        // never a wavelength, optical correction or proof of an exposure.
        var singleDriveSource: UInt8? {
            switch (settings.drive > 0, peerDrive > 0) {
            case (true, false): return source == 0 ? nil : source
            case (false, true): return peerSource == 0 ? nil : peerSource
            default: return nil
            }
        }
    }

    static func screened(_ blocks: [LiveCodes.Block]) -> [Route?] {
        screened(blocks, count: 25)
    }

    static func screened(_ blocks: [LiveCodes.Block], count: Int) -> [Route?] {
        blocks.flatMap { block in
            [(block.a, block.b), (block.b, block.a)].map { slot, peer -> Route? in
                var counts = ChannelCounts()
                guard slot.settings.configuration == 0, count == 25 || count == 50,
                      slot.samples.count == count, counts.record(slot),
                      counts.rails == 0, counts.outside == 0 else { return nil }
                return Route(source: slot.source, detector: slot.detector, peerSource: peer.source,
                             peerDrive: peer.settings.drive, settings: slot.settings)
            }
        }
    }
}

// Live callbacks retain only one header and screened routes. Never mix characteristics,
// link epochs or history transfers. Any ambiguous order invalidates the whole extraction.
struct OpticalWindow {
    let transport: OpticalFrame.Transport
    private var channel: Int?
    private var previous: (index: UInt32, seconds: UInt32, phase: UInt16,
                           context: [UInt8], routes: [OpticalFrame.Route?])?
    private(set) var records = 0, invalid = 0, phaseChanges = 0, contextChanges = 0, gaps = 0
    private(set) var slots = [Int](repeating: 0, count: 10)
    private var pairs = [Int](repeating: 0, count: 10)
    private var burstRuns = [Int: Int]()
    private var burstFrames = 0, longestBurst = 0

    // B250. Offline only. Position is one-based within a stable block pair.
    // Two pairs may share a block in one frame. They represent the same elapsed time.
    struct BurstPair {
        struct Path {
            let number: Int  // one-based block number
            let selector: UInt8
            let block: LiveCodes.Block
        }
        let transport: OpticalFrame.Transport
        let index, seconds: UInt32
        let fraction: UInt16
        let context: [UInt8]
        let first, second: Path
        let position: Int
    }
    private var extracted: [BurstPair]?

    init(_ transport: OpticalFrame.Transport, extractPairs: Bool = false) {
        self.transport = transport
        extracted = extractPairs ? [] : nil
    }

    mutating func receive(_ frame: ArraySlice<UInt8>, channel: Int = 0) {
        guard self.channel == nil || self.channel == channel,
              let row = OpticalFrame(frame), row.transport == transport,
              row.seconds > 0, row.seconds < .max, SensorStudy.gridPhase(row.fraction) else {
            invalid += 1
            previous = nil
            return
        }
        self.channel = channel
        let routes = OpticalFrame.screened(row.blocks)
        // B249. Intermittent pairs can be shorter than the 60 s cadence check.
        // Require both detectors, one drive per block and distinct positive selectors.
        var next = [Int: Int]()
        if row.rateCode == 25 {
            let candidates = stride(from: 0, to: routes.count, by: 2).compactMap { i -> (Int, UInt8)? in
                guard let source = routes[i]?.singleDriveSource,
                      routes[i+1]?.singleDriveSource == source else { return nil }
                return (i, source)
            }
            for (i, a) in candidates {
                for (j, b) in candidates where i < j && a != b {
                    let key = 10 * i + j
                    var count = 1
                    if let old = previous, row.index > old.index, row.index - old.index == 1,
                       row.seconds > old.seconds, row.seconds - old.seconds == 1,
                       old.phase == row.fraction, old.context == row.context,
                       [i, i+1, j, j+1].allSatisfy({ routes[$0] == old.routes[$0] }) {
                        count += burstRuns[key, default: 0]
                    }
                    next[key] = count
                    longestBurst = max(longestBurst, count)
                    extracted?.append(.init(transport: transport, index: row.index, seconds: row.seconds,
                        fraction: row.fraction, context: row.context,
                        first: .init(number: i/2 + 1, selector: a, block: row.blocks[i/2]),
                        second: .init(number: j/2 + 1, selector: b, block: row.blocks[j/2]),
                        position: count))
                }
            }
        }
        if !next.isEmpty { burstFrames += 1 }
        burstRuns = next
        records += 1
        for i in routes.indices where routes[i] != nil { slots[i] += 1 }
        defer { previous = (row.index, row.seconds, row.fraction, row.context, routes) }
        guard let last = previous else { return }
        guard row.index > last.index, row.seconds > last.seconds else { invalid += 1; return }
        guard row.index - last.index == 1, row.seconds - last.seconds == 1 else { gaps += 1; return }
        if row.context != last.context { contextChanges += 1 }
        if row.fraction != last.phase { phaseChanges += 1 }
        guard row.context == last.context, row.fraction == last.phase else { return }
        for i in routes.indices where routes[i] != nil && routes[i] == last.routes[i] { pairs[i] += 1 }
    }

    func screenedPairs(intact: Bool) -> [Int]? { intact && records >= 2 && invalid == 0 ? pairs : nil }

    struct Bursts {
        let records, frames, longest: Int
        let pairs: [BurstPair]?
    }

    func bursts(intact: Bool) -> Bursts? {
        guard intact, records > 0, invalid == 0 else { return nil }
        return .init(records: records, frames: burstFrames, longest: longestBurst, pairs: extracted)
    }

    func report(intact: Bool) -> String? {
        guard records > 0 || invalid > 0 else { return nil }
        let pairs = screenedPairs(intact: intact).map { String(describing: $0) } ?? "withheld"
        return "R20 \(transport) records/errors \(records)/\(invalid) gaps/phase/context \(gaps)/\(phaseChanges)/\(contextChanges) screened receipts \(slots) pairs \(pairs)"
    }
}

struct ChannelCounts {
    private(set) var total = 0, varying = 0, rails = 0, outside = 0, switches = 0
    private(set) var screened25 = 0
    private var low = Int.max, high = 0
    private var route: (UInt8, UInt8)?

    mutating func count<T: Equatable>(_ values: [T]) -> Bool {
        total += values.count
        low = min(low, values.count)
        high = max(high, values.count)
        guard let first = values.first, values.contains(where: { $0 != first }) else { return false }
        varying += 1
        return true
    }

    mutating func record(_ slot: LiveCodes.Block.Slot) -> Bool {
        recordOptical(slot.samples, source: slot.source, detector: slot.detector,
                      configuration: slot.settings.configuration)
    }

    // B101. Retain variation as delivery evidence even when the whole block fails the signal screen.
    mutating func recordOptical(_ samples: [Int32], source: UInt8, detector: UInt8, configuration: UInt8 = 0) -> Bool {
        if !samples.isEmpty {
            let current = (source, detector)
            if let route, route != current { switches += 1 }
            route = current
        }
        let invalid = rails + outside
        for value in samples {
            if value == -524288 || value == 524287 { rails += 1 }
            if !(-524288...524287).contains(value) { outside += 1 }
        }
        let changed = count(samples)
        if configuration == 0 && changed && samples.count == 25 && rails + outside == invalid { screened25 += 1 }
        return changed
    }

    mutating func record(_ xyz: [SIMD3<Int16>]) -> Bool {
        let previous = rails
        for v in xyz {
            for axis in 0...2 where v[axis] == .min || v[axis] == .max { rails += 1 }
        }
        return count(xyz) && rails == previous
    }

    var report: String {
        "\(total)/\(low == .max ? 0 : low)-\(high)/\(varying)/\(rails)/\(outside)/\(switches)"
    }
}

struct StreamRun {
    private var last: (UInt32, UInt32)?
    private var consecutive = 0
    private(set) var longest = 0
    private(set) var total = 0

    private(set) var repeats = 0, backwards = 0, gaps = 0, invalidTimes = 0

    mutating func record(_ pair: (UInt32, UInt32), varying: Bool) {
        total += 1
        let (index, seconds) = pair
        guard seconds > 0, seconds < .max else {
            invalidTimes += 1
            last = nil
            consecutive = 0
            return
        }
        if let last {
            if pair == last { repeats += 1; consecutive = 0 }
            else if index <= last.0 || seconds <= last.1 { backwards += 1; consecutive = 0 }
            else if index - last.0 != 1 || seconds - last.1 != 1 { gaps += 1; consecutive = 0 }
        }
        consecutive = varying ? consecutive + 1 : 0
        last = pair
        longest = max(longest, consecutive)
    }

    var order: String { "\(repeats)/\(backwards)/\(gaps)/\(invalidTimes)" }
}

struct DeliveryWindow {
    var study: SensorStudy?
    private(set) var steps = StepWindow()
    private(set) var pulses = 0
    private var lastPulse: (channel: Int, second: UInt32, ms: Int)?
    private(set) var motion = StreamRun(), optical = StreamRun()
    private(set) var intermittent = StreamRun()
    private(set) var accel = ChannelCounts(), gyro = ChannelCounts()
    private(set) var slots = Array(repeating: ChannelCounts(), count: 10)
    private(set) var fractionOutside = 0
    private var cadence = MotionCadence()
    private var motionChannel: Int?
    private(set) var other = 0, controls = 0
    private var first: Int?, last: Int?
    private var lastOpticalMS = 0
    private var continuous = true
    private var longestGap = 0, nonAdvancing = 0
    private var simultaneous = 0, simultaneousRun = 0
    private var recent = [StreamKind: (UInt32, UInt32)]()
    private var lastPair: (UInt32, UInt32)?

    // B202. Observe the same main run loop that services BLE, independent of packet arrivals.
    private var lastPollMS = 0
    private(set) var largestPollGapMS = 0
    // B230. Clip poll gaps to the time between the two callbacks under comparison.
    private var intervalPollGapMS = 0
    private(set) var lateControls = 0, lateWithResponsiveLoop = 0, worstLatePollMS = 0
    mutating func poll(at ms: Int) {
        largestPollGapMS = max(largestPollGapMS, ms - lastPollMS)
        if let last {
            intervalPollGapMS = max(intervalPollGapMS, ms - max(last, lastPollMS))
        }
        lastPollMS = ms
    }

    mutating func control(_ ms: Int, bpm: UInt16? = nil) {
        if let bpm, controls < 160 { study?.rates.append((ms, bpm)) }
        if let last {
            longestGap = max(longestGap, ms - last)
            if ms - last > 2000 {
                // Include a pause that ends with the callback before the next poll.
                let pause = max(intervalPollGapMS, ms - max(last, lastPollMS))
                lateControls += 1
                if pause < 250 { lateWithResponsiveLoop += 1 }
                worstLatePollMS = max(worstLatePollMS, pause)
            }
            if ms <= last { nonAdvancing += 1 }
            continuous = continuous && ms > last && ms - last <= 2000
        }
        else { first = ms; continuous = (0...2000).contains(ms) }
        intervalPollGapMS = 0
        last = ms
        controls += 1
    }

    mutating func receive(_ frame: ArraySlice<UInt8>, elapsed: Int = 0, channel: Int = 0, wall: Double? = nil) {
        guard frame.startIndex == 0, frame.count >= 16 else { other += 1; return }
        if frame[8] == 48 || frame[8] == 50 { return } // Ordinary events and diagnostic messages.
        if frame[8] == 40 {
            guard case let .pulse(seconds, _, rate, _, _) = CompactReport(frame), rate > 0 else {
                other += 1
                return
            }
            if let previous = lastPulse {
                guard previous.channel == channel, Int(seconds) - Int(previous.second) == 1,
                      elapsed > previous.ms, elapsed - previous.ms <= 2000 else { other += 1; return }
            } else if !(0...2000).contains(elapsed) { other += 1; return }
            pulses += 1
            lastPulse = (channel, seconds, elapsed)
            return
        }
        if frame[8] == 41 {
            steps.receive(frame, elapsed: elapsed, channel: channel, wall: wall)
            return
        }
        guard frame[8] == 43 else { other += 1; return }
        let stream: StreamKind
        let varying: Bool
        guard let codes = LiveCodes.decode(frame) else { other += 1; return }
        func number(_ base: Int) -> UInt32 {
            frame[base..<(base + 4)].reversed().reduce(0) { $0 << 8 | UInt32($1) }
        }
        let pair = (number(11), number(15))
        study?.add(codes, pair, elapsed)
        switch codes {
        case let .motion(a, g, fraction):
            let pairs = cadence.fullPairs
            cadence.record(frame, acceleration: a, gyro: g)
            if motion.total > 0, cadence.fullPairs == pairs || motionChannel != channel, study?.overflow == false {
                study?.brokenPairs.insert(motion.total)
            }
            motionChannel = channel
            let changesA = accel.record(a), changesG = gyro.record(g)
            if fraction > 32440 { fractionOutside += 1 }
            varying = changesA && changesG
            stream = .motion
            motion.record(pair, varying: varying)
        case let .optical(blocks, _):
            lastOpticalMS = elapsed
            var changed = false
            var both = true
            for (i, block) in blocks.enumerated() {
                let a = slots[2 * i].record(block.a), b = slots[2 * i + 1].record(block.b)
                if a || b { changed = true }
                if i == 1 || i == 2 {
                    both = both && a && b && block.a.samples.count == 25 && block.b.samples.count == 25
                }
            }
            intermittent.record(pair, varying: both)
            varying = changed
            stream = .optical
            optical.record(pair, varying: varying)
        }
        guard varying, pair.1 > 0, pair.1 < .max else {
            recent.removeAll(); simultaneousRun = 0; lastPair = nil; return
        }
        recent[stream] = pair
        if let other = recent[stream == .motion ? .optical : .motion], other == pair {
            if let lastPair, pair.0 > lastPair.0, pair.0 - lastPair.0 == 1,
               pair.1 > lastPair.1, pair.1 - lastPair.1 == 1 { simultaneousRun += 1 }
            else { simultaneousRun = 1 }
            lastPair = pair
            simultaneous = max(simultaneous, simultaneousRun)
            recent.removeAll()
        }
    }

    // B126. A fresh zero is meaningful. Missing reports must leave the display blank.
    func liveStepChange(elapsed: Int) -> Int? {
        guard continuous, let last, (0...2000).contains(elapsed - last),
              other == 0, motion.total == 0, optical.total == 0, steps.clockAligned else { return nil }
        return steps.change(through: elapsed)
    }

    func settledFortyBand(elapsed: Int) -> String? {
        guard steps.clockAligned, steps.stableTailMS >= 10000, matches([.steps], elapsed: elapsed),
              let change = steps.settledChange else { return nil }
        return StepWindow.fortyBand(change)
    }

    // B224. End the long observation if either path stops reporting.
    func opticalStalled(at elapsed: Int) -> Bool {
        elapsed - min(last ?? 0, lastOpticalMS) >= 5000
    }

    func maximumControlGap(through elapsed: Int) -> Int? {
        guard let first, let last, first >= 0, nonAdvancing == 0, elapsed >= last else { return nil }
        return max(first, longestGap, elapsed - last)
    }

    func matches(_ expected: Set<StreamKind>, elapsed: Int) -> Bool {
        guard let first, let last, continuous, elapsed >= last, elapsed - last <= 2000,
              last - first >= 15000 else { return false }
        if expected.contains(.pulse) {
            guard let end = lastPulse, elapsed >= end.ms, elapsed - end.ms <= 2000 else { return false }
        }
        if expected.contains(.steps) && !steps.continuous(through: elapsed) { return false }
        return deliveryMatches(expected)
    }

    func deliveryMatches(_ expected: Set<StreamKind>) -> Bool {
        guard other == 0, !expected.contains(.ecg) else { return false }
        if expected.contains(.pulse) {
            return expected == [.pulse] && pulses >= 15 && steps.reports == 0 &&
                motion.total == 0 && optical.total == 0
        }
        guard pulses == 0 else { return false }
        if expected.contains(.steps) {
            return expected == [.steps] && motion.total == 0 && optical.total == 0 &&
                steps.breaks == 0 && steps.spanMS >= 60000
        }
        guard steps.reports == 0 else { return false }
        return (expected.contains(.motion) ? motion.longest >= 3 : motion.total == 0) &&
               (expected.contains(.optical) ? optical.longest >= 3 : optical.total == 0) &&
               (expected.count != 2 || simultaneous >= 3)
    }

    var report: String {
        "control \(controls) continuous \(continuous) firstMs \(first ?? -1) maxGapMs \(longestGap) nonAdvancing \(nonAdvancing) spanMs \((last ?? 0) - (first ?? 0)) motion \(motion.total) varyingRun \(motion.longest) optical \(optical.total) varyingRun \(optical.longest) pairedRun \(simultaneous) other \(other)"
    }

    var matchesMotionClock: Bool {
        motion.total >= 2 && cadence.fullPairs == motion.total - 1
    }

    var sampleReport: String {
        "counts total/min-max/varying/rails/outside/switches order repeat/nonforward/gap/invalid " +
        "R21 \(motion.order) fractionOutside \(fractionOutside) fullPairs \(cadence.fullPairs) " +
        "offGridOrInvalidTime \(cadence.invalidClock) discontinuous \(cadence.discontinuous) " +
        "ACC \(accel.report) GYR \(gyro.report) " +
        "R20 \(optical.order) blocks 2+3 varying 25-code run \(intermittent.longest) " +
        "A/B by block \(slots.map(\.report).joined(separator: " "))"
    }
}

enum Outcome { case accepted, refused, uncertain }

/// Keep an unresolved start marked until a correlated stop AND a healthy observation.
/// The marker stores only a revision tag and stream types. Recovery never starts a stream.
protocol TrialLink: AnyObject {
    func set(_ stream: StreamKind, on: Bool) -> Outcome
    func observe(_ expected: Set<StreamKind>) -> Bool
    func mark(_ streams: Set<StreamKind>) -> Bool
    var cancelled: Bool { get }
}

struct StreamTrial {
    let link: TrialLink
    private(set) var pending = Set<StreamKind>()

    private mutating func begin(_ stream: StreamKind) -> Bool {
        guard !link.cancelled, link.mark(pending.union([stream])) else { return false }
        pending.insert(stream)
        switch link.set(stream, on: true) {
        case .accepted: return true
        case .refused:
            pending.remove(stream)
            _ = link.mark(pending)
            return false
        case .uncertain: return false
        }
    }

    mutating func restore(_ streams: Set<StreamKind>) -> Bool {
        guard !streams.contains(.ecg) else { return false }
        pending.formUnion(streams)
        guard !pending.isEmpty else { return true }
        var confirmed = true
        for stream in StreamKind.allCases.reversed() where pending.contains(stream) {
            if link.set(stream, on: false) != .accepted { confirmed = false }
        }
        guard link.observe([]), confirmed, link.mark([]) else { return false }
        pending.removeAll()
        return true
    }

    mutating func run(opticalFirst: Bool = false) -> Bool {
        guard pending.isEmpty, link.observe([]) else { return false }
        var both = true
        for stream in (opticalFirst ? [StreamKind.optical, .motion] : [.motion, .optical]) {
            let started = begin(stream)
            let active = started && link.observe([stream])
            if pending.isEmpty {
                // Even an explicit refusal must leave a clean link before the other trial.
                guard !link.cancelled, link.observe([]) else { return false }
            } else {
                guard restore(pending), !link.cancelled else { return false }
            }
            both = both && active
        }
        return both && pairedRun()
    }

    mutating func decodeTrial() -> Bool {
        pending.isEmpty && link.observe([]) && pairedRun()
    }

    mutating func singleTrial(_ kind: StreamKind) -> Bool {
        // ECG requires separate generation and output controls in SensorTrial.
        guard kind != .ecg, pending.isEmpty, link.observe([]) else { return false }
        let observed = begin(kind) && link.observe([kind])
        return restore(pending) && observed && !link.cancelled
    }

    private mutating func pairedRun() -> Bool {
        let paired = begin(.motion) && link.observe([.motion]) && begin(.optical) && link.observe([.motion, .optical])
        var independent = false
        if paired && !link.cancelled && link.set(.optical, on: false) == .accepted && link.observe([.motion]) {
            pending.remove(.optical)
            independent = link.mark(pending)
        }
        return restore(pending) && independent && !link.cancelled
    }
}
