// B36. Only after frame integrity checks. These codes have no clinical interpretation here.
struct ElectricalStatus {
    // B200. Legacy R17 status bits describe the reported algorithm and leads, not wear.
    struct R17 {
        let statusFlags: UInt16
        let unreadableReason: UInt8
        // B257. Reported reason bits only. A clear mask cannot establish a readable trace.
        enum Reason: UInt8, CaseIterable {
            case lowAmplitude = 1, noise = 2, unstable = 4, insufficientData = 8
        }
        var reportedReasons: [Reason] {
            Reason.allCases.filter { unreadableReason & $0.rawValue != 0 }
        }
        var unknownReasonBits: UInt8 { unreadableReason & 0xf0 }
        var algorithmRunning: Bool { statusFlags & (1 << 9) != 0 }
        var leadsOn: Bool { statusFlags & (1 << 11) != 0 }
    }

    let r17: R17?
    let quality, transition, classifier, state, progress, flags: UInt8
    // B96. Field names follow the public layout. No assumed rate units or HRV interpretation.
    let averageCode, liveCode: UInt8
    let variabilityWord: UInt16?
    // Byte 22 carries the same transitions on raw and filtered reports.
    // Presence alone cannot establish good electrode contact.
    var enteredRunning: Bool { transition & 1 != 0 }
    var transitionedToResult: Bool { transition & 4 != 0 }
    var presenceReported: Bool { transition & 8 != 0 }

    let sampleFlags: [UInt8]
    // R16 bits 6 and 7 are independent. A slower lead-state flag can span
    // multiple slots. Count marked samples, not individual contact events.
    var sampleFlagCounts: (perSample: Int, leadState: Int, reserved: Int) {
        var counts = (perSample: 0, leadState: 0, reserved: 0)
        for flags in sampleFlags {
            if flags & 0x40 != 0 { counts.perSample += 1 }
            if flags & 0x80 != 0 { counts.leadState += 1 }
            if flags & 0x3c != 0 { counts.reserved += 1 }
        }
        return counts
    }
    let leadI, leadQ: [UInt16]
    // 50.41.1.0 lead diagnostics. Preserve both bit patterns alongside the signed interpretation.
    var maverickLeadIQ: [SIMD2<Int16>] {
        zip(leadI, leadQ).map { SIMD2(Int16(bitPattern: $0.0), Int16(bitPattern: $0.1)) }
    }

    init?(_ frame: ArraySlice<UInt8>) {
        switch CandidateRecord.decode(frame) {
        case .rawECG(let codes):
            r17 = nil
            sampleFlags = codes.indices.map { frame[34 + 3 * $0] & 0xfc }
            func words(_ offset: Int) -> [UInt16] {
                (0..<Int(frame[1534])).map { i in
                    let at = offset + i * 2
                    return UInt16(frame[at]) | UInt16(frame[at + 1]) << 8
                }
            }
            leadI = words(1535)
            leadQ = words(1557)
        case .filteredECG:
            r17 = R17(statusFlags: UInt16(frame[21]) | UInt16(frame[22]) << 8, unreadableReason: frame[26])
            sampleFlags = []
            leadI = []
            leadQ = []
        default: return nil
        }
        quality = frame[21]
        transition = frame[22]
        classifier = frame[23]
        state = frame[24]
        progress = frame[25]
        flags = frame[26]
        averageCode = frame[27]
        liveCode = frame[28]
        let word = UInt16(frame[29]) | UInt16(frame[30]) << 8
        variabilityWord = word == .max ? nil : word
    }

    // Only for the published 500/10 case. A constant flag cannot identify the grouping.
    var groupedFlag: Bool? {
        guard sampleFlags.count == 500, leadI.count == 10 else { return nil }
        let changes = (1..<500).filter { (sampleFlags[$0] ^ sampleFlags[$0-1]) & 0x80 != 0 }
        guard !changes.isEmpty else { return nil }
        return changes.allSatisfy { $0 >= 51 && $0 % 50 == 1 }
    }
}

func electricalKey(_ f: ArraySlice<UInt8>) -> (UInt32, UInt32)? {
    guard f.startIndex == 0, f.count >= 20 else { return nil }
    let i = f[11..<15].reversed().reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
    let s = f[15..<19].reversed().reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
    return s > 0 && s < .max ? (i, s) : nil
}

// B229. One checked characteristic and connection per trace. Preserve native
// packet boundaries and codes, without assigning gain or a sample time grid.
struct ElectricalTrace {
    struct Packet {
        let index, seconds: UInt32
        let fraction: UInt16
        let samples: [Int32]
        let status: ElectricalStatus
    }

    enum Source {
        case storedRaw, liveRaw, liveFiltered, storedFiltered
        var stored: Bool { self == .storedRaw || self == .storedFiltered }
        var filtered: Bool { self == .liveFiltered || self == .storedFiltered }
        // Nominal timing from community recordings. Never assign it to a
        // short frame or infer a voltage scale from the sample rate.
        var nominalSamplesPerSecond: Int { filtered ? 100 : 500 }
    }
    let source: Source
    private var previous: (index: UInt32, second: UInt32)?
    private(set) var segments = [[Packet]]()
    private(set) var empty = 0
    private(set) var invalid = false

    init(_ source: Source) { self.source = source }

    // B293. Caller supplies two traces from one recording. B68's 132-code delay
    // is a replay hypothesis for stored R16 versus live R17, without a voltage scale.
    func pairedCodes(with filtered: Self) -> [(raw: [Int32], filtered: [Int32])] {
        guard source == .storedRaw, filtered.source == .liveFiltered, !invalid, !filtered.invalid else { return [] }
        // A known R17 restart cannot borrow raw samples from before that restart.
        var byIndex = [UInt32: Packet]()
        for (i, segment) in filtered.segments.enumerated() {
            for packet in segment.dropFirst(i == 0 ? 0 : 1) { byIndex[packet.index] = packet }
        }
        var pairs = [(raw: [Int32], filtered: [Int32])]()
        for segment in segments {
            // Stay inside a full, fixed-phase segment, including the predecessor.
            for (prior, raw) in zip(segment, segment.dropFirst()) {
                guard let other = byIndex[raw.index], raw.seconds == other.seconds,
                      raw.fraction < 32768, raw.fraction == other.fraction,
                      other.samples.count == 100 else { continue }
                let selected = (0..<100).map { slot -> Int32 in
                    let offset = 5 * slot - 132
                    return offset < 0 ? prior.samples[500 + offset] : raw.samples[offset]
                }
                guard selected.contains(where: { $0 != selected[0] }),
                      other.samples.contains(where: { $0 != other.samples[0] }) else { continue }
                pairs.append((selected, other.samples))
            }
        }
        return pairs
    }

    mutating func receive(_ frame: ArraySlice<UInt8>) {
        guard !invalid else { return }
        guard let (index, seconds) = electricalKey(frame),
              frame[8] == (source.stored ? 47 : 43),
              frame[9] == (source.filtered ? 17 : 16),
              previous.map({ index > $0.index && seconds > $0.second }) ?? true else {
            invalid = true
            segments.removeAll()
            return
        }
        let prior = previous
        previous = (index, seconds)
        // An empty stored R16 still has fixed-size slots. Never decode padding.
        if source == .storedRaw, frame.count == 1584, frame[32] == 0, frame[33] == 0,
           frame[1534] <= 11, frame[1579] == 0 {
            empty += 1
            return
        }
        let values: [Int32]
        switch CandidateRecord.decode(frame) {
        case .rawECG(let raw): values = raw
        case .filteredECG(let filtered): values = filtered.map(Int32.init)
        default: values = []
        }
        guard !values.isEmpty, let status = ElectricalStatus(frame) else {
            invalid = true
            segments.removeAll()
            return
        }
        let packet = Packet(index: index, seconds: seconds,
                            fraction: UInt16(frame[19]) | UInt16(frame[20]) << 8,
                            samples: values, status: status)
        let count = source.nominalSamplesPerSecond
        if let prior, let last = segments.last?.last, last.index == prior.index,
           index - prior.index == 1, seconds - prior.second == 1,
           last.fraction == packet.fraction, last.samples.count == count, values.count == count,
           status.progress >= last.status.progress {
            segments[segments.count - 1].append(packet)
        } else {
            segments.append([packet])
        }
    }
}

// B322. Replay one continuous R17 segment. Pair pacing is a display budget,
// independent of the device clock. Only the ring holds clipped codes.
struct ElectricalDisplay {
    private(set) var slots = [Int32?](repeating: nil, count: 300)
    private(set) var cursor = 0, clipped = 0, displayMilliseconds = 0

    init?(_ trace: ElectricalTrace, onPair: (ElectricalDisplay) -> Void) {
        guard trace.source == .liveFiltered, !trace.invalid, trace.segments.count == 1,
              let packets = trace.segments.first,
              packets.allSatisfy({ $0.samples.count == 100 && $0.fraction < 32768 }) else { return nil }
        self.init(packets: packets, onPair: onPair)
    }

    init?(review: ElectricalGuide, onPair: (ElectricalDisplay) -> Void) {
        guard let packets = review.reviewPackets else { return nil }
        self.init(packets: packets, onPair: onPair)
    }

    private init(packets: [ElectricalTrace.Packet], onPair: (ElectricalDisplay) -> Void) {
        for packet in packets {
            for start in stride(from: 0, to: 100, by: 2) {
                for code in packet.samples[start..<(start + 2)] {
                    cursor = (cursor + 1) % slots.count
                    let displayed = min(1000, max(-1000, code))
                    if displayed != code { clipped += 1 }
                    slots[cursor] = displayed
                }
                displayMilliseconds += 20
                onPair(self)
            }
        }
    }
}

// B301. Offline contact and progress for one guided R17 attempt. A terminal
// marker only requests review. It cannot establish a completed or usable ECG.
struct ElectricalGuide {
    enum State: Equatable {
        case waiting, reading(UInt8), interrupted, retrySetup, review, unavailable
    }
    private(set) var state = State.waiting
    private(set) var starts = 0, interruptions = 0
    // B322. Android checks for result handling before a 255 retry. The bench still retries.
    private(set) var androidResultBranch = false
    // B340. Only the successful contact attempt goes to review. Preserve the source trace.
    private(set) var reviewPackets: [ElectricalTrace.Packet]?

    // Only the uninterrupted attempt up to its terminal report. Keep all
    // original codes, including zeros. Do not stitch or rescale rejected data.
    var reviewSamples: [Int32]? {
        guard let reviewPackets, reviewPackets.allSatisfy({
            $0.status.presenceReported && $0.status.flags == 0 &&
            !$0.samples.contains(Int32(Int16.min)) && !$0.samples.contains(Int32(Int16.max))
        }) else { return nil }
        let samples = reviewPackets.flatMap(\.samples)
        guard let first = samples.first, samples.contains(where: { $0 != first }) else { return nil }
        return samples
    }

    // B407. A result ends the review waveform only. Count subsequent live packets
    // even across gaps, but never bridge a gap to claim continuous delivery.
    private(set) var afterReview = 0, continuousAfterReview = 0

    init(_ trace: ElectricalTrace) {
        guard trace.source == .liveFiltered, !trace.invalid else { state = .unavailable; return }
        var previous: ElectricalTrace.Packet?
        var attempt = [ElectricalTrace.Packet]()
        for packet in trace.segments.joined() {
            if state == .review, let prior = previous {
                if continuousAfterReview == afterReview, packet.index - prior.index == 1,
                   packet.seconds - prior.seconds == 1, packet.fraction == prior.fraction,
                   packet.samples.count == 100 {
                    continuousAfterReview += 1
                }
                previous = packet
                afterReview += 1
                // The remaining packets do not change the completed attempt.
                continue
            }
            let status = packet.status, progress = status.progress
            guard let flags = status.r17, packet.samples.count == 100, packet.fraction < 32768,
                  progress <= 100 || progress == 255 else { state = .unavailable; return }
            if let previous, packet.index - previous.index != 1 || packet.seconds - previous.seconds != 1 ||
                packet.fraction != previous.fraction { state = .unavailable; return }
            previous = packet
            let terminal = progress == 100 || status.state == 2
            switch state {
            case .waiting, .interrupted:
                if terminal {
                    state = .unavailable
                    return
                } else if flags.leadsOn && (1...99).contains(progress) {
                    starts += 1
                    attempt = [packet]
                    state = .reading(progress)
                } else if state == .interrupted && (interruptions >= 3 || progress == 255) {
                    state = .retrySetup
                    return
                }
            case .reading(let last):
                if !flags.leadsOn || progress < last {
                    interruptions += 1
                    state = .interrupted
                    continue
                }
                androidResultBranch = terminal
                if progress == 255 {
                    state = .retrySetup
                    return
                } else if terminal {
                    attempt.append(packet)
                    reviewPackets = attempt
                    state = .review
                } else if !flags.algorithmRunning {
                    state = .retrySetup
                    return
                } else {
                    attempt.append(packet)
                    state = .reading(progress)
                }
            case .retrySetup, .review, .unavailable: return
            }
        }
    }
}

// B172. Offline, checksum-checked R17 only. Progress is neither command nor clinical evidence.
struct ElectricalTail {
    enum Timing: Equatable {
        case uncertain, noHundred, wordAbsent
        case firstWord(deltaSeconds: Int)
    }

    struct Run {
        fileprivate(set) var observations = 0
        fileprivate(set) var secondsAfterHundred: Int?
        fileprivate var hundred, word: Int?
        fileprivate var uncertain = false

        var timing: Timing {
            guard !uncertain else { return .uncertain }
            guard let hundred else { return .noHundred }
            guard let word else { return .wordAbsent }
            return .firstWord(deltaSeconds: word - hundred)
        }

        fileprivate mutating func add(_ status: ElectricalStatus, seconds: Int) {
            guard !uncertain else { return }
            observations += 1
            if word == nil && status.variabilityWord != nil { word = seconds }
            if hundred == nil && status.progress == 100 { hundred = seconds }
            if let hundred { secondsAfterHundred = seconds - hundred }
        }
    }

    private(set) var runs = [Run]()
    private var previous: (index: UInt32, seconds: UInt32, progress: UInt8)?

    mutating func receive(_ frame: ArraySlice<UInt8>) {
        if runs.isEmpty { runs.append(Run()) }
        guard let (index, seconds) = electricalKey(frame), frame[8] == 43, frame[9] == 17,
              let status = ElectricalStatus(frame), status.progress <= 100 else {
            runs[runs.count - 1].uncertain = true
            return
        }
        if let p = previous {
            if Int(index) - Int(p.index) != 1 || Int(seconds) - Int(p.seconds) != 1 {
                runs[runs.count - 1].uncertain = true
            } else if status.progress < p.progress {
                runs.append(Run())
            }
        }
        previous = (index, seconds, status.progress)
        runs[runs.count - 1].add(status, seconds: Int(seconds))
    }
}

// B91. Clock and code coverage only. The waveform, electrode status and classification stay private.
struct ElectricalCoverage {
    private struct Series {
        var codes = 0, full = 0, varying = 0, adjacent = 0, repeated = 0
        var keys = Set<UInt64>()
        var previous: (index: UInt32, seconds: UInt32)?

        mutating func add(_ i: UInt32, _ s: UInt32, count: Int, expected: Int, varied: Bool) {
            codes += count
            if count == expected { full += 1 }
            if varied { varying += 1 }
            if !keys.insert(UInt64(i) << 32 | UInt64(s)).inserted { repeated += 1 }
            if let p = previous, Int(i) - Int(p.index) == 1, Int(s) - Int(p.seconds) == 1 { adjacent += 1 }
            previous = (i, s)
        }

        var report: String {
            "\(keys.count)/\(codes)/\(full)/\(varying)/\(adjacent)/\(repeated)"
        }
    }

    private var storedRaw = Series(), liveRaw = Series(), filtered = Series(), storedFiltered = Series()
    private(set) var invalid = 0, leads = 0, liveLeads = 0
    var overlap: Int { storedRaw.keys.intersection(filtered.keys).count }
    var rawOverlap: Int { storedRaw.keys.intersection(liveRaw.keys).count }
    var report: String {
        "ECG unique/codes/full/varying/adjacent/repeated stored R16 \(storedRaw.report) leads \(leads) " +
        "live R16 \(liveRaw.report) leads \(liveLeads) live R17 \(filtered.report) " +
        "stored R17 \(storedFiltered.report) " +
        "matching stored keys R16 \(rawOverlap) R17 \(overlap) invalid \(invalid)"
    }

    mutating func receive(_ f: ArraySlice<UInt8>) {
        guard f.startIndex == 0, f.count >= 16, f[8] == 43 || f[8] == 47, f[9] == 16 || f[9] == 17 else { return }
        guard let (i, s) = electricalKey(f),
              storedRaw.keys.count + liveRaw.keys.count + filtered.keys.count + storedFiltered.keys.count < 512
        else { invalid += 1; return }
        switch CandidateRecord.decode(f) {
        case .rawECG(let samples):
            let varied = samples.contains { $0 != samples[0] }
            if f[8] == 43 {
                liveRaw.add(i, s, count: samples.count, expected: 500, varied: varied)
                if f[1534] > 0 { liveLeads += 1 }
            } else {
                storedRaw.add(i, s, count: samples.count, expected: 500, varied: varied)
                if f[1534] > 0 { leads += 1 }
            }
        case .filteredECG(let samples):
            let varied = samples.contains { $0 != samples[0] }
            if f[8] == 43 {
                filtered.add(i, s, count: samples.count, expected: 100, varied: varied)
            } else {
                storedFiltered.add(i, s, count: samples.count, expected: 100, varied: varied)
            }
        default: invalid += 1
        }
    }
}
