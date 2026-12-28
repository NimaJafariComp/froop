import Foundation
import CoreBluetooth
import CryptoKit
import zlib

/// EXP-07, C09/C22. One instance per characteristic and connection. No payload output.
struct NotificationAudit {
    private var fragment: [UInt8] = []
    enum Rejection: Int, CaseIterable { case size, prefix, length, headerCRC, payloadCRC }
    static let rejectionLabels = "size prefix length headerCRC payloadCRC"
    private(set) var rejections = [Int](repeating: 0, count: Rejection.allCases.count)
    var rejected: Int { rejections.reduce(0, +) }
    var rejectionSummary: String { rejections.map(String.init).joined(separator: " ") }
    private(set) var valid = 0
    private(set) var inbound = 0
    private(set) var rawType = 0
    private(set) var historyType = 0
    private(set) var rawLayouts = LayoutCounts()
    private(set) var historyLayouts = LayoutCounts()
    private(set) var eventType = 0
    private(set) var sizedEvents = 0
    private(set) var nearClock = 0
    private(set) var consoleType = 0
    private(set) var otherType = 0
    var partial: Bool { !fragment.isEmpty }

    mutating func receive(_ bytes: Data, at receipt: Date = .now,
                          reply: (ArraySlice<UInt8>) -> Void = { _ in }) {
        // These are observer resource limits, not a claim about device capabilities.
        guard (1...512).contains(bytes.count) else { return reject(.size) }
        fragment.append(contentsOf: bytes)
        while !fragment.isEmpty {
            guard fragment[0] == 0xaa, fragment.count == 1 || fragment[1] == 1 else { return reject(.prefix) }
            guard fragment.count >= 8 else { return }
            let length = 8 + Int(fragment[2]) + (Int(fragment[3]) << 8)
            guard (14...8192).contains(length) else { return reject(.length) }
            guard Self.headerCRC(fragment.prefix(6)) == UInt16(fragment[6]) | (UInt16(fragment[7]) << 8)
            else { return reject(.headerCRC) }
            guard fragment.count >= length else { return }
            let checksum = fragment.withUnsafeBufferPointer {
                UInt32(truncatingIfNeeded: crc32(0, $0.baseAddress?.advanced(by: 8), UInt32(length - 12)))
            }
            let trailer = fragment[(length - 4)..<length].reversed().reduce(UInt32.zero) {
                ($0 << 8) | UInt32($1)
            }
            guard checksum == trailer else { return reject(.payloadCRC) }
            valid += 1
            if fragment[4] == 1 && fragment[5] == 0 {
                inbound += 1
                switch fragment[8] {
                case 0x24:
                    otherType += 1
                    reply(fragment.prefix(length))
                case 0x2b:
                    rawType += 1
                    rawLayouts.count(fragment.prefix(length))
                case 0x2f:
                    historyType += 1
                    historyLayouts.count(fragment.prefix(length))
                case 0x30:
                    eventType += 1
                    checkEvent(length: length, receipt: receipt)
                case 0x32: consoleType += 1
                default: otherType += 1
                }
            }
            fragment.removeFirst(length)
        }
    }

    // C22 and C23 disagree about other fields. Only compare shape and clock proximity.
    private mutating func checkEvent(length: Int, receipt: Date) {
        guard length >= 24, length.isMultiple(of: 4) else { return }
        let body = Int(fragment[18]) + (Int(fragment[19]) << 8)
        guard (0...3).contains(length - 24 - body),
              fragment[(20 + body)..<(length - 4)].allSatisfy({ $0 == 0 }) else { return }
        sizedEvents += 1
        let seconds = fragment[12..<16].reversed().reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
        if abs(receipt.timeIntervalSince1970 - Double(seconds)) <= 60 { nearClock += 1 }
    }

    private mutating func reject(_ category: Rejection) {
        // Discard the damaged buffer. Never search private content for embedded frames.
        fragment.removeAll()
        rawLayouts.cadence.discontinuity()
        historyLayouts.cadence.discontinuity()
        historyLayouts.order.discontinuity()
        rejections[category.rawValue] += 1
    }

    private static func headerCRC(_ bytes: ArraySlice<UInt8>) -> UInt16 {
        var value: UInt16 = 0xffff
        for byte in bytes {
            value ^= UInt16(byte)
            for _ in 0..<8 { value = (value >> 1) ^ (value & 1 == 1 ? 0xa001 : 0) }
        }
        return value
    }
}

/// EXP-07, C22/C28/C29. Input is one complete, checksum-checked inbound frame.
/// These are candidate wire codes. No physical units or per-sample clock assumed.
enum CandidateRecord {
    struct DeltaColumn {
        let anchor: Int32
        let deltas: [Int16]
        let prefix: [Int64]
        let rails: Int
        var clipped: Bool { rails != 0 }

        // Callers have checked the fixed frame size and chosen a bounded layout.
        init(_ frame: ArraySlice<UInt8>, at offset: Int, samples: Int) {
            anchor = frame[offset..<(offset + 4)].reversed().reduce(Int32.zero) { $0 << 8 | Int32($1) }
            deltas = (0..<(samples - 1)).map { slot in
                let i = offset + 4 + 2 * slot
                return Int16(bitPattern: UInt16(frame[i]) | UInt16(frame[i + 1]) << 8)
            }
            // Count every ambiguous delta, even after the first one ends the usable prefix.
            rails = deltas.reduce(0) { $0 + ($1 == .max || $1 == .min ? 1 : 0) }
            let domain: ClosedRange<Int64> = -524288...524287
            var code = Int64(anchor)
            var codes = domain.contains(code) ? [code] : []
            for delta in deltas {
                guard !codes.isEmpty, delta != .min, delta != .max else { break }
                code += Int64(delta)
                guard domain.contains(code) else { break }
                codes.append(code)
            }
            prefix = codes
        }
    }

    struct OpticalBlock {
        static let offsets = [26, 448, 870, 1292, 1714]
        struct Slot {
            let source: UInt8
            let detector: UInt8
            let samples: [Int32]
        }
        let configuration: UInt8
        let a, b: Slot
    }

    case rawECG([Int32])
    case filteredECG([Int16])
    case summary(index: UInt32, seconds: UInt32, motion: Float, counter: UInt16)
    case liveR20Shape(populated: Bool)
    case opticalBlocks([OpticalBlock])
    case motion(acceleration: [SIMD3<Int16>], gyro: [SIMD3<Int16>])
    case optical(codes: [Int64], burst: UInt16, deltaRails: Int)
    case mismatch, unknown

    static func decode(_ frame: ArraySlice<UInt8>) -> Self {
        guard frame.startIndex == 0, frame.count >= 14,
              frame[8] == 0x2b || frame[8] == 0x2f else { return .unknown }
        func word(_ i: Int) -> UInt16 { UInt16(frame[i]) | (UInt16(frame[i + 1]) << 8) }
        func signed(_ i: Int) -> Int16 { Int16(bitPattern: word(i)) }
        func wide(_ i: Int) -> UInt32 { UInt32(word(i)) | (UInt32(word(i + 2)) << 16) }

        switch frame[9] {
        case 16:
            guard frame.count == 1584, (1...500).contains(word(32)), frame[1534] <= 11,
                  frame[1579] == 0 else { return .mismatch }
            return .rawECG((0..<Int(word(32))).map { slot in
                let i = 34 + 3 * slot
                // The two low bits precede the high and low octets. Flags are separate.
                let high = Int32(frame[i] & 3) << 16
                let value = high | (Int32(frame[i + 1]) << 8) | Int32(frame[i + 2])
                return value >= 131072 ? value - 262144 : value
            })
        case 17:
            guard frame.count == 240, (1...100).contains(word(32)), word(234) == 0 else { return .mismatch }
            return .filteredECG((0..<Int(word(32))).map { signed(34 + 2 * $0) })
        case 18 where frame[8] == 0x2f:
            guard frame.count == 124, frame[23] <= 4 else { return .mismatch }
            let motion = Float(bitPattern: wide(41))
            guard motion.isFinite else { return .mismatch }
            return .summary(index: wide(11), seconds: wide(15), motion: motion, counter: word(57))
        case 20:
            // Each count is preceded by a configuration byte. Only the final tail is padding.
            guard frame.count == 2140, frame[2135] == 0,
                  OpticalBlock.offsets.allSatisfy({ frame[$0] <= 50 })
            else { return .mismatch }
            // C28 describes historical blocks only. Compare the live shape without decoding it.
            if frame[8] == 0x2b {
                return .liveR20Shape(populated: OpticalBlock.offsets.contains { frame[$0] != 0 })
            }
            var blocks: [OpticalBlock] = []
            for base in OpticalBlock.offsets {
                let count = Int(frame[base])
                // C28. The fourth block can switch sources. Preserve the two routes
                // per block and ignore undeclared slots in both fixed-width columns.
                func slot(_ offset: Int, source: Int, detector: Int) -> OpticalBlock.Slot {
                    let samples = (0..<count).map { Int32(bitPattern: wide(base + offset + 4 * $0)) }
                    return OpticalBlock.Slot(source: frame[base + source], detector: frame[base + detector],
                                             samples: samples)
                }
                blocks.append(OpticalBlock(configuration: frame[base - 1],
                                           a: slot(21, source: 1, detector: 7),
                                           b: slot(221, source: 4, detector: 14)))
            }
            return .opticalBlocks(blocks)
        case 21:
            guard frame.count == 1244, frame[22] == 100, frame[628] == 100,
                  frame[26] == 3, frame[632] == 5,
                  word(24) <= 100, word(630) <= 100, word(24) > 0 || word(630) > 0 else { return .mismatch }
            // C22's live block flags have no established meaning for C28 history.
            if frame[8] == 0x2b {
                guard frame[23] == 0, frame[629] == 0, frame[27] == 0, frame[633] == 2 else { return .mismatch }
            } else if frame[21] != 4 { return .mismatch }
            func axes(_ base: Int, count: UInt16) -> [SIMD3<Int16>] {
                (0..<Int(count)).map { slot in
                    let i = base + 2 * slot
                    return SIMD3(signed(i), signed(i + 200), signed(i + 400))
                }
            }
            return .motion(acceleration: axes(28, count: word(24)), gyro: axes(640, count: word(630)))
        case 26 where frame[8] == 0x2f:
            guard frame.count == 88, frame[83] == 0 else { return .mismatch }
            let column = DeltaColumn(frame, at: 23, samples: 25)
            return .optical(codes: column.prefix, burst: word(21), deltaRails: column.rails)
        default: return .unknown
        }
    }
}

/// Compare adjacent headers within each proposed layout, never across the multiplexed stream.
/// Only aggregate counts leave the observer. An equal body does not prove source identity.
struct HistoryOrder {
    private struct Header {
        let index, seconds: UInt32
        let digest: SHA256.Digest
        let burst: UInt16?
    }
    private var last: [UInt8: Header] = [:]
    private var next = 0, same = 0, later = 0, earlier = 0, backward = 0, repeated = 0, conflict = 0
    private(set) var sameBurstNext = 0, sameBurstGap = 0, burstChanges = 0

    var report: String {
        "seconds +1 \(next) same \(same) later \(later) earlier \(earlier) " +
        "indexBack \(backward) repeat \(repeated) conflict \(conflict)"
    }

    mutating func discontinuity() { last.removeAll() }

    // Called only after direction, checksums, layout and bounds have been verified.
    mutating func observe(_ frame: ArraySlice<UInt8>, burst: UInt16? = nil) {
        let layout = frame[9]
        guard frame[8] == 0x2f, [18, 20, 21, 26].contains(layout) else { return }
        func field(_ start: Int) -> UInt32 {
            frame[start..<(start + 4)].reversed().reduce(0) { ($0 << 8) | UInt32($1) }
        }
        let previous = last[layout]
        let index = field(11), seconds = field(15)
        // A repeated, conflicting or non-forward record cannot join either neighboring pair.
        let forward = previous.map { index > $0.index && seconds > $0.seconds } ?? true
        let current = Header(index: index, seconds: seconds,
                             digest: SHA256.hash(data: Data(frame[8..<(frame.count - 4)])),
                             burst: forward ? burst : nil)
        last[layout] = current
        guard let previous else { return }
        if let a = previous.burst, let b = current.burst {
            if a != b { burstChanges += 1 }
            else if seconds - previous.seconds == 1 { sameBurstNext += 1 }
            else { sameBurstGap += 1 }
        }
        if current.index == previous.index {
            if current.digest == previous.digest { repeated += 1 } else { conflict += 1 }
        } else if current.index < previous.index {
            backward += 1
        } else if current.seconds < previous.seconds {
            earlier += 1
        } else if current.seconds == previous.seconds {
            same += 1
        } else if current.seconds - previous.seconds == 1 {
            next += 1
        } else {
            later += 1
        }
    }

    mutating func discard(_ layout: UInt8) { last[layout] = nil }
}

/// C28 header hypothesis. No interpolation, scale conversion or per-sample times.
struct MotionCadence {
    private var previous: (index: UInt32, second: UInt32, fraction: Int, full: Bool)?
    private(set) var fullBuffers = 0, invalidClock = 0, adjacent = 0, fullPairs = 0
    private(set) var discontinuous = 0, railBuffers = 0

    mutating func discontinuity() { previous = nil }

    // Only after R21 layout validation. A partial group can still have a valid header.
    mutating func record(_ frame: ArraySlice<UInt8>, acceleration: [SIMD3<Int16>], gyro: [SIMD3<Int16>]) {
        func field(_ i: Int) -> UInt32 {
            frame[i..<(i + 4)].reversed().reduce(0) { ($0 << 8) | UInt32($1) }
        }
        func atLimit(_ axis: SIMD3<Int16>) -> Bool {
            (0..<3).contains { axis[$0] == .min || axis[$0] == .max }
        }
        let full = acceleration.count == 100 && gyro.count == 100
        if full { fullBuffers += 1 }
        if acceleration.contains(where: atLimit) || gyro.contains(where: atLimit) { railBuffers += 1 }
        let index = field(11), second = field(15)
        let fraction = Int(frame[19]) | Int(frame[20]) << 8
        guard second > 0, second < .max,
              (0..<100).contains(where: { $0 * 32768 / 100 == fraction }) else {
            invalidClock += 1
            return discontinuity()
        }
        if let previous {
            if index > previous.index, index - previous.index == 1,
               second == previous.second + 1, fraction == previous.fraction {
                adjacent += 1
                if full && previous.full { fullPairs += 1 }
            } else {
                discontinuous += 1
                // A duplicate or backwards header cannot anchor the next pair.
                if index <= previous.index || second <= previous.second { return discontinuity() }
            }
        }
        previous = (index, second, fraction, full)
    }
}

/// Retain only aggregate matches, separately for each transport and characteristic.
struct LayoutCounts {
    var order = HistoryOrder()
    var cadence = MotionCadence()
    private var liveR20Populated = 0, liveR20Empty = 0
    private var rawECG = 0, filteredECG = 0, summaries = 0, motion = 0, optical = 0, mismatch = 0, unknown = 0
    private var populatedR20 = 0, emptyR20 = 0
    private var rawCodes = 0, filteredCodes = 0, opticalCodes = 0
    private var deltaRails = 0
    private var accelerationTriples = 0, gyroTriples = 0
    private var slotA = [Int](repeating: 0, count: CandidateRecord.OpticalBlock.offsets.count)
    private var slotB = [Int](repeating: 0, count: CandidateRecord.OpticalBlock.offsets.count)
    private var switchesA = 0, switchesB = 0

    var report: String {
        var output = "R16 \(rawECG) R17 \(filteredECG) R18 \(summaries) R20 \(populatedR20) R20empty \(emptyR20) " +
        "R21 \(motion) R26 \(optical) mismatch \(mismatch) unknown \(unknown)"
        if liveR20Populated + liveR20Empty > 0 {
            output += " liveR20ShapeOnly \(liveR20Populated) emptyShape \(liveR20Empty)"
        }
        if motion > 0 {
            output += " full \(cadence.fullBuffers) railBuffers \(cadence.railBuffers) invalidClock \(cadence.invalidClock)" +
                " indexAndSecondPairs \(cadence.adjacent) fullPairs \(cadence.fullPairs) discontinuous \(cadence.discontinuous)"
        }
        return output
    }

    // Count received codes in wire order. Repeated records can contain the same samples.
    var sampleReport: String {
        let a = slotA.map(String.init).joined(separator: ",")
        let b = slotB.map(String.init).joined(separator: ",")
        return "receivedIncludingRepeats R16codes \(rawCodes) R17codes \(filteredCodes) " +
            "R20AbyBlock \(a) R20BbyBlock \(b) R20AsourceSwitches \(switchesA) R20BsourceSwitches \(switchesB) " +
            "R21accelTriples \(accelerationTriples) R21gyroTriples \(gyroTriples) R26slots \(25 * optical) R26codes \(opticalCodes)"
    }

    // Adjacent R26 headers only. No inference of an unbroken waveform or a sample rate.
    var r26Report: String? {
        guard optical > 0 else { return nil }
        return "sameBurst+1s \(order.sameBurstNext) sameBurstGap \(order.sameBurstGap) " +
            "burstChanges \(order.burstChanges) deltaRailsIncludingRepeats \(deltaRails)"
    }

    mutating func count(_ frame: ArraySlice<UInt8>) {
        var burst: UInt16?
        switch CandidateRecord.decode(frame) {
        case .rawECG(let codes):
            rawECG += 1
            rawCodes += codes.count
        case .filteredECG(let codes):
            filteredECG += 1
            filteredCodes += codes.count
        case .summary: summaries += 1
        case .liveR20Shape(let populated):
            if populated { liveR20Populated += 1 } else { liveR20Empty += 1 }
            return
        case .opticalBlocks(let blocks):
            if blocks.allSatisfy({ $0.a.samples.isEmpty }) { emptyR20 += 1 }
            else { populatedR20 += 1 }
            for (i, block) in blocks.enumerated() {
                slotA[i] += block.a.samples.count
                slotB[i] += block.b.samples.count
                // Both slots share the block count. Compare adjacent populated blocks in this record only.
                guard i > 0, !block.a.samples.isEmpty, !blocks[i - 1].a.samples.isEmpty else { continue }
                if blocks[i - 1].a.source != block.a.source { switchesA += 1 }
                if blocks[i - 1].b.source != block.b.source { switchesB += 1 }
            }
        case .motion(let acceleration, let gyro):
            motion += 1
            cadence.record(frame, acceleration: acceleration, gyro: gyro)
            accelerationTriples += acceleration.count
            gyroTriples += gyro.count
        case .optical(let codes, let counter, let rails):
            optical += 1
            opticalCodes += codes.count
            burst = counter
            deltaRails += rails
        case .mismatch:
            mismatch += 1
            if frame[9] == 21 { cadence.discontinuity() }
            order.discard(frame[9])
            return
        case .unknown: unknown += 1; return
        }
        order.observe(frame, burst: burst)
    }
}

/// C24–C26. Test only the zero-channel, trailing-checksum transport hypothesis.
/// Keep no diagnostic body, decoded fields or bytes between notifications.
struct ChunkIntegrity {
    private var total: Int?
    private var received = 0
    private var crc: UInt16 = 0
    private(set) var valid = 0
    private(set) var rejected = 0
    var partial: Bool { total != nil }

    mutating func receive(_ data: Data) {
        var bytes = data[...]
        guard data.count <= 512, let header = bytes.popFirst() else { return reject() }
        let more = header & 0x40 != 0
        if header & 0x80 == 0 {
            if partial { reject() }
            guard header & 0x3f == 0x08 else { return reject() }
            if more {
                guard let length = Self.number(&bytes), (1...8192).contains(length) else { return reject() }
                total = length
            }
        } else {
            guard header & 0x3f == 0, partial, Self.number(&bytes) == received else { return reject() }
        }
        var trailer: UInt16?
        if !more {
            guard let hi = bytes.popLast(), let lo = bytes.popLast() else { return reject() }
            trailer = UInt16(hi) << 8 | UInt16(lo)
        }
        received += bytes.count
        guard received > 0, received <= (total ?? 8192), !more || !bytes.isEmpty else { return reject() }
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 { crc = crc & 0x8000 == 0 ? crc << 1 : (crc << 1) ^ 0x1021 }
        }
        guard let trailer else { return }
        guard (total == nil || received == total), crc == trailer else { return reject() }
        valid += 1
        reset()
    }

    // The 8192-byte observation limit fits within two base-128 groups.
    private static func number(_ bytes: inout Data) -> Int? {
        guard let first = bytes.popFirst() else { return nil }
        if first < 128 { return Int(first) }
        guard let next = bytes.popFirst(), (1...127).contains(next) else { return nil }
        return Int(first & 127) + (Int(next) << 7)
    }

    private mutating func reject() {
        rejected += 1
        reset()
    }

    private mutating func reset() {
        total = nil
        received = 0
        crc = 0
    }
}

/// Closed vocabulary. Never print a system error, identifier or device string.
enum ProbeReason: String {
    case session, background, disconnect, invalidated, service, discovery, unknown, busy
    case timeout, hrTimeout, release, channel, order, notNotifying, stillNotifying
    case attAuthentication, attAuthorization, attEncryption, attInvalidHandle, attOther
    case cbEncryption, cbPairing, cbDisconnected, cbInvalidHandle, cbOther, otherError

    static func windowFailure(controlCallbacks: Int, pendingReleases: Int) -> Self? {
        guard pendingReleases == 0 else { return .release }
        return controlCallbacks > 0 ? nil : .hrTimeout
    }

    static func classify(_ error: Error) -> Self {
        let cause = error as NSError
        switch cause.domain {
        case CBATTErrorDomain:
            switch CBATTError.Code(rawValue: cause.code) {
            case .insufficientAuthorization: return .attAuthorization
            case .insufficientAuthentication: return .attAuthentication
            case .insufficientEncryption, .insufficientEncryptionKeySize: return .attEncryption
            case .invalidHandle: return .attInvalidHandle
            default: return .attOther
            }
        case CBErrorDomain:
            switch CBError.Code(rawValue: cause.code) {
            case .encryptionTimedOut: return .cbEncryption
            case .peerRemovedPairingInformation: return .cbPairing
            case .notConnected, .peripheralDisconnected: return .cbDisconnected
            case .invalidHandle: return .cbInvalidHandle
            default: return .cbOther
            }
        default: return .otherError
        }
    }
}

/// One request at a time, identified by object identity even for duplicate UUIDs.
struct ProbeRequests<Item: AnyObject> {
    var channels: [Item] = []
    var hasControl = false
    private(set) var enabled = 0
    private(set) var releasing = false
    private var pending: Item?

    mutating func nextEnable() -> Item? {
        guard hasControl, !releasing, pending == nil, enabled < channels.count else { return nil }
        pending = channels[enabled]
        return pending
    }

    mutating func nextDisable() -> Item? {
        guard pending == nil, enabled > 0 else { return nil }
        releasing = true
        pending = channels[enabled - 1]
        return pending
    }

    mutating func confirm(_ item: Item, notifying: Bool, error: Error?) -> ProbeReason? {
        guard channels.contains(where: { $0 === item }) else { return .channel }
        guard pending === item else { return .order }
        // A denied enable with no active subscription needs no disable.
        if !releasing && !notifying { pending = nil }
        if let error { return .classify(error) }
        guard notifying != releasing else { return releasing ? .stillNotifying : .notNotifying }
        pending = nil
        enabled += releasing ? -1 : 1
        return nil
    }

    mutating func cancel(excluding invalid: Item? = nil) -> [Item] {
        // Include an outstanding enable, exclude an already requested disable.
        let delta = pending == nil ? 0 : (releasing ? -1 : 1)
        let remaining = channels.prefix(enabled + delta).filter { $0 !== invalid }
        self = Self()
        return remaining
    }
}

#if os(iOS) && DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator)

/// One developer-only observation of a previously selected MG. Never initiates a connection.
@MainActor
final class PhoneObservation {
    static let service = CBUUID(string: "FD4B0001-CCE1-4033-93CE-002D5875F58A")
    private static let ids = [3, 4, 5, 7].map { CBUUID(string: "FD4B000\($0)-CCE1-4033-93CE-002D5875F58A") }
    private var requests = ProbeRequests<CBCharacteristic>()
    private var observedService: CBService?
    private var started: ContinuousClock.Instant?
    private var timer: Task<Void, Never>?
    private var finished = false
    private var control = 0
    private var counts = [Int](repeating: 0, count: 4)
    private var chunks = ChunkIntegrity()
    private var audits = [NotificationAudit](repeating: NotificationAudit(), count: 4)
    private weak var target: CBPeripheral?

    private var current: CBPeripheral? {
        guard let target, target.state == .connected, let service = observedService,
              target.services?.contains(where: { $0 === service }) == true,
              requests.channels.allSatisfy({ channel in
                  service.characteristics?.contains(where: { $0 === channel }) == true
              }) else { return nil }
        return target
    }

    func invalidated(_ services: [CBService]) {
        if services.contains(where: { $0 === observedService }) { abort(.invalidated) }
    }

    func begin(_ peripheral: CBPeripheral, service: CBService) {
        guard !finished, target == nil else { return }
        target = peripheral
        observedService = service
        guard service.uuid == Self.service, current != nil else { return abort(.service) }
        peripheral.discoverCharacteristics(Self.ids, for: service)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self else { return }
            self.abort(self.requests.hasControl ? .timeout : .hrTimeout)
        }
    }

    func discovered(_ service: CBService, error: Error?) {
        guard !finished, requests.channels.isEmpty else { return }
        guard service === observedService, current != nil else { return abort(.invalidated) }
        if let error { return abort(.classify(error)) }
        guard let all = service.characteristics else { return abort(.discovery) }
        let items = all.filter { Self.ids.contains($0.uuid) }
        guard items.count == Self.ids.count, Set(items.map(\.uuid)) == Set(Self.ids),
              items.allSatisfy({ $0.properties.contains(.notify) }) else { return abort(.unknown) }
        guard items.allSatisfy({ !$0.isNotifying }) else { return abort(.busy) }
        requests.channels = items.sorted { $0.uuid.uuidString < $1.uuid.uuidString }
        enable()
    }

    private func enable() {
        guard let channel = requests.nextEnable() else { return }
        guard let current else { return abort(.invalidated) }
        current.setNotifyValue(true, for: channel)
    }

    func changed(_ item: CBCharacteristic, error: Error?) {
        guard !finished else { return }
        guard let current else { return abort(.invalidated) }
        if let reason = requests.confirm(item, notifying: item.isNotifying, error: error) {
            return abort(reason, affected: item)
        }
        if requests.releasing {
            if let next = requests.nextDisable() {
                current.setNotifyValue(false, for: next)
            } else {
                finish()
                print("MG_PROBE released")
                fflush(stdout)
            }
            return
        }
        if requests.enabled < requests.channels.count { return enable() }
        timer?.cancel()
        started = .now
        print("MG_PROBE ready")
        fflush(stdout)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            guard let self, let started = self.started, !self.finished else { return }
            guard let target = self.current, let last = self.requests.nextDisable() else {
                return self.abort(.invalidated)
            }
            print(self.control > 0 ? "MG_PROBE window" : "MG_PROBE noControl",
                  Int((ContinuousClock.now - started) / .milliseconds(1)), self.control)
            for i in self.audits.indices {
                let a = self.audits[i]
                print("MG_PROBE channel", i, self.counts[i], a.valid, a.inbound, a.rejected, a.partial ? 1 : 0,
                      a.rawType, a.historyType, a.eventType, a.consoleType, a.otherType, a.rejectionSummary, a.sizedEvents, a.nearClock)
                if a.rawType > 0 {
                    print("MG_PROBE candidates", i, "2B", a.rawLayouts.report)
                    print("MG_PROBE samples", i, "2B", a.rawLayouts.sampleReport)
                }
                if a.historyType > 0 {
                    print("MG_PROBE candidates", i, "2F", a.historyLayouts.report, a.historyLayouts.order.report)
                    print("MG_PROBE samples", i, "2F", a.historyLayouts.sampleReport)
                    if let report = a.historyLayouts.r26Report { print("MG_PROBE R26", i, "2F", report) }
                }
            }
            print("MG_PROBE transport", self.chunks.valid, self.chunks.rejected, self.chunks.partial ? 1 : 0)
            fflush(stdout)
            self.audits.removeAll()
            target.setNotifyValue(false, for: last)
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            self.abort(.release)
        }
    }

    func receive(_ item: CBCharacteristic, error: Error?) {
        guard !finished, !requests.releasing, started != nil else { return }
        guard current != nil else { return abort(.invalidated) }
        guard let index = requests.channels.firstIndex(where: { $0 === item }) else { return abort(.channel) }
        if let error { return abort(.classify(error), affected: item) }
        counts[index] += 1
        let data = item.value ?? Data()
        audits[index].receive(data)
        if item.uuid == Self.ids[3] { chunks.receive(data) }
    }

    func acceptedHeartRate() {
        guard !finished, !requests.releasing else { return }
        if started != nil { control += 1 }
        if !requests.hasControl {
            requests.hasControl = true
            enable()
        }
    }

    private func finish() {
        timer?.cancel()
        finished = true
        audits.removeAll()
        chunks = ChunkIntegrity()
        requests = ProbeRequests()
        observedService = nil
        target = nil
    }

    func abort(_ reason: ProbeReason = .session, affected: CBCharacteristic? = nil) {
        guard !finished else { return }
        let count = requests.enabled
        // No signals to a lost session. Otherwise queue each disable once, then
        // forget the objects. Cleanup on interruption always remains unconfirmed.
        switch reason {
        case .disconnect, .invalidated, .cbDisconnected: break
        default:
            if let current {
                let invalid = reason == .attInvalidHandle || reason == .cbInvalidHandle ? affected : nil
                for item in requests.cancel(excluding: invalid).reversed() { current.setNotifyValue(false, for: item) }
            }
        }
        finish()
        print("MG_PROBE interrupted", reason.rawValue, count)
        fflush(stdout)
    }
}
#endif
