import Foundation

// B16. Parse a checked historical R18 only. C28 field identities are hypotheses.
// Keep raw words, even zero intervals and unknown configuration flags.
struct StoredSummary {
    let index, seconds: UInt32
    let fraction: UInt16
    let pulse, quality: UInt8
    // B410. Keep the full byte and the unexpected bit-4-only combination.
    // Bit 5 alone can outlast source selection. No wavelength is implied.
    enum SourceBits: UInt8 { case neither, selectionOnly, retainedOnly, both }
    var sourceBits: SourceBits { SourceBits(rawValue: (quality >> 4) & 3)! }
    let intervals: [UInt16]
    let processing32, processing36: UInt32
    let flags33, alternate37, status40: UInt8
    let word38: UInt16
    let motion41: Float
    let axes45: SIMD3<Float>?
    let counter, word59, alternateCounter: UInt16
    let activity, counterFlags: UInt8
    let thermalA, thermalB: Int16
    let skin: UInt16
    let status75, status77, status79: UInt16
    let state81, code82: UInt8
    let status104, status105: UInt8
    let mean106, mean107: UInt8
    let raw108, raw109: UInt8
    let raw113: UInt32
    var signal108: Int8? { raw108 == 128 ? nil : Int8(bitPattern: raw108) }
    var signal109: Int8? { raw109 == 128 ? nil : Int8(bitPattern: raw109) }
    var quality113: Float? {
        let value = Float(bitPattern: raw113)
        return value.isFinite ? value : nil
    }

    // B38. The 50.41.1.0 skin path scales Celsius by 100 and emits −50 °C on error.
    var skinSigned: Int16 { Int16(bitPattern: skin) }
    var skinUnavailable: Bool { skinSigned == -5000 }
    // B95. Same-record code screens for comparison only. Neither establishes wear or sleep.
    var pairedThermalCandidate: Bool { (30...220).contains(pulse) && (2800...4200).contains(skinSigned) }
    var inBand82: Bool { (70...100).contains(code82) }
    // B271. Legacy R18 Android metrics collector only. A save decision is
    // neither a wear label nor a reason to discard a raw record in Pulse.
    var passesMetricsByte: Bool { pulse != 0 }

    // B287. Android's millisecond batch key can replace an earlier packet.
    // Keep the raw fraction and sequence even when this projection collides.
    var metricsKeyMS: UInt64? {
        Self.androidMilliseconds(seconds: seconds, fraction: fraction)
    }

    // B312. The R20/R21 raw repository also uses jt2.a.j for its timestamp.
    static func androidMilliseconds(seconds: UInt32, fraction: UInt16) -> UInt64? {
        guard seconds > 0, seconds < .max, fraction < 32768 else { return nil }
        return UInt64((Double(seconds) * 1000 + Double(fraction) * 1000 / 32768).rounded())
    }

    // Caller has already checked one continuous sequence of adjacent R18s.
    static func metricsGateReport(_ rows: [Self]) -> String {
        let omitted = rows.filter { !$0.passesMetricsByte }
        let kept = rows.filter(\.passesMetricsByte)
        let holes = zip(kept, kept.dropFirst()).filter { !$1.follows($0) }.count
        let gate = " B271 metrics byte retained/omitted/interior gaps \(kept.count)/\(omitted.count)/\(holes)" +
            " omitted candidates 73/82 \(omitted.filter { $0.thermalHypothesis.skin != nil }.count)/\(omitted.filter(\.inBand82).count)"
        guard kept.allSatisfy({ $0.metricsKeyMS != nil }) else { return gate + " B287 key comparison withheld" }
        var byKey = [UInt64: Self]()
        var thermal = 0, oxygen = 0
        for row in kept {
            if let key = row.metricsKeyMS, let prior = byKey.updateValue(row, forKey: key) {
                if prior.thermalHypothesis.skin != nil { thermal += 1 }
                if prior.inBand82 { oxygen += 1 }
            }
        }
        let grid = kept.filter { row in (0..<100).contains { $0 * 32768 / 100 == Int(row.fraction) } }
        return gate + " B287 projected received/eligible/keys \(rows.count)/\(kept.count)/\(byKey.count)" +
            " replaced candidates 73/82 \(thermal)/\(oxygen) eligible on 10ms grid \(grid.count)"
    }
    var saturationFlag: Bool { (status75 | status77 | status79) & 0xf000 != 0 }
    // B76. Check the proposed optical status layout independently of B33's low byte.
    var statusLayout: Bool { status75 & 15 == 0 && status77 & 15 == 1 && status79 & 15 == 2 }
    private var idle79: Bool { statusLayout && status79 == 0x0c02 }

    // B33. Published R18 scales on other firmware, for replay only. No wear or calibration implied.
    var thermalHypothesis: (auxA: Double?, auxB: Double?, skin: Double?) {
        func aux(_ code: Int16) -> Double? {
            (0...600).contains(code) ? Double(code) / 10 : nil
        }
        let value = !skinUnavailable && (500...4500).contains(skinSigned) ? Double(skinSigned) / 100 : nil
        return (aux(thermalA), aux(thermalB), value)
    }

    var motionCandidate: Float? { (0...16).contains(motion41) ? motion41 : nil }

    // B77. Compare raw bytes only. Neither the high flag nor the second byte can fill a gap.
    var pulseBytesEqual: Bool? {
        guard pulse != 0, alternate37 != 0 else { return nil }
        return pulse == alternate37
    }

    // B71. Keep all four slots independent until labeled movement and fit trials.
    var upperFlags: UInt8 { state81 >> 6 }
    var restCode: UInt8 { (state81 >> 4) & 3 }
    var middleFlags: UInt8 { (state81 >> 2) & 3 }
    var lowFlags: UInt8 { state81 & 3 }
    private var marker79: UInt16 { status79 & 255 }

    // Comparisons with the 50.41.1.0 R18 producer. The recording build can
    // differ from the connected band's version. Keep every original code.
    enum MaverickState: UInt8 {
        case wake, still, sleep, up

        // The scheduler groups these two states even when the state source changes.
        var oxygenContext: Bool { self == .sleep || self == .up }
    }
    var maverickState: MaverickState { MaverickState(rawValue: restCode)! }
    // Motion writes bits 29–30. Byte 81 may select a different state source.
    // Agreement is a routing observation, never independent sleep validation.
    var maverickMotionState: MaverickState { MaverickState(rawValue: UInt8((processing32 >> 29) & 3))! }
    var maverickStatesAgree: Bool { maverickMotionState == maverickState }
    // The estimator also emits status values. Preserve the byte without assigning %.
    var maverickOxygenCode: UInt8 { code82 }

    // 50.41 estimator before the status override. The feature extractor and
    // wavelength mapping are unresolved, so raw R20 slots cannot be inputs.
    enum OxygenBranch: Equatable {
        case zeroMeanFallback
        case mapped(UInt8)

        static func evaluate(meanA: Float, meanB: Float, featureA: Float, featureB: Float) -> Self? {
            guard meanA.isFinite, meanB.isFinite else { return nil }
            if meanA == 0 || meanB == 0 { return .zeroMeanFallback }
            guard featureA.isFinite, featureB.isFinite, featureA >= 0, featureB > 0 else { return nil }
            let denominator = abs(meanA) * featureB
            guard denominator.isFinite, denominator > 0 else { return nil }
            let ratio = abs(meanB) * featureA / denominator
            let rounded = (110.6446 - 18.8995 * ratio).rounded()
            guard rounded.isFinite else { return nil }
            switch rounded {
            case ...69: return .mapped(1)
            case 70...100: return .mapped(UInt8(rounded))
            case 101...103: return .mapped(2)
            default: return .mapped(3)
            }
        }
    }

    var ambiguousOxygenCode: Bool { code82 == 98 }
    // 98 also occurs with either rolling mean at zero. Even the remaining
    // codes can include status overrides. Keep these unitless.
    var maverickOxygenCandidate: UInt8? { inBand82 && !ambiguousOxygenCode ? code82 : nil }

    enum MaverickCounterSource { case imu, alternate, unknown }
    var maverickCounterSource: MaverickCounterSource {
        switch counterFlags {
        case 0 where alternateCounter == 0: .imu
        case 0x10: .alternate
        default: .unknown
        }
    }
    var maverickIMUCounter: UInt16? {
        switch maverickCounterSource {
        case .imu: counter
        case .alternate: alternateCounter
        case .unknown: nil
        }
    }
    var maverickCadenceCode: UInt8? { UInt8(exactly: word59) }
    var maverickActivityCode: UInt8? { activity <= 2 ? activity : nil }

    // Conditional on second-based input to the producer's ×1000 rounding.
    // Preserve missing positions so adjacent-interval analyses can split at gaps.
    var maverickIntervalSeconds: [Double?] {
        intervals.map { $0 == 0 ? nil : Double($0) / 1000 }
    }

    func follows(_ prior: Self) -> Bool {
        prior.seconds > 0 && seconds < .max && Int(index) - Int(prior.index) == 1 &&
            Int(seconds) - Int(prior.seconds) == 1
    }

    // B143. First row across a source-time gap only. Neither repeats nor 3072 prove stale data.
    struct ResumeScreen: Equatable {
        let marked: Bool
        let repeatedPulseCounterActivity: Bool
        let motionWordChanged: Bool
    }

    func resumeScreen(after prior: Self?) -> ResumeScreen? {
        guard let prior, prior.seconds > 0, seconds < .max,
              Int(index) - Int(prior.index) == 1, Int(seconds) - Int(prior.seconds) > 1,
              counterFlags == prior.counterFlags else { return nil }
        return ResumeScreen(marked: status75 == 3072,
                            repeatedPulseCounterActivity: pulse == prior.pulse && counter == prior.counter &&
                                activity == prior.activity,
                            motionWordChanged: motion41.bitPattern != prior.motion41.bitPattern)
    }

    // Count changes only inside one counter source. No absolute step or reset assumptions.
    func counterRise(after prior: Self) -> Int? {
        guard follows(prior), counter >= prior.counter, maverickCounterSource != .unknown,
              maverickCounterSource == prior.maverickCounterSource
        else { return nil }
        return Int(counter) - Int(prior.counter)
    }

    // B97. Attribute a candidate tick change to the later activity code. No wrap inference.
    func locomotionTicks(after prior: Self) -> Int? {
        guard activity == 1 || activity == 2, let delta = counterRise(after: prior),
              (1...4).contains(delta) else { return nil }
        return delta
    }

    init?(_ frame: ArraySlice<UInt8>) {
        guard case let .summary(index, seconds, motion, counter) = CandidateRecord.decode(frame) else { return nil }
        func word(_ i: Int) -> UInt16 { UInt16(frame[i]) | UInt16(frame[i + 1]) << 8 }
        func wide(_ i: Int) -> UInt32 { UInt32(word(i)) | UInt32(word(i + 2)) << 16 }
        self.index = index
        self.seconds = seconds
        fraction = word(19)
        pulse = frame[22]
        processing32 = wide(32)
        processing36 = wide(36)
        flags33 = frame[33]
        quality = frame[36]
        alternate37 = frame[37]
        word38 = word(38)
        status40 = frame[40]
        intervals = (0..<Int(frame[23])).map { word(24 + 2 * $0) }
        motion41 = motion
        // Per-axis candidate limits, not a test for rest or skin contact.
        let x = Float(bitPattern: wide(45)), y = Float(bitPattern: wide(49)), z = Float(bitPattern: wide(53))
        axes45 = abs(x) <= 16 && abs(y) <= 16 && abs(z) <= 16 ? SIMD3(x, y, z) : nil
        self.counter = counter
        word59 = word(59)
        alternateCounter = word(61)
        activity = frame[63]
        counterFlags = frame[64]
        thermalA = Int16(bitPattern: word(69))
        thermalB = Int16(bitPattern: word(71))
        skin = word(73)
        status75 = word(75)
        status77 = word(77)
        status79 = word(79)
        state81 = frame[81]
        code82 = frame[82]
        status104 = frame[104]
        status105 = frame[105]
        mean106 = frame[106]
        mean107 = frame[107]
        raw108 = frame[108]
        raw109 = frame[109]
        raw113 = wide(113)
    }

    static func sourceReport(_ rows: [Self]) -> String {
        var source = [Int](repeating: 0, count: 4)
        var states = [Int](repeating: 0, count: 4)
        var inside = 0, outside = 0, stateMatches = 0
        for row in rows {
            source[Int(row.sourceBits.rawValue)] += 1
            states[Int(row.restCode)] += 1
            if row.maverickStatesAgree { stateMatches += 1 }
            guard row.maverickOxygenCode != 0 else { continue }
            if row.maverickState.oxygenContext { inside += 1 } else { outside += 1 }
        }
        return " B410 byte36 neither/4-only/5-only/both \(source)"
            + " 50.41.1.0 layout hypothesis wake/still/sleep/up \(states)"
            + " motion/selected state matches \(stateMatches)/\(rows.count)"
            + " nonzero 82 inside/outside oxygen context \(inside)/\(outside)"
    }

    // B89. Report field coverage only. Arrival in another client's sync does not prove retrieval.
    static func fieldReport(_ rows: [Self]) -> String {
        guard !rows.isEmpty else { return " no decoded rows" }
        let thermal = rows.map(\.thermalHypothesis)
        let rises = zip(rows, rows.dropFirst()).compactMap { $1.counterRise(after: $0) }
        let windows = StoredSummary.inspect82(rows)
        let adjacent = zip(rows, rows.dropFirst()).filter { $1.follows($0) }
        var report = " sequential one-second pairs \(adjacent.count)/\(rows.count - 1)"
        report += " thermal in-range counts \(thermal.compactMap(\.auxA).count)/\(thermal.compactMap(\.auxB).count)/\(thermal.compactMap(\.skin).count)"
        report += sourceReport(rows)
        report += " skin sentinel \(rows.filter(\.skinUnavailable).count) saturation flags \(rows.filter(\.saturationFlag).count)"
        report += " skin code varies \(Set(rows.map(\.skin)).count > 1) comparable counter pairs \(rises.count)"
        report += " records with intervals \(rows.filter { !$0.intervals.isEmpty }.count)"
        report += " positive interval words \(rows.flatMap(\.intervals).filter { $0 > 0 }.count)"
        report += " byte82 populated \(rows.filter { $0.code82 != 0 }.count)"
        report += " byte82 in band \(rows.filter(\.inBand82).count) paired thermal \(rows.filter(\.pairedThermalCandidate).count)"
        report += " optical sentinel both/split \(rows.filter { $0.signal108 == nil && $0.signal109 == nil }.count)/\(rows.filter { ($0.signal108 == nil) != ($0.signal109 == nil) }.count)"
        report += " distinct low flags/rest codes \(Set(rows.map(\.lowFlags)).count)/\(Set(rows.map(\.restCode)).count)"
        if let windows {
            report += " byte82 complete/candidates/withContext \(windows.complete)/\(windows.candidates)/\(windows.withContext)"
            report += " byte82 windows with 0/1–4 in range \(windows.empty82)/\(windows.sparse82)"
        }
        report += " unique indices/seconds \(Set(rows.map(\.index)).count)/\(Set(rows.map(\.seconds)).count)"
        report += " pulse populated/comparable/equal \(rows.filter { $0.pulse > 0 }.count)/\(rows.compactMap(\.pulseBytesEqual).count)/\(rows.filter { $0.pulseBytesEqual == true }.count)"
        report += " motion/axes in range \(rows.compactMap(\.motionCandidate).count)/\(rows.compactMap(\.axes45).count)"
        report += " motion/axes varied \(Set(rows.compactMap(\.motionCandidate)).count > 1)/\(Set(rows.compactMap(\.axes45)).count > 1)"
        report += " counter increase pairs \(rises.filter { $0 > 0 }.count) status layout \(rows.filter(\.statusLayout).count)"
        report += " activity-gated pairs \(adjacent.filter { $1.locomotionTicks(after: $0) != nil }.count)"
        return report
    }

    // B23/B63. One uninterrupted R18 segment. Neither sleep nor contact is inferred.
    struct Segment {
        let complete, candidates, periodicPairs, withContext, statusTransitions, skinCount: Int
        let empty82, screenedSkinCount, eligible82, ambiguous82: Int
        // B406. Rounded candidate for comparison only. No SpO2 units.
        var roundedCandidate82: Int? { perReading82.map { Int($0.rounded()) } }
        var sparse82: Int { complete - candidates - empty82 }
        // Replay comparisons only. Keep both values out of the bench report.
        let meanMedian82, meanSkin, perReading82, screenedSkin: Double?
        // B401. Replay only. State 2 is a band code, not an independent sleep label.
        let state2Rows, state2SkinCount, state2Count82, otherCount82: Int
        let state2MedianSkin, state2Mean82: Double?
    }

    // B405. One independently labeled sleep interval in the same source clock.
    // Both endpoints are included. Do not use a state code to infer the interval.
    static func sleepComparison(_ rows: [Self], sourceSeconds: ClosedRange<UInt32>) -> Segment? {
        guard let start = rows.firstIndex(where: { sourceSeconds.contains($0.seconds) }),
              let end = rows.lastIndex(where: { sourceSeconds.contains($0.seconds) }),
              rows[start].seconds == sourceSeconds.lowerBound, rows[end].seconds == sourceSeconds.upperBound,
              rows[start...end].allSatisfy({ $0.fraction < 32768 }) else { return nil }
        return inspect82(Array(rows[start...end]))
    }

    static func inspect82(_ rows: [Self]) -> Segment? {
        var zero: Int?, previousEnd: Int?
        var complete = 0, candidates = 0, empty82 = 0, pairs = 0, withContext = 0, statusTransitions = 0
        var medianSum = 0.0, skinSum = 0.0, skinCount = 0
        var total82 = 0, count82 = 0, ambiguous82 = 0, screenedTotal = 0, screenedCount = 0
        var state2Rows = 0, state2Total82 = 0, state2Count82 = 0
        var state2Skin = [Int16]()
        for (i, row) in rows.enumerated() {
            guard row.seconds != 0, row.seconds != .max,
                  i == 0 || row.follows(rows[i - 1]) else { return nil }
            if row.restCode == 2 {
                state2Rows += 1
                if row.inBand82 {
                    state2Total82 += Int(row.code82)
                    state2Count82 += 1
                }
            }
            if let skin = row.thermalHypothesis.skin {
                if row.restCode == 2 { state2Skin.append(row.skinSigned) }
                skinSum += skin
                skinCount += 1
            }
            if row.pairedThermalCandidate {
                screenedTotal += Int(row.skinSigned)
                screenedCount += 1
            }
            if row.inBand82 {
                if row.ambiguousOxygenCode { ambiguous82 += 1 }
                total82 += Int(row.code82)
                count82 += 1
            }
            guard row.code82 == 0 else { continue }
            if let start = zero, i - start == 31 {
                complete += 1
                let window = rows[(start + 1)..<i]
                let codes = window.filter(\.inBand82).map(\.code82).sorted()
                if codes.isEmpty { empty82 += 1 }
                if codes.count >= 5 {
                    let middle = codes.count / 2
                    medianSum += (Double(codes[(codes.count - 1) / 2]) + Double(codes[middle])) / 2
                    candidates += 1
                    // C22 proposed marker and rest context, not a physiological interpretation.
                    let marker = rows[start + 1].marker79
                    if rows[start].marker79 == 6, row.marker79 == 6, marker == 98 || marker == 178,
                       window.allSatisfy({ $0.marker79 == marker && $0.restCode == 2 }) {
                        withContext += 1
                    }
                    if rows[start].idle79, row.idle79,
                       window.allSatisfy({ $0.statusLayout && !$0.idle79 && !$0.saturationFlag && $0.restCode == 2 }) {
                        statusTransitions += 1
                    }
                }
                if let previousEnd, (1199...1200).contains(i - previousEnd) { pairs += 1 }
                previousEnd = i
            } else if let zero, i - zero > 1 {
                previousEnd = nil
            }
            zero = i
        }
        state2Skin.sort()
        let n = state2Skin.count
        let median = n == 0 ? nil : Double(Int(state2Skin[(n - 1) / 2]) + Int(state2Skin[n / 2])) / 200
        return Segment(complete: complete, candidates: candidates, periodicPairs: pairs,
                       withContext: withContext, statusTransitions: statusTransitions, skinCount: skinCount, empty82: empty82,
                       screenedSkinCount: screenedCount, eligible82: count82, ambiguous82: ambiguous82,
                       meanMedian82: candidates == 0 ? nil : medianSum / Double(candidates),
                       meanSkin: skinCount == 0 ? nil : skinSum / Double(skinCount),
                       perReading82: count82 == 0 ? nil : Double(total82) / Double(count82),
                       screenedSkin: screenedCount < 300 ? nil : Double(screenedTotal) / Double(screenedCount) / 100,
                       state2Rows: state2Rows, state2SkinCount: n, state2Count82: state2Count82,
                       otherCount82: count82 - state2Count82, state2MedianSkin: median,
                       state2Mean82: state2Count82 == 0 ? nil : Double(state2Total82) / Double(state2Count82))
    }
}

// The 50.41 END count sums data and event receipts. Neither arrival time nor
// the event's own sequence identifies a history transfer on the wire.
struct HistoryReceipts {
    enum EventSource { case unknown, historical, live }
    private(set) var records = 0, events = 0, unresolved = 0
    private var identities = Set<Data>()

    mutating func receive(_ f: ArraySlice<UInt8>, source: EventSource) {
        guard f.startIndex == 0, f.count >= 16 else { unresolved += 1; return }
        switch f[8] {
        case 47:
            records += 1
            guard f.count >= 24, identities.count < 4096 else { return }
            // Keep revision, raw index and seconds, even when rounded millisecond keys collide.
            identities.insert(Data([f[9]]) + f[11..<19])
        case 48, 50:
            guard source != .live else { return }
            guard source == .historical, f.count >= 24 else { unresolved += 1; return }
            let length = Int(f[18]) + 256 * Int(f[19])
            guard (0...3).contains(f.count - 24 - length),
                  f[(20 + length)..<(f.count - 4)].allSatisfy({ $0 == 0 })
            else { unresolved += 1; return }
            events += 1
            if identities.count < 4096 { identities.insert(Data(f[8..<18])) }
        default: break
        }
    }

    // Transport evidence only. A matching total cannot establish durable storage.
    func matches(_ hint: UInt32?) -> Bool {
        guard let hint, hint > 0, unresolved == 0 else { return false }
        return records + events == Int(hint) && identities.count == Int(hint)
    }
}

// B90. Observe inbound frames only, after StreamFrames verifies both checksums.
// A matched marker count says nothing about the official client's read position.
struct PassiveHistory {
    // B222. Legacy marker fields after StreamFrames. Sequence deltas are not record counts.
    struct Start {
        let sequence: UInt8
        let hardware: SIMD3<UInt32> // family, PCBA, optics
        let firmware: SIMD4<UInt32>
        let signalProcessor: SIMD3<UInt8>
    }

    struct End {
        let sequence: UInt8
        let count, trim, wrap: UInt32
    }

    private static func word(_ f: ArraySlice<UInt8>, _ i: Int) -> UInt32 {
        f[i..<(i + 4)].reversed().reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
    }

    static func startMetadata(_ f: ArraySlice<UInt8>) -> Start? {
        guard f.startIndex == 0, f.count == 52, f[8] == 49, f[10] == 1 else { return nil }
        return Start(sequence: f[9], hardware: SIMD3(word(f, 17), word(f, 21), word(f, 25)),
                     firmware: SIMD4(word(f, 29), word(f, 33), word(f, 37), word(f, 41)),
                     signalProcessor: SIMD3(f[45], f[46], f[47]))
    }

    static func endMetadata(_ f: ArraySlice<UInt8>) -> End? {
        guard f.startIndex == 0, f.count == 36, f[8] == 49, f[10] == 2 else { return nil }
        return End(sequence: f[9], count: word(f, 17), trim: word(f, 21), wrap: word(f, 25))
    }

    private var pending: HistoryReceipts?
    private(set) var events = 0, unresolvedEvents = 0
    private var rowLimit = 512
    private var optical = OpticalWindow(.stored)
    private(set) var starts = 0, ends = 0, countsMatched = 0, orphaned = 0, malformed = 0
    private(set) var total = 0, outside = 0, invalidRows = 0, overflow = 0
    private(set) var rows = [StoredSummary]()
    private var firstMS: Int?, lastMS: Int?
    private var historyChannel: Int?
    private var mixedChannels = false

    static func countHint(_ f: ArraySlice<UInt8>) -> UInt32? {
        endMetadata(f)?.count
    }

    mutating func receive(_ f: ArraySlice<UInt8>, ms: Int, channel: Int = 0,
                          eventSource: HistoryReceipts.EventSource = .unknown) {
        guard f.startIndex == 0, f.count >= 16 else { malformed += 1; return }
        // Separate notify routes have no shared ordering, even for START and END.
        let event = f[8] == 48 || f[8] == 50
        guard f[8] == 47 || f[8] == 49 || (event && pending != nil && eventSource != .live) else { return }
        if let historyChannel { mixedChannels = mixedChannels || historyChannel != channel }
        else { historyChannel = channel }
        switch f[8] {
        case 49:
            guard f.count >= 20 else { malformed += 1; return }
            switch f[10] {
            case 1:
                if pending != nil { orphaned += 1 }
                starts += 1
                pending = HistoryReceipts()
            case 2:
                ends += 1
                defer { pending = nil }
                guard let pending else { orphaned += 1; return }
                events += pending.events
                unresolvedEvents += pending.unresolved
                if pending.matches(Self.countHint(f)) { countsMatched += 1 }
            default: malformed += 1
            }
        case 47, 48, 50:
            pending?.receive(f, source: eventSource)
            guard !event else { return }
            total += 1
            if pending == nil { outside += 1 }
            if f[9] == 20 { optical.receive(f, channel: channel); return }
            guard f[9] == 18 else { return }
            guard let row = StoredSummary(f), row.seconds != 0, row.seconds != .max,
                  ms >= 0, ms >= (lastMS ?? 0) else { invalidRows += 1; return }
            guard rows.count < rowLimit else { overflow += 1; return }
            if firstMS == nil { firstMS = ms }
            lastMS = ms
            rows.append(row)
        default: break
        }
    }

    // One observed batch only. Do not join separate syncs, even when their keys touch.
    private func singleBatch(intact: Bool) -> Bool {
        intact && !mixedChannels && starts == 1 && ends == 1 && countsMatched == 1 && pending == nil &&
            outside == 0 && orphaned == 0 && malformed == 0 && overflow == 0 && invalidRows == 0
    }

    func orderedBurst(intact: Bool) -> Bool {
        singleBatch(intact: intact) && rows.count >= 2 &&
            zip(rows, rows.dropFirst()).allSatisfy { $1.follows($0) }
    }

    typealias Trace = [(channel: Int, ms: Int, fragment: Data)]

    // B157 synthetic markers only. Neither replay profile proves cursor safety or freshness.
    static func contiguousR18(_ trace: Trace) -> [StoredSummary]? {
        closedR18(trace, expectedFirmware: nil)?.rows
    }

    // B222. Bind versioned history to the expected recording firmware, not the current connection.
    static func versionedR18(_ trace: Trace, expectedFirmware: SIMD4<UInt32>) -> (start: Start, end: End, rows: [StoredSummary])? {
        guard let result = closedR18(trace, expectedFirmware: expectedFirmware),
              let start = result.start else { return nil }
        return (start, result.end, result.rows)
    }

    // B282. Two offline fragment sets from one bounded query on the same selected device.
    // Compare the full R18 bodies, including unassigned bytes. Never combine separate bursts.
    static func repeatedR18(_ first: Trace, _ second: Trace, expectedFirmware: SIMD4<UInt32>,
                            expectedSeconds: Range<UInt32>) -> [StoredSummary]? {
        guard let channel = first.first?.channel, (3...5).contains(channel),
              first.allSatisfy({ $0.channel == channel }), second.allSatisfy({ $0.channel == channel }),
              let end = first.last?.ms, let begin = second.first?.ms, end < begin,
              let a = closedR18(first, expectedFirmware: expectedFirmware),
              a.rows.count == expectedSeconds.count, a.rows.first?.seconds == expectedSeconds.lowerBound,
              a.rows.allSatisfy({ $0.fraction < 32768 }),
              let b = closedR18(second, expectedFirmware: expectedFirmware),
              let x = a.start, let y = b.start, x.hardware == y.hardware,
              x.signalProcessor == y.signalProcessor, a.end.trim == b.end.trim, a.end.wrap == b.end.wrap,
              a.bodies == b.bodies else { return nil }
        return a.rows
    }

    private static func closedR18(_ trace: Trace, expectedFirmware: SIMD4<UInt32>?) ->
        (start: Start?, end: End, rows: [StoredSummary], bodies: Data)? {
        var history = Self(), buffers = [Int: StreamFrames]()
        if expectedFirmware != nil { history.rowLimit = 600 }
        var bodies = Data()
        var start: Start?, end: End?
        var previousMS = 0
        for (channel, ms, fragment) in trace {
            guard ms >= previousMS else { return nil }
            previousMS = ms
            var ambiguous = false
            let valid = buffers[channel, default: StreamFrames()].receive(fragment) { f in
                switch (f[8], f[9], f[10], f.count) {
                case (47, 18, _, 124):
                    guard history.total < history.rowLimit else { ambiguous = true; return }
                    if expectedFirmware != nil { bodies.append(contentsOf: f[8..<120]) }
                case (49, 1, 1, 20) where expectedFirmware == nil: break
                case (49, _, 1, 52):
                    guard let expectedFirmware, let marker = startMetadata(f), marker.firmware == expectedFirmware,
                          expectedFirmware.x != 0, expectedFirmware.x != .max else { ambiguous = true; return }
                    start = marker
                case (49, _, 2, 36):
                    guard expectedFirmware != nil || f[9] == 1 else { ambiguous = true; return }
                    end = endMetadata(f)
                case (48, _, _, _), (50, _, _, _): break
                case (47, _, _, _), (49, _, _, _): ambiguous = true; return
                default: return
                }
                history.receive(f, ms: ms, channel: channel)
            }
            guard valid, !ambiguous else { return nil }
        }
        guard let end, history.orderedBurst(intact: !buffers.values.contains(where: \.partial)) else { return nil }
        return (start, end, history.rows, bodies)
    }

    // B108. Compare with the last eligible occurrence of each exact auxiliary pair.
    static func thermalReport(_ rows: [StoredSummary]) -> String {
        var previous = [SIMD2<Int16>: Int16]()
        var triples = 0, repeats = 0, changed = 0
        for row in rows {
            let values = row.thermalHypothesis
            guard values.auxA != nil, values.auxB != nil, values.skin != nil else { continue }
            triples += 1
            let pair = SIMD2(row.thermalA, row.thermalB)
            if let last = previous.updateValue(row.skinSigned, forKey: pair) {
                repeats += 1
                if last != row.skinSigned { changed += 1 }
            }
        }
        return " thermal triples/repeats/changed \(triples)/\(repeats)/\(changed)"
    }

    // B112. Compare five device seconds on each side. Ignore the ambiguous edge second.
    func wearReport(intact: Bool, off: UInt32, on: UInt32) -> [String] {
        guard orderedBurst(intact: intact), Int(on) - Int(off) > 10 else { return [] }
        func counts(_ side: ArraySlice<StoredSummary>) -> String {
            let zero = side.filter { $0.mean106 == 0 && $0.mean107 == 0 }.count
            let split = side.filter { ($0.mean106 == 0) != ($0.mean107 == 0) }.count
            let pulse = side.filter { $0.pulse == 0 }.count
            let skin = side.filter { $0.thermalHypothesis.skin != nil }.count
            let flags = (0...3).map { code in side.filter { $0.lowFlags == code }.count }
            return "\(zero)/\(split)/\(pulse)/\(skin) \(flags)"
        }
        return [("off", off), ("on", on)].compactMap { label, second in
            guard let i = rows.firstIndex(where: { $0.seconds == second }),
                  i >= 5, i + 5 < rows.count else { return nil }
            return "R18 \(label) zero baselines/split/zero pulse/skin in range [low flags] " +
                "before \(counts(rows[(i-5)..<i])) after \(counts(rows[(i+1)...(i+5)]))"
        }
    }

    func report(intact: Bool) -> String {
        var result = "markers start/end/matched \(starts)/\(ends)/\(countsMatched) pending \(pending != nil)"
        result += " orphan/malformed \(orphaned)/\(malformed) records/outside \(total)/\(outside)"
        result += " events/uncertain \(events)/\(unresolvedEvents)"
        result += " R18 parsed/invalid/overflow \(rows.count)/\(invalidRows)/\(overflow)"
        let ordered = orderedBurst(intact: intact)
        result += " mixed history channels \(mixedChannels) ordered burst \(ordered)"
        if ordered { result += Self.thermalReport(rows) }
        if let detail = optical.report(intact: singleBatch(intact: intact)) { result += " " + detail }
        if !mixedChannels, let firstMS, let lastMS {
            result += " first ms \(firstMS) arrival span ms \(lastMS-firstMS)" + StoredSummary.fieldReport(rows)
        }
        return result
    }
}

// B42/B74/B75. Only the R22 profile observed in the public replays.
private func storedTag(_ frame: ArraySlice<UInt8>) -> UInt8? {
    guard frame.startIndex == 0, frame.count == 188, frame[8] == 47, frame[9] == 22,
          frame[10] == 0x80, frame[22] == 0 else { return nil }
    return frame[21]
}

// B74. Tag 6 has no optical windows. Exclude the eight-byte tail.
func storedAcceleration(_ frame: ArraySlice<UInt8>) -> [SIMD3<Int16>]? {
    guard storedTag(frame) == 6, frame[23..<26].allSatisfy({ $0 == 0 }) else { return nil }
    func signed(_ i: Int) -> Int16 { Int16(bitPattern: UInt16(frame[i]) | UInt16(frame[i + 1]) << 8) }
    return stride(from: 26, to: 76, by: 2).map { SIMD3(signed($0), signed($0 + 50), signed($0 + 100)) }
}

// B40/B42. Only for complete inbound frames already checked by StreamFrames.
enum StoredOptical {
    private static func wide(_ frame: ArraySlice<UInt8>, _ i: Int) -> UInt32 {
        frame[i..<(i + 4)].reversed().reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
    }

    // A saturated difference makes every subsequent sum ambiguous.
    private static func prefix(_ frame: ArraySlice<UInt8>, at p: Int) -> [Int64] {
        ResearchRecord.Column(frame, at: p, samples: 25).prefix
    }

    static func window(_ frame: ArraySlice<UInt8>, allowPartial: Bool = false) -> [Int64]? {
        guard frame.startIndex == 0, frame.count == 88, frame[8] == 47,
              frame[9] == 26, frame[83] == 0 else { return nil }
        let codes = prefix(frame, at: 23)
        return codes.count == 25 || allowPartial ? codes : nil
    }

    // B72. Compare within a single replay only. Reject a missing key before testing shared fields.
    static func compare(_ frame: ArraySlice<UInt8>, with row: StoredSummary)
        -> (motion: Bool, status: Bool, flags: Bool)? {
        guard row.seconds != 0, row.seconds != .max, row.motionCandidate != nil,
              window(frame) != nil, wide(frame, 11) == row.index, wide(frame, 15) == row.seconds
        else { return nil }
        let status = UInt16(frame[79]) | UInt16(frame[80]) << 8
        return (wide(frame, 75) == row.motion41.bitPattern, status == row.status75, frame[81] & 3 == row.lowFlags)
    }

    // B52/B75. Require a stop after 24 deltas and an unused zero tail.
    static func single(_ frame: ArraySlice<UInt8>) -> [Int64]? {
        guard let tag = storedTag(frame), [1, 2, 4].contains(tag),
              frame[75] == 0, frame[76] == 128, frame[77..<125].allSatisfy({ $0 == 0 }) else { return nil }
        let codes = prefix(frame, at: 23)
        return codes.count == 25 ? codes : nil
    }

    // B75. Tag 5 carries an older record. The tail starting at 91 can be stale.
    static func delayed(_ frame: ArraySlice<UInt8>) -> (seconds: UInt32, carrier: UInt32, codes: [Int64])? {
        guard storedTag(frame) == 5 else { return nil }
        let seconds = wide(frame, 23), carrier = wide(frame, 15)
        guard seconds > 0, seconds < carrier, carrier < .max else { return nil }
        let codes = prefix(frame, at: 31)
        return codes.count == 25 ? (seconds, carrier, codes) : nil
    }

    // B75. A fully reconstructed column can be flat at the converter limit.
    static func fullAndVarying(_ codes: [Int64], count: Int = 25) -> Bool {
        codes.count == count && codes.allSatisfy { (-524287...524286).contains($0) }
            && codes.contains { $0 != codes[0] }
    }

    // The rate flag alone cannot distinguish the public replay assumption from 50.41.1.0.
    enum PairLayout { case commonPrefix, maverick504110, legacy25 }
    struct Pair {
        let a, b: [Int64]
        let layout: PairLayout
        var fullAndVarying: Bool {
            let count = layout == .legacy25 ? 25 : 24
            return StoredOptical.fullAndVarying(a, count: count) && StoredOptical.fullAndVarying(b, count: count)
        }
    }

    static func pair(_ frame: ArraySlice<UInt8>, layout: PairLayout = .commonPrefix) -> Pair? {
        guard layout == .maverick504110 || storedTag(frame) == 3 else { return nil }
        if layout == .legacy25 {
            return Pair(a: prefix(frame, at: 23), b: prefix(frame, at: 75), layout: layout)
        }
        guard let row = ResearchRecord(frame), row.subtype == 3, row.optical.count == 2 else { return nil }
        return Pair(a: row.optical[0].prefix, b: row.optical[1].prefix, layout: layout)
    }
}
