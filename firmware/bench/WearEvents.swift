import Foundation

// B214. Legacy event 17 after StreamFrames. The event name provides no
// evidence about body layout, units, sensor location or wearer contact.
struct TemperatureLevelEvent {
    let seconds: UInt32
    let size: Int

    init?(_ frame: ArraySlice<UInt8>) {
        guard frame.startIndex == 0, frame.count >= 24, frame.count.isMultiple(of: 4),
              frame[8] == 48, frame[10] == 17, frame[11] == 0 else { return nil }
        size = Int(frame[18]) + 256 * Int(frame[19])
        guard (0...3).contains(frame.count - 24 - size),
              frame[(20 + size)..<(frame.count - 4)].allSatisfy({ $0 == 0 }) else { return nil }
        seconds = frame[12..<16].reversed().reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
        guard seconds != 0, seconds != .max else { return nil }
    }
}

// B21. Input is one complete inbound frame checked by StreamFrames.
// Interpret only the proposed revision, without exposing any raw payload.
struct WearEvent {
    let previous, next, thermal: UInt8
    let duration: UInt16
    let seconds: UInt32

    // B45. Both endpoints may be clamped. An interior code can occur off wrist.
    var thermalHypothesis: Double? {
        (1...254).contains(thermal) ? 10 + Double(thermal) / 8 : nil
    }

    init?(_ frame: ArraySlice<UInt8>) {
        guard frame.startIndex == 0, frame.count == 56, frame[8] == 48,
              frame[10] == 120, frame[11] == 0, frame[18] == 32, frame[19] == 0,
              frame[20] == 1, frame[21] <= 3, frame[22] <= 3 else { return nil }
        let time = frame[12..<16].reversed().reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
        guard time != 0 && time != .max else { return nil }
        seconds = time
        previous = frame[21]
        next = frame[22]
        duration = UInt16(frame[24]) | UInt16(frame[25]) << 8
        thermal = frame[48]
    }
}

// B70. Replay only, after inbound CRC checks. Ignore all identity fields.
struct HelloSnapshot {
    struct Clock: Equatable {
        let seconds: UInt32
        let subseconds: UInt16
    }
    let firmware: String
    let levelTenths: UInt32?
    let chargeFlag: UInt8?
    // B349. Preserve the device clock convention without asserting clock accuracy.
    let clock: Clock?
    // B203. Only legacy GET_HELLO rev 3. Reject unknown states instead of inferring contact.
    let reportedBroadcast, reportedOnBody: Bool?

    init?(_ frame: ArraySlice<UInt8>, expectedSequence: UInt8) {
        guard frame.startIndex == 0, frame.count == 128, frame[8] == 36,
              frame[10] == 145, frame[11] == expectedSequence, frame[12] == 1,
              frame[13] == 3, frame[104] == 50 else { return nil }
        func wide(_ i: Int) -> UInt32 {
            frame[i..<(i + 4)].reversed().reduce(0) { ($0 << 8) | UInt32($1) }
        }
        func binary(_ i: Int) -> UInt8? { frame[i] <= 1 ? frame[i] : nil }
        firmware = "\(frame[104]).\(frame[105]).\(frame[106]).\(wide(107))"
        let level = wide(14)
        levelTenths = level <= 1000 ? level : nil
        chargeFlag = binary(18)
        let seconds = wide(19), subseconds = wide(23)
        clock = seconds != 0 && seconds != .max && subseconds < 32768
            ? Clock(seconds: seconds, subseconds: UInt16(subseconds)) : nil
        reportedBroadcast = binary(114).map { $0 == 1 }
        reportedOnBody = binary(115).map { $0 == 1 }
    }
}

// B43. Volunteered event bodies only. A pack flag cannot establish charging current.
enum BandStatus: Equatable {
    case level(tenths: UInt32, millivolts: UInt32?, field9: UInt8, chargeCode: UInt8)
    case condition(pages: UInt32, fillTenths: UInt16, levelTenths: UInt16, flash: UInt8, flag: UInt8, wrist: UInt8)
    case gauge(current: Int16, average: Int16, thermalA: UInt16, thermalB: UInt16, remaining: UInt16)
    case charger(status: UInt8, flag: UInt8?)
    // B145. A zero code can also occur with no pack. Never infer attachment or current.
    case accessoryLevel(tenths: UInt16)

    static func decode(_ event: UInt8, body: ArraySlice<UInt8>) -> Self? {
        let p = body.startIndex
        func word(_ i: Int) -> UInt16 { UInt16(body[p + i]) | UInt16(body[p + i + 1]) << 8 }
        func wide(_ i: Int) -> UInt32 { UInt32(word(i)) | UInt32(word(i + 2)) << 16 }
        switch event {
        case 3:
            guard (19...20).contains(body.count), body[p] == 2, body[p + 10] <= 1,
                  wide(1) <= 1000, body[p + 9] <= 1 else { return nil }
            let mv = wide(5)
            return .level(tenths: wide(1), millivolts: (2500...4500).contains(mv) ? mv : nil,
                          field9: body[p + 9], chargeCode: body[p + 10])
        case 29:
            // Some reports include a terminal zero in the published body.
            guard body.count == 11 || (body.count == 12 && body.last == 0),
                  word(4) <= 1000, word(6) <= 1000, body[p + 9] <= 2 else { return nil }
            return .condition(pages: wide(0), fillTenths: word(4), levelTenths: word(6),
                              flash: body[p + 8], flag: body[p + 9], wrist: body[p + 10])
        case 63:
            guard body.count == 12, body[p] == 3, body[p + 11] == 0 else { return nil }
            return .gauge(current: Int16(bitPattern: word(1)), average: Int16(bitPattern: word(3)),
                          thermalA: word(5), thermalB: word(7), remaining: word(9))
        case 109:
            // Ignore the identity-bearing bytes. Only the reported 28-byte revision is scoped.
            guard body.count == 28, body[p] == 1, word(23) <= 1000 else { return nil }
            return .accessoryLevel(tenths: word(23))
        case 110:
            guard body.count == 8, body[p] == 1, body[p + 2] <= 1 else { return nil }
            return .charger(status: body[p + 3], flag: body[p + 2])
        case 117:
            guard body.count == 4, body[p] == 1 else { return nil }
            return .charger(status: body[p + 1], flag: nil)
        default: return nil
        }
    }
}

// B295. Legacy condition event 29. These are Android's projections, not
// independent evidence of charging, skin contact or retrievable history.
struct ConditionReading {
    let levelTenths: UInt16
    let chargingCode, wristCode: UInt8
    let backlog: (pages: UInt32, fillTenths: UInt16, flash: UInt8)?
    var androidBatteryPercent: UInt8 { UInt8(levelTenths / 10) }
    var androidOnBody: Bool { wristCode == 1 }

    // B321. Offline only, after independent Rev2 framing and integrity checks.
    // The Android condition readers give no charge or storage meaning to adjacent bytes.
    static func rev2(_ payload: ArraySlice<UInt8>) -> (levelTenths: UInt16, wristCode: UInt8)? {
        let p = payload.startIndex
        func word(_ i: Int) -> UInt16 { UInt16(payload[p + i]) | UInt16(payload[p + i + 1]) << 8 }
        guard payload.count >= 35, payload[p + 1] == 66 || payload[p + 1] == 68,
              word(17) == 10, word(20) == 29, word(30) <= 1000 else { return nil }
        return (word(30), payload[p + 34])
    }

    init?(body: ArraySlice<UInt8>) {
        guard case let .condition(pages, fill, level, flash, charge, wrist) = BandStatus.decode(29, body: body)
        else { return nil }
        levelTenths = level
        chargingCode = charge
        wristCode = wrist
        backlog = (pages, fill, flash)
    }

    // B236 retained only these four bytes, with a distinct archive channel.
    init?(legacy: ArraySlice<UInt8>) {
        guard legacy.count == 4 else { return nil }
        let p = legacy.startIndex
        levelTenths = UInt16(legacy[p]) | UInt16(legacy[p + 1]) << 8
        chargingCode = legacy[p + 2]
        wristCode = legacy[p + 3]
        guard levelTenths <= 1000, chargingCode <= 2 else { return nil }
        backlog = nil
    }
}

// B106. Host arrival time only. Keep vendor and HRS packets separate, in original
// order. Never enter stored rows into this comparison or print the actual words.
struct IntervalComparison {
    private struct Packet {
        let ms: Int
        let rate: UInt16?
        let words: [UInt16]
    }
    private var hrs = [Packet](), compact = [Packet]()
    private static let limit = 400 // Includes baseline and release around the 310 s B204 trial.
    private var channel: Int?
    private var lastSecond: UInt32?
    private var invalid = false

    mutating func receive(_ reading: HeartRate?, ms: Int) {
        guard let reading, (0...(Self.limit * 1000)).contains(ms), ms > (hrs.last?.ms ?? -1), hrs.count < Self.limit else {
            invalid = true
            return
        }
        hrs.append(Packet(ms: ms, rate: reading.contact == false || reading.bpm == 0 ? nil : reading.bpm,
                          words: reading.contact == false ? [] : reading.rrTicks))
    }

    mutating func receive(_ frame: ArraySlice<UInt8>, ms: Int, channel: Int) {
        guard let sample = CompactReport(frame), case let .pulse(seconds, _, rate, words, _) = sample, rate > 0,
              self.channel == nil || self.channel == channel, seconds > (lastSecond ?? 0),
              (0...(Self.limit * 1000)).contains(ms), ms > (compact.last?.ms ?? -1), compact.count < Self.limit else {
            invalid = true
            return
        }
        self.channel = channel
        lastSecond = seconds
        compact.append(Packet(ms: ms, rate: sample.reportedOnBody == true ? UInt16(rate) : nil, words: words))
    }

    struct Counts: Equatable {
        var paired = 0, comparable = 0, identical = 0, hrsScaled = 0, compactScaled = 0
        var ratePairs = 0, equalRates = 0
    }

    // Match by time before inspecting values. Empty and rejected-contact packets
    // can make a time match ambiguous even though they cannot supply an interval.
    func counts(lag: Int, intact: Bool) -> Counts? {
        guard intact, !invalid, !hrs.isEmpty, !compact.isEmpty, [-1000, 0, 1000].contains(lag) else { return nil }
        func near(_ h: Packet, _ c: Packet) -> Bool { abs(c.ms - h.ms - lag) <= 250 }
        func converted(_ words: [UInt16]) -> [UInt16] {
            words.map { UInt16((Int($0) * 1000 + 512) / 1024) }
        }
        var result = Counts()
        for h in hrs {
            let matches = compact.filter { near(h, $0) }
            guard matches.count == 1, let c = matches.first, hrs.filter({ near($0, c) }).count == 1 else { continue }
            result.paired += 1
            if let a = h.rate, let b = c.rate {
                result.ratePairs += 1
                if a == b { result.equalRates += 1 }
            }
            guard !h.words.isEmpty, h.words.count == c.words.count,
                  (h.words + c.words).allSatisfy({ $0 > 0 && $0 < .max }) else { continue }
            result.comparable += 1
            if h.words == c.words { result.identical += 1 }
            if converted(h.words) == c.words { result.hrsScaled += 1 }
            if converted(c.words) == h.words { result.compactScaled += 1 }
        }
        return result
    }

    func report(intact: Bool) -> [String] {
        [-1000, 0, 1000].compactMap { lag in
            guard let c = counts(lag: lag, intact: intact) else { return nil }
            return "HR equal/comparable \(c.equalRates)/\(c.ratePairs) RR compact minus HR ms \(lag) paired/comparable/equal/HRS scaled/compact scaled \(c.paired)/\(c.comparable)/\(c.identical)/\(c.hrsScaled)/\(c.compactScaled)"
        }
    }
}

struct WearEvents {
    // Cumulative snapshots share this identity only within one observation.
    private final class Observation {}
    private let observation = Observation()
    private(set) var wristOn = 0, wristOff = 0, invalidEnvelope = 0
    private(set) var hrAtReturn: Int?
    private var edge: (code: Int, seconds: UInt32, ms: Int)?
    private(set) var edgeErrors = 0, matchedIntervals = 0
    private var last: WearEvent?
    private var lastMS = 0
    private(set) var changes = 0, backwards = 0, chainBreaks = 0, clockErrors = 0
    private(set) var lastThermal: UInt8?
    private(set) var off = 0, returning = 0, confirmed = 0, interior = 0
    private(set) var total = 0, candidates = 0, rejected = 0, power = 0, charger = 0
    private(set) var event17 = 0, event111 = 0
    private(set) var levels = 0, conditions = 0, rejectedStatus = 0
    private(set) var accessoryReports = 0, rejectedAccessories = 0
    private(set) var matchedPower = 0, offWithThermal = 0
    private(set) var pulseReports = 0, intervalWords = 0, stepReports = 0, stepPairs = 0, compactErrors = 0
    private var lastStep: CompactReport?
    private var lastLevel: UInt32?, lastGauge: UInt32?, lastPowerPair: UInt32?
    private(set) var hr = 0, invalidHR = 0, rrPackets = 0, rrWords = 0
    private(set) var rrBatches = 0, rrRises = 0, rrFalls = 0, rrTies = 0
    private(set) var detected = 0, absent = 0, positivePairs = 0
    private var lastPositiveMS: Int?

    // B69. Two adjacent positive HRS flags do not verify fit between readings.
    mutating func control(_ reading: HeartRate?, ms: Int) {
        guard let reading else { invalidHR += 1; lastPositiveMS = nil; return }
        hr += 1
        let intervals = reading.rrTicks.count
        if intervals > 0 { rrPackets += 1; rrWords += intervals }
        // B88. Compare only contiguous words in one packet. Sorting would erase evidence.
        if intervals > 1 {
            rrBatches += 1
            for (a, b) in zip(reading.rrTicks, reading.rrTicks.dropFirst()) {
                if a < b { rrRises += 1 }
                else if a > b { rrFalls += 1 }
                else { rrTies += 1 }
            }
        }
        if reading.contact == false { absent += 1 }
        guard reading.contact == true else { lastPositiveMS = nil; return }
        detected += 1
        guard ms >= 0 else { lastPositiveMS = nil; return }
        if let previous = lastPositiveMS {
            guard ms > previous else { lastPositiveMS = nil; return }
            if ms - previous <= 2000 { positivePairs += 1 }
        }
        lastPositiveMS = ms
    }

    static func batteryPercent(_ data: Data?) -> UInt8? {
        guard let data, data.count == 1, let level = data.first, level <= 100 else { return nil }
        return level
    }

    // B153. Only bounded Device Information strings from the current read are eligible.
    static func identityText(_ data: Data?) -> String? {
        guard let data, data.count <= 32, let text = String(data: data, encoding: .ascii) else { return nil }
        let value = text.trimmingCharacters(in: CharacterSet(charactersIn: " \0\r\n\t"))
        guard !value.isEmpty, value.utf8.allSatisfy({ (32...126).contains($0) }) else { return nil }
        return value
    }

    // B384. Never print an arbitrary string supplied by a peripheral.
    static func matchesManufacturer(_ data: Data?) -> Bool {
        identityText(data)?.uppercased() == "WHOOP INC."
    }

    // B59/B115. Only explicitly selected updated modes can use this exact revision.
    static func eligible(_ version: String, hardware: String, recheck: Bool) -> Bool {
        if recheck { return version == "50.44.1.0" && hardware == "WS50_r03" }
        return version == "50.37.1.0"
    }

    mutating func receive(_ frame: ArraySlice<UInt8>, ms: Int) {
        guard frame.startIndex == 0, frame.count >= 9 else { return }
        if frame[8] == 40 || frame[8] == 41 {
            let report = CompactReport(frame)
            switch report {
            case let .pulse(_, _, _, intervals, _):
                pulseReports += 1
                intervalWords += intervals.count
            case .steps:
                stepReports += 1
                if let lastStep, report?.counterRise(after: lastStep) != nil { stepPairs += 1 }
                lastStep = report
            case nil:
                compactErrors += 1
                if frame[8] == 41 { lastStep = nil }
            }
            return
        }
        guard frame[8] == 48 else { return }
        total += 1
        guard frame.count >= 24, frame.count.isMultiple(of: 4) else {
            lastPositiveMS = nil
            invalidEnvelope += 1
            return
        }
        if [9, 10, 120].contains(frame[10]) { lastPositiveMS = nil }
        let size = Int(frame[18]) + 256 * Int(frame[19])
        guard (0...3).contains(frame.count - 24 - size),
              frame[(20 + size)..<(frame.count - 4)].allSatisfy({ $0 == 0 }) else {
            lastPositiveMS = nil
            invalidEnvelope += 1
            return
        }
        guard frame[11] == 0 else { return }
        let seconds = frame[12..<16].reversed().reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
        if [3, 29, 63, 109, 110, 117].contains(frame[10]) {
            switch BandStatus.decode(frame[10], body: frame[20..<(20 + size)]) {
            // B236. New comparison shapes cannot qualify an older B44 trial.
            case .level(_, _, _, 1), .condition(_, _, _, _, 2, _): rejectedStatus += 1; return
            case .level: levels += 1; lastLevel = seconds
            case .gauge: power += 1; lastGauge = seconds
            case .condition: conditions += 1; return
            case .charger: charger += 1; return
            case .accessoryLevel: accessoryReports += 1; return
            case nil where frame[10] == 109: rejectedAccessories += 1; return
            case nil: rejectedStatus += 1; return
            }
            // Count exact device-second matches in either order, once per increasing second.
            if seconds > (lastPowerPair ?? 0), seconds < .max, lastLevel == seconds, lastGauge == seconds {
                matchedPower += 1
                lastPowerPair = seconds
            }
            return
        }
        // Conflicting public temperature labels. Count payloads only, never infer a reading.
        if size > 0 && frame[10] == 17 { event17 += 1 }
        if size > 0 && frame[10] == 111 { event111 += 1 }
        if frame[10] == 9 || frame[10] == 10 {
            let code = Int(frame[10])
            // Only the empty-body variant has been observed on the selected firmware.
            guard size == 0, seconds > 0, seconds < .max else { edgeErrors += 1; return }
            if code == 9 {
                wristOn += 1
                hrAtReturn = hr
            } else { wristOff += 1 }
            if let edge {
                let dt = (Int(seconds) - Int(edge.seconds)) * 1000
                if code == edge.code || dt <= 0 || ms <= edge.ms || abs(dt - (ms - edge.ms)) > 3000 {
                    edgeErrors += 1
                } else { matchedIntervals += 1 }
            }
            edge = (code, seconds, ms)
        }
        guard frame[10] == 120 else { return }
        guard let event = WearEvent(frame) else { rejected += 1; return }
        if let last {
            if event.seconds < last.seconds || ms < lastMS ||
               (event.seconds == last.seconds && last.previous == event.previous && last.next == event.next) {
                backwards += 1
                return
            }
            if last.next != event.previous { chainBreaks += 1 }
            if abs((Int(event.seconds) - Int(last.seconds)) * 1000 - (ms - lastMS)) > 3000 {
                clockErrors += 1
            }
        }
        candidates += 1
        if event.previous == 2 && event.next == 3 { off += 1 }
        if event.previous == 3 && event.next == 1 { returning += 1 }
        if event.previous == 1 && event.next == 2 { confirmed += 1 }
        if event.thermalHypothesis != nil {
            interior += 1
            if event.next == 3 { offWithThermal += 1 }
            if let lastThermal, event.thermal != lastThermal { changes += 1 }
            lastThermal = event.thermal
        } else { lastThermal = nil }
        last = event
        lastMS = ms
    }

    func statusObserved(in window: DeliveryWindow, elapsed: Int) -> Bool {
        elapsed >= 620000 && invalidEnvelope == 0 && rejectedStatus == 0 &&
            levels + conditions > 0 && window.matches([], elapsed: elapsed)
    }

    // Compare cumulative snapshots from the same uninterrupted connection.
    // The operator's independent labels are still required to assign meaning.
    func matchesTransition(baseline: Self, removal: Self) -> Bool {
        guard baseline.observation === observation, removal.observation === observation,
              let hrAtReturn else { return false }
        return baseline.hr >= 10 && baseline.wristOff == 0 && baseline.wristOn == 0 &&
            removal.hr >= baseline.hr && removal.wristOff == 1 && removal.wristOn == 0 &&
            wristOff == 1 && wristOn == 1 && matchedIntervals == 1 && hrAtReturn >= removal.hr &&
            hr - hrAtReturn >= 20 && invalidEnvelope == 0 && edgeErrors == 0
    }

    // B112. Only expose a matched device-clock pair within the current observation.
    func transitionSeconds(baseline: Self, removal: Self) -> (off: UInt32, on: UInt32)? {
        guard matchesTransition(baseline: baseline, removal: removal),
              let off = removal.edge, off.code == 10, let on = edge, on.code == 9,
              off.seconds < on.seconds else { return nil }
        return (off.seconds, on.seconds)
    }

    var report: String {
        "HR \(hr) contactSupported \(detected + absent) detected/absent/unsupported " +
        "\(detected)/\(absent)/\(hr - detected - absent) positivePairs \(positivePairs) " +
        "HRS total/invalid/withoutRR/withRR/multiple \(hr + invalidHR)/\(invalidHR)/\(hr - rrPackets)/\(rrPackets)/\(rrBatches) " +
        "events \(total) invalidEnvelope \(invalidEnvelope) " +
        "wristOff \(wristOff) wristOn \(wristOn) matchedIntervals \(matchedIntervals) edgeErrors \(edgeErrors) " +
        "wear \(candidates) rejected \(rejected) " +
        "off \(off) returning \(returning) confirmed \(confirmed) repeatOrBack \(backwards) " +
        "chainBreaks \(chainBreaks) clockErrors \(clockErrors) interiorThermal \(interior) " +
        "thermalChanges \(changes) thermalToState3 \(offWithThermal) gauge \(power) " +
        "sameSecondLevelGauge \(matchedPower) chargingEvents \(charger) " +
        "accessory/rejected \(accessoryReports)/\(rejectedAccessories) " +
        "nonempty events 17/111 \(event17)/\(event111) " +
        "level/condition/rejected \(levels)/\(conditions)/\(rejectedStatus) " +
        "compact pulse/words/steps/comparablePairs/rejected \(pulseReports)/\(intervalWords)/\(stepReports)/\(stepPairs)/\(compactErrors)"
    }
}
