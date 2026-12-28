import Foundation
import CoreBluetooth

/// EXP-03. C11/C22/C35/C36. Fixed metadata queries, distinct origins, no clock setting,
/// transfer, acknowledgement or caller-supplied command bytes.
enum RangePhase: UInt8 {
    case baseline = 1, followup = 2
    case firstClock = 3, secondClock = 4, firstPaired = 5, secondPaired = 6

    var isClock: Bool { self == .firstClock || self == .secondClock }

    var request: Data {
        let checksum: [UInt8]
        switch self {
        case .baseline: checksum = [219, 243, 179, 53]
        case .followup: checksum = [130, 77, 245, 55]
        case .firstClock: checksum = [218, 136, 238, 188]
        case .secondClock: checksum = [95, 158, 161, 185]
        case .firstPaired: checksum = [7, 91, 186, 50]
        case .secondPaired: checksum = [94, 229, 252, 48]
        }
        return Data([170, 1, 8, 0, 0, 1, 230, 113, 35, rawValue] + (isClock ? [147, 1] : [34, 0]) + checksum)
    }
}

/// Conditional on an on-demand reading during the request. Bound rather than assume symmetric latency.
struct ClockBracket {
    let offset: ClosedRange<Double>
    init?(sent: Double, received: Double, device: Double, elapsed: Double) {
        guard [sent, received, device, elapsed].allSatisfy(\.isFinite),
              (0...1).contains(elapsed), received >= sent, abs(received - sent - elapsed) <= 0.05,
              device > 0 else { return nil }
        offset = (sent - device - 0.011)...(received - device + 0.011)
    }

    func consistent(with other: Self) -> Bool {
        offset.overlaps(other.offset) && max(offset.upperBound, other.offset.upperBound)
            - min(offset.lowerBound, other.offset.lowerBound) <= 1
    }

    enum PageAge { case recent, stale, future, uncertain, invalid }

    func pageAge(_ latest: UInt32, sent: Double, received: Double) -> PageAge {
        guard latest > 0, latest < .max, sent.isFinite, received.isFinite, received >= sent else { return .invalid }
        // The page second may omit its fraction. Classify only if the whole interval agrees.
        let low = sent - offset.upperBound - Double(latest) - 1
        let high = received - offset.lowerBound - Double(latest)
        if low > 120 { return .stale }
        if high < -2 { return .future }
        return low >= -2 && high <= 120 ? .recent : .uncertain
    }
}

/// Candidate revision-1 shape only. Never print device times, positions or estimated record counts.
struct StorageRange {
    let capacity, read, trim, write, wrap, oldest, readTime, latest: UInt32
    let nonemptyEstimate: Bool

    init?(_ frame: ArraySlice<UInt8>) {
        guard frame.startIndex == 0, frame.count == 84, frame[13] == 1,
              frame[78] == 0, frame[79] == 0 else { return nil }
        func field(_ offset: Int) -> UInt32 {
            frame[(13 + offset)..<(17 + offset)].reversed().reduce(0) { ($0 << 8) | UInt32($1) }
        }
        let slots = field(21)
        guard slots > 0, [1, 5, 9, 13].allSatisfy({ field($0) < slots }),
              [37, 45, 53, 61].allSatisfy({ field($0) <= UInt16.max }) else { return nil }
        capacity = slots
        read = field(5)
        write = field(9)
        trim = field(13)
        wrap = field(17)
        nonemptyEstimate = field(25) != 0
        oldest = field(41) // Candidate trim-side page only.
        readTime = field(49)
        latest = field(57)
    }

    // C35 and C40. A page's final clock and its first record may differ even for equal cursors.
    enum ClockAgreement { case distinctCursors, unavailable, sameSecond, differentSeconds }

    private func compare(_ first: UInt32, _ second: UInt32, sameCursor: Bool) -> ClockAgreement {
        guard sameCursor else { return .distinctCursors }
        guard first > 0, first < .max, second > 0, second < .max else { return .unavailable }
        return first == second ? .sameSecond : .differentSeconds
    }

    var trimAndWrite: ClockAgreement { compare(oldest, latest, sameCursor: trim == write) }
    var readAndTrim: ClockAgreement { compare(readTime, oldest, sameCursor: read == trim) }

    var ordered: Bool { oldest > 0 && oldest <= latest && latest < UInt32.max }
    func near(_ now: Date) -> Bool {
        ordered && abs(Double(latest) - now.timeIntervalSince1970) <= 120
    }
}

struct RangeReply {
    let phase: RangePhase
    private var audit = NotificationAudit()
    private(set) var pending = false
    private(set) var rejected = false
    private(set) var result: StorageRange?
    private(set) var clock: Double?
    private(set) var replyCount = 0
    private(set) var lastLength = 0

    init(_ phase: RangePhase) { self.phase = phase }

    mutating func receive(_ data: Data) {
        guard !rejected, result == nil, clock == nil else {
            rejected = true
            result = nil
            clock = nil
            return
        }
        var replies: [ArraySlice<UInt8>] = []
        audit.receive(data) { replies.append($0) }
        for frame in replies {
            replyCount += 1
            lastLength = frame.count
            guard result == nil, clock == nil, frame.count >= 20, frame[11] == phase.rawValue
            else { rejected = true; break }
            if phase.isClock {
                guard frame.count == 24, frame[10] == 147, frame[12] == 1, frame[13] == 1
                else { rejected = true; break }
                let seconds = frame[14...17].reversed().reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
                let fraction = Int(frame[18]) + (Int(frame[19]) << 8)
                guard seconds > 0, seconds < UInt32.max, fraction < 32768,
                      (0..<100).contains(where: { $0 * 32768 / 100 == fraction })
                else { rejected = true; break }
                clock = Double(seconds) + Double(fraction) / 32768
                continue
            }
            guard frame[10] == 34 else { rejected = true; break }
            if !pending && frame[12] == 2 && frame.count == 20 && frame[13...15].allSatisfy({ $0 == 0 }) {
                pending = true
            } else if pending && frame[12] == 1, let range = StorageRange(frame) {
                result = range
            } else { rejected = true; break }
        }
        if audit.rejected > 0 || audit.valid != replyCount || ((result != nil || clock != nil) && audit.partial) {
            rejected = true
        }
        if rejected { result = nil; clock = nil }
    }
}

#if RANGE_BENCH
/// Only linked into the separate macOS bench. All callbacks and deadlines use the main queue.
final class StorageRangeBench: NSObject, CBPeripheralDelegate {
    private static let info = CBUUID(string: "180A")
    private static let revision = CBUUID(string: "2A26")
    private static let family = CBUUID(string: "FD4B0001-CCE1-4033-93CE-002D5875F58A")
    private static let query = CBUUID(string: "FD4B0002-CCE1-4033-93CE-002D5875F58A")
    private static let reply = CBUUID(string: "FD4B0003-CCE1-4033-93CE-002D5875F58A")
    private enum Step { case services, revision, reading, channels, enabling, waiting, pause, releasing, stopped }
    private var step = Step.services
    private let band: CBPeripheral
    private let withClock: Bool
    private let stillPaired: () -> Bool
    private let finish: (String?) -> Void
    private var service: CBService?
    private var revision, query, reply: CBCharacteristic?
    private var trial = RangeReply(.baseline)
    private var confirmed = false
    private var previous: StorageRange?
    private var firstAt = ContinuousClock.now
    private var deadline = ContinuousClock.now
    private var sent = Date.now
    private var sentAt = ContinuousClock.now
    private var firstSend: (Date, ContinuousClock.Instant)?
    private var bracket: ClockBracket?

    init(_ band: CBPeripheral, withClock: Bool, stillPaired: @escaping () -> Bool, finish: @escaping (String?) -> Void) {
        self.band = band
        self.withClock = withClock
        self.stillPaired = stillPaired
        self.finish = finish
    }

    func begin() {
        band.delegate = self
        band.discoverServices([Self.info, Self.family])
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
            if self.step != .stopped && self.previous == nil { self.finish("Setup or initial response timed out") }
        }
    }

    func stop() {
        let release = step != .releasing && step != .stopped
        step = .stopped
        band.delegate = nil
        if release, band.state == .connected, let reply, reply.isNotifying {
            band.setNotifyValue(false, for: reply)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        finish("Services changed")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        let information = services.filter { $0.uuid == Self.info }
        let storage = services.filter { $0.uuid == Self.family }
        guard step == .services, peripheral === band, error == nil, information.count == 1, storage.count == 1
        else { return finish("Services unavailable") }
        service = storage[0]
        step = .revision
        band.discoverCharacteristics([Self.revision], for: information[0])
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor source: CBService, error: Error?) {
        guard peripheral === band, error == nil, let items = source.characteristics else { return finish("Discovery error") }
        if step == .revision, source.uuid == Self.info, items.count == 1,
           items[0].uuid == Self.revision, items[0].properties.contains(.read) {
            revision = items[0]
            step = .reading
            band.readValue(for: items[0])
            return
        }
        guard step == .channels, source === service, items.count == 2,
              let tx = items.first(where: { $0.uuid == Self.query }), tx.properties.contains(.write),
              let rx = items.first(where: { $0.uuid == Self.reply }), rx.properties.contains(.notify), !rx.isNotifying
        else { return finish("Unsupported or busy channels") }
        query = tx
        reply = rx
        step = .enabling
        band.setNotifyValue(true, for: rx)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor item: CBCharacteristic, error: Error?) {
        guard peripheral === band, item === reply, error == nil else { return finish("Subscription failed") }
        if step == .releasing, !item.isNotifying { return finish(nil) }
        guard step == .enabling, item.isNotifying else { return finish("Unexpected subscription state") }
        sample(withClock ? .firstClock : .baseline)
    }

    private func sample(_ phase: RangePhase) {
        switch (step, phase) {
        case (.enabling, .baseline), (.enabling, .firstClock), (.pause, .followup), (.pause, .secondClock):
            break
        case (.waiting, .firstPaired) where trial.phase == .firstClock && trial.clock != nil && confirmed,
             (.waiting, .secondPaired) where trial.phase == .secondClock && trial.clock != nil && confirmed:
            break
        default: return finish("Unexpected request order")
        }
        guard band.state == .connected,
              stillPaired(), let query, reply?.isNotifying == true,
              query.service === service, reply?.service === service,
              band.maximumWriteValueLength(for: .withResponse) >= phase.request.count
        else { return finish("Target or link changed") }
        trial = RangeReply(phase)
        confirmed = false
        step = .waiting
        if (phase == .followup || phase == .secondClock)
            && !(Duration.seconds(75)..<Duration.seconds(80)).contains(firstAt.duration(to: .now)) {
            return finish("Sample delayed")
        }
        deadline = .now + .seconds(8)
        print(phase.isClock ? "Requesting clock metadata" : "Requesting range metadata", phase.rawValue)
        sent = .now
        sentAt = .now
        if phase == .firstClock { firstSend = (sent, sentAt) }
        band.writeValue(phase.request, for: query, type: .withResponse)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            if self.step == .waiting, self.trial.phase == phase { self.finish("No complete metadata reply") }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor item: CBCharacteristic, error: Error?) {
        guard peripheral === band, step == .waiting, item === query, !confirmed, error == nil
        else { return finish("Transport write unconfirmed") }
        confirmed = true
        assess()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor item: CBCharacteristic, error: Error?) {
        guard peripheral === band, error == nil, let value = item.value else { return finish("Read error") }
        if step == .reading, item === revision, let service {
            guard value == Data("50.37.1.0".utf8) else { return finish("Unexpected firmware") }
            print("Firmware matches baseline")
            step = .channels
            band.discoverCharacteristics([Self.query, Self.reply], for: service)
            return
        }
        guard step == .waiting, item === reply else { return finish("Unexpected value") }
        trial.receive(value)
        assess()
    }

    private func assess() {
        guard ContinuousClock.now < deadline, !trial.rejected else {
            print("Replies", trial.replyCount, "last length", trial.lastLength, "pending", trial.pending)
            return finish("Late, mismatched or incompatible metadata reply")
        }
        guard confirmed else { return }
        let now = Date.now
        let instant = ContinuousClock.now
        func seconds(since start: ContinuousClock.Instant) -> Double {
            let delta = start.duration(to: instant).components
            return Double(delta.seconds) + Double(delta.attoseconds) / 1e18
        }
        if let (wall, start) = firstSend, abs(now.timeIntervalSince(wall) - seconds(since: start)) > 0.05 {
            return finish("Host clock discontinuity")
        }
        if let clock = trial.clock {
            guard let current = ClockBracket(sent: sent.timeIntervalSince1970, received: now.timeIntervalSince1970,
                                             device: clock, elapsed: seconds(since: sentAt))
            else { return finish("Clock round trip too uncertain") }
            print("Clock reply within one second. Behind host over 120 s", current.offset.lowerBound > 120,
                  "ahead over 120 s", current.offset.upperBound < -120)
            if let bracket {
                guard bracket.consistent(with: current) else { return finish("Offset agreement failed") }
                print("Both offset brackets overlap within a one-second envelope")
            }
            bracket = current
            return sample(trial.phase == .firstClock ? .firstPaired : .secondPaired)
        }
        guard let range = trial.result else { return }
        if let bracket {
            let age = range.ordered ? bracket.pageAge(range.latest, sent: sent.timeIntervalSince1970,
                                                       received: now.timeIntervalSince1970) : .invalid
            print("Last-page candidate relative to device clock", age)
        }
        print("Confirmed pending and final. Nonempty estimate", range.nonemptyEstimate,
              "ordered clock candidates", range.ordered, "near host", range.near(.now),
              "candidate span at least 600", range.ordered && range.latest - range.oldest >= 600)
        print("Clock compatibility, trim/write", range.trimAndWrite, "read/trim", range.readAndTrim)
        guard let first = previous else {
            previous = range
            step = .pause
            firstAt = .now
            // Wait 75 s after the first complete response, regardless of transport latency.
            DispatchQueue.main.asyncAfter(deadline: .now() + 75) {
                guard self.step == .pause else { return }
                self.sample(self.withClock ? .secondClock : .followup)
            }
            return
        }
        let elapsed = seconds(since: firstAt)
        let advances = range.ordered && first.ordered && range.latest > first.latest
        print("Comparison ms", Int((elapsed * 1000).rounded()), "capacity stable", first.capacity == range.capacity,
              "read stable", first.read == range.read, "trim stable", first.trim == range.trim,
              "write changed", first.write != range.write, "wrap stable", first.wrap == range.wrap,
              "latest advances", advances,
              "within 20 s of elapsed", advances && abs(Double(range.latest - first.latest) - elapsed) <= 20)
        guard let reply else { return finish("Missing reply channel") }
        step = .releasing
        band.setNotifyValue(false, for: reply)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if self.step == .releasing { self.finish("Release unconfirmed") }
        }
    }
}
#endif
