import Foundation
import CoreBluetooth

@main
struct NotificationAuditCheck {
    static func main() {
        // Invented inbound frames. Independently calculated Modbus + Python zlib checksums.
        let event = Data([170, 1, 8, 0, 1, 0, 38, 33, 48, 0, 0, 0, 189, 39, 111, 209])
        let raw = Data([170, 1, 12, 0, 1, 0, 39, 17, 43, 0, 0, 0, 0, 0, 0, 0, 105, 161, 62, 193])
        let history = Data([170, 1, 8, 0, 1, 0, 38, 33, 47, 0, 0, 0, 116, 96, 21, 217])
        let other = Data([170, 1, 8, 0, 1, 0, 38, 33, 70, 1, 2, 3, 242, 129, 198, 53])
        for i in 1..<raw.count {
            var a = NotificationAudit()
            a.receive(raw.prefix(i))
            precondition(a.partial && a.valid == 0 && a.rawType == 0)
            var b = NotificationAudit()
            b.receive(event)
            a.receive(raw.dropFirst(i) + history + other)
            precondition(b.valid == 1 && b.eventType == 1)
            precondition(a.valid == 3 && a.inbound == 3 && a.rawType == 1 && a.historyType == 1)
            precondition(a.rawLayouts.report.hasSuffix("mismatch 0 unknown 1"))
            precondition(a.otherType == 1 && !a.partial && a.rejected == 0 && a.eventType == 0)
        }
        for i in event.indices {
            var audit = NotificationAudit()
            var damaged = event
            damaged[i] ^= 1
            audit.receive(damaged + raw)
            precondition(audit.rejected == 1 && audit.valid == 0 && !audit.partial)
            let reason: NotificationAudit.Rejection = i < 2 ? .prefix : i < 8 ? .headerCRC : .payloadCRC
            precondition(audit.rejections[reason.rawValue] == 1)
            audit.receive(history)
            precondition(audit.valid == 1 && audit.historyType == 1)
        }
        var audit = NotificationAudit()
        audit.receive(Data())
        audit.receive(Data(repeating: 0, count: 513))
        audit.receive(Data([170, 1, 255, 255, 1, 0, 0, 0]))
        precondition(audit.rejected == 3 && !audit.partial)
        audit.receive(Data([170, 1, 5, 0, 1, 0, 0, 0]))
        audit.receive(Data(repeating: 0, count: 8))
        precondition(NotificationAudit.rejectionLabels == "size prefix length headerCRC payloadCRC")
        precondition(audit.rejectionSummary == "2 1 2 0 0")
        for byte in event { audit.receive(Data([byte])) }
        precondition(audit.valid == 1 && !audit.partial)
        precondition(audit.eventType == 1 && audit.sizedEvents == 0)
        checkEventShape()
        checkRangeReplies()
        checkClockReplies()
        checkRecords()
        checkMotionCadence()
        checkOpticalBlocks()
        checkOpticalBursts()
        checkHistoryOrder()
        checkChunks()
        checkRequests()
        print("Envelope, range metadata, candidate layout, subscription order and cleanup checks passed")
    }

    // Sparse synthetic frames with header and payload checksums calculated independently.
    private static func fixture(_ size: Int, _ header: [UInt8], _ fields: [Int: [UInt8]], _ crc: [UInt8]) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: size)
        bytes.replaceSubrange(0..<10, with: [170, 1, UInt8(truncatingIfNeeded: size - 8),
                                           UInt8((size - 8) >> 8), 1, 0] + header)
        for (i, values) in fields { bytes.replaceSubrange(i..<(i + values.count), with: values) }
        bytes.replaceSubrange((size - 4)..<size, with: crc)
        return bytes
    }

    private static func checkRangeReplies() {
        let pending = fixture(20, [39, 17, 36, 7], [10: [34, 1, 2]], [77, 200, 180, 0])
        let fields: [Int: [UInt8]] = [10: [34, 1, 1, 1, 10], 18: [12], 22: [79], 26: [12], 30: [1],
            34: [100], 38: [176, 4], 42: [234, 1], 46: [232, 3], 54: [76, 4], 62: [76, 4], 70: [143, 7]]
        let final = fixture(84, [50, 209, 36, 9], fields, [189, 151, 26, 90])
        let follow = fixture(84, [50, 209, 36, 9],
            fields.merging([10: [34, 2, 1, 1, 10], 22: [80], 70: [218, 7]]) { _, new in new },
            [33, 234, 128, 194])
        let second = fixture(20, [39, 17, 36, 7], [10: [34, 2, 2]], [157, 178, 20, 71])
        for phase in [RangePhase.baseline, .followup, .firstPaired, .secondPaired, .firstClock, .secondClock] {
            let request = phase.request
            var audit = NotificationAudit()
            audit.receive(request)
            precondition(request.count == 16 && request[4...5] == Data([0, 1]))
            let clock = phase == .firstClock || phase == .secondClock
            precondition(request[8...11] == Data([35, phase.rawValue, clock ? 147 : 34, clock ? 1 : 0]))
            precondition(audit.valid == 1 && audit.inbound == 0)
        }
        for split in 1..<final.count {
            var reply = RangeReply(.baseline)
            reply.receive(Data(pending + final.prefix(split)))
            precondition(reply.pending && reply.result == nil && !reply.rejected)
            reply.receive(Data(final.dropFirst(split)))
            guard let value = reply.result else { preconditionFailure("Missing confirmed range") }
            precondition(value.nonemptyEstimate && value.capacity == 100 && value.write == 79)
            precondition(value.trimAndWrite == .distinctCursors && value.readAndTrim == .sameSecond)
            precondition(value.ordered && value.oldest == 1100 && value.latest == 1935)
            precondition(value.near(Date(timeIntervalSince1970: 2055)) && !value.near(Date(timeIntervalSince1970: 2056)))
        }
        // Test the body after transport validation. Equal cursors do not imply equal clocks.
        var shared = final
        shared[22] = shared[26]
        precondition(StorageRange(shared[...])?.trimAndWrite == .differentSeconds)
        shared[70..<74] = shared[54..<58]
        precondition(StorageRange(shared[...])?.trimAndWrite == .sameSecond)
        shared[62] += 1
        precondition(StorageRange(shared[...])?.readAndTrim == .differentSeconds)
        for sentinel in [UInt8(0), .max] {
            shared.replaceSubrange(54..<58, with: repeatElement(sentinel, count: 4))
            let missing = StorageRange(shared[...])
            precondition(missing?.trimAndWrite == .unavailable && missing?.readAndTrim == .unavailable)
        }
        var reply = RangeReply(.followup)
        reply.receive(Data(second + follow))
        precondition(reply.result?.latest == 2010 && reply.result?.write == 80)
        for bad in [final, second, pending + follow, pending + pending, pending + final + final, pending + final + [170]] {
            var check = RangeReply(.baseline)
            check.receive(Data(bad))
            precondition(check.rejected && check.result == nil)
        }
        for i in final.indices {
            var damaged = final
            damaged[i] ^= 1
            var check = RangeReply(.baseline)
            check.receive(Data(pending + damaged))
            precondition(check.result == nil)
        }
        for (i, bad) in [(13, 2), (34, 0), (22, 100), (52, 1), (78, 1)] {
            var malformed = final
            malformed[i] = UInt8(bad)
            precondition(StorageRange(malformed[...]) == nil)
        }
    }

    private static func checkClockReplies() {
        let clock = fixture(24, [32, 129, 36, 9], [10: [147, 3, 1, 1, 7, 8], 19: [64]], [129, 38, 202, 57])
        let second = fixture(24, [32, 129, 36, 9], [10: [147, 4, 1, 1, 7, 8], 19: [64]], [72, 75, 171, 93])
        var a = RangeReply(.firstClock)
        for b in clock { a.receive(Data([b])) }
        precondition(a.clock == 2055.5 && a.result == nil && !a.pending)
        a.receive(Data(clock))
        precondition(a.rejected && a.clock == nil)
        var b = RangeReply(.secondClock)
        b.receive(Data(second))
        precondition(b.clock == 2055.5 && b.result == nil)
        for bad in [second, clock + [170], clock + second, clock + clock] {
            var check = RangeReply(.firstClock)
            check.receive(Data(bad))
            precondition(check.rejected && check.clock == nil)
        }
        guard let ref = ClockBracket(sent: 2255.4, received: 2255.6, device: 2055.5, elapsed: 0.2),
              let next = ClockBracket(sent: 2330.5, received: 2330.6, device: 2130.5, elapsed: 0.1),
              let reset = ClockBracket(sent: 2330.5, received: 2330.6, device: 2131, elapsed: 0.1)
        else { preconditionFailure("Missing bounds") }
        precondition(ref.consistent(with: next) && !ref.consistent(with: reset))
        precondition(ref.pageAge(2050, sent: 2256, received: 2256.4) == .recent)
        precondition(ref.pageAge(1934, sent: 2256, received: 2256.4) == .stale)
        precondition(ref.pageAge(1936, sent: 2256, received: 2256.4) == .uncertain)
        precondition(ref.pageAge(2058, sent: 2256, received: 2256.4) == .uncertain)
        precondition(ref.pageAge(2059, sent: 2256, received: 2256.4) == .future)
        let earliest = 2050 - 1 + ref.offset.upperBound
        let latest = 2050 + 120 + ref.offset.lowerBound
        precondition(ref.pageAge(2050, sent: earliest, received: earliest + 0.1) == .recent)
        precondition(ref.pageAge(2050, sent: latest - 0.1, received: latest) == .recent)
        precondition(ref.pageAge(2050, sent: 2256, received: 2255) == .invalid)
        precondition(ref.pageAge(0, sent: 2256, received: 2256.4) == .invalid)
        precondition(ref.pageAge(.max, sent: 2256, received: 2256.4) == .invalid)
        precondition(ref.pageAge(2050, sent: 2256, received: .infinity) == .invalid)
        precondition(ClockBracket(sent: 12, received: 14, device: 900, elapsed: 2) == nil)
        precondition(ClockBracket(sent: 12, received: 12.5, device: 900, elapsed: 0.1) == nil)
        precondition(ClockBracket(sent: 12, received: 12.1, device: 0, elapsed: 0.1) == nil)
    }

    private static func checkRecords() {
        let raw = fixture(1584, [0xcd, 0xe0, 43, 16], [
            32: [4], 34: [0xc2, 0, 0, 0xfd, 255, 255, 3, 255, 255, 0x80, 1, 2], 1534: [11]
        ], [10, 125, 224, 254])
        let filtered = fixture(240, [0x11, 0xe1, 47, 17], [32: [3], 34: [0, 128, 255, 127, 0, 0, 201]],
                               [89, 29, 166, 239])
        let history = fixture(124, [0x3f, 0xb1, 47, 18], [
            11: [5, 6, 7, 8, 1, 2, 3, 4], 23: [4], 41: [0, 0, 128, 63], 57: [1, 255]
        ], [169, 126, 130, 28])
        let motion = fixture(1244, [0x5c, 0x70, 43, 21], [
            22: [100, 0, 2, 0, 3], 28: [255, 255, 0, 128], 228: [1, 0, 255, 127], 428: [0, 16, 1, 2],
            628: [100, 0, 1, 0, 5, 2], 640: [3, 4], 840: [4, 5], 1040: [5, 6]
        ], [63, 18, 46, 68])
        let buffered = fixture(1244, [0x5c, 0x70, 47, 21], [
            21: [4, 100, 8, 1, 0, 3, 1], 28: [1, 0], 628: [100, 4, 100, 0, 5, 7], 1238: [255, 255]
        ], [176, 159, 216, 83])
        let optical = fixture(88, [0x35, 0x41, 47, 26], [23: [255, 255, 255, 255, 1, 0, 254, 255], 73: [0, 128]],
                              [142, 162, 133, 137])
        guard case .rawECG(let codes) = CandidateRecord.decode(raw[...]),
              case .filteredECG(let samples) = CandidateRecord.decode(filtered[...]),
              case .summary(0x08070605, 0x04030201, 1, 0xff01) = CandidateRecord.decode(history[...]),
              case .motion(let acceleration, let gyro) = CandidateRecord.decode(motion[...]),
              case .motion(let a, let g) = CandidateRecord.decode(buffered[...]),
              case .optical(let light, 0, 1) = CandidateRecord.decode(optical[...]) else { preconditionFailure() }
        precondition(codes == [-131072, 131071, -1, 258] && samples == [-32768, 32767, 0])
        precondition(acceleration == [SIMD3(-1, 1, 4096), SIMD3(-32768, 32767, 513)])
        precondition(gyro == [SIMD3(1027, 1284, 1541)])
        precondition(a == [SIMD3(1, 0, 0)] && g.count == 100 && g.last == SIMD3(0, 0, -1))
        precondition(light.count == 24 && light.prefix(3) == [-1, 0, -2] && light.last == -2)

        func reject(_ bytes: [UInt8], at offset: Int, with value: UInt8) {
            var changed = bytes
            changed[offset] = value
            guard case .mismatch = CandidateRecord.decode(changed[...]) else { preconditionFailure() }
        }
        reject(raw, at: 32, with: 0)
        reject(raw, at: 33, with: 2)
        reject(raw, at: 1534, with: 12)
        reject(filtered, at: 235, with: 1)
        reject(history, at: 23, with: 5)
        reject(history, at: 44, with: 127)
        reject(motion, at: 25, with: 1)
        reject(motion, at: 630, with: 101)
        reject(motion, at: 26, with: 5)
        reject(motion, at: 633, with: 1)
        reject(buffered, at: 21, with: 0)
        reject(buffered, at: 8, with: 43)
        reject(optical, at: 83, with: 1)
        for record in [raw, filtered, history, motion, buffered, optical] {
            for length in 0..<record.count {
                switch CandidateRecord.decode(record.prefix(length)) {
                case .unknown, .mismatch: break
                default: preconditionFailure()
                }
            }
        }
        var audit = NotificationAudit()
        let overfull = fixture(240, [0x11, 0xe1, 47, 17], [32: [101]], [123, 34, 84, 76])
        var outbound = optical
        outbound.replaceSubrange(4..<8, with: [0, 0, 0x34, 0xd1])
        let stream = [raw, filtered, history, motion, buffered, optical, overfull, outbound].flatMap { $0 }
        for i in stride(from: 0, to: stream.count, by: 127) {
            audit.receive(Data(stream[i...].prefix(127)))
        }
        precondition(audit.valid == 8 && audit.inbound == 7 && !audit.partial && audit.rejected == 0)
        precondition(audit.rawLayouts.report.hasPrefix("R16 1 R17 0 R18 0 R20 0 R20empty 0 R21 1 R26 0 mismatch 0 unknown 0 full 0 railBuffers 1 invalidClock 1 "))
        precondition(audit.historyLayouts.report.hasPrefix("R16 0 R17 1 R18 1 R20 0 R20empty 0 R21 1 R26 1 mismatch 1 unknown 0 full 0 railBuffers 0 invalidClock 1 "))
        let noBlocks = "R20AbyBlock 0,0,0,0,0 R20BbyBlock 0,0,0,0,0 R20AsourceSwitches 0 R20BsourceSwitches 0"
        precondition(audit.rawLayouts.sampleReport == "receivedIncludingRepeats R16codes 4 R17codes 0 " +
                     noBlocks + " R21accelTriples 2 R21gyroTriples 1 R26slots 0 R26codes 0")
        let expected = "receivedIncludingRepeats R16codes 0 R17codes 3 " +
            noBlocks + " R21accelTriples 1 R21gyroTriples 100 R26slots 25 R26codes 24"
        precondition(audit.historyLayouts.sampleReport == expected)
        var corrupt = optical
        corrupt[34] ^= 1
        audit.receive(Data(corrupt))
        precondition(audit.rejected == 1 && audit.historyType == 5 && audit.historyLayouts.sampleReport == expected)

        // A separate characteristic sees two copies of one R26 record, each with 24 usable codes in 25 slots.
        var channel = NotificationAudit()
        channel.receive(Data(optical.dropLast()))
        precondition(channel.partial && channel.historyLayouts.sampleReport == LayoutCounts().sampleReport)
        channel.receive(Data(optical.suffix(1)) + Data(optical))
        precondition(channel.historyLayouts.report.contains("R26 2 ") &&
                     channel.historyLayouts.order.report.contains("repeat 1 ") &&
                     channel.historyLayouts.sampleReport.hasSuffix("R26slots 50 R26codes 48"))
        precondition(audit.historyLayouts.sampleReport == expected)
    }

    private static func checkMotionCadence() {
        func frame(_ type: UInt8, _ index: UInt8, _ crc: [UInt8]) -> [UInt8] {
            fixture(1244, [0x5c, 0x70, type, 21], [
                11: [index], 15: [60 + index], 20: [64, 4, 100, 0, 100, 0, 3],
                628: [100, 0, 100, 0, 5, 2]
            ], crc)
        }
        let a = frame(43, 1, [37, 23, 193, 86])
        let b = frame(43, 2, [163, 242, 144, 177])
        let c = frame(43, 3, [30, 172, 112, 90])
        let storedA = frame(47, 1, [135, 201, 176, 116])
        let storedB = frame(47, 2, [1, 44, 225, 147])
        var corrupt = b
        corrupt[42] ^= 1
        var audit = NotificationAudit()
        for packet in [a, storedA, b, storedB, b, c, a, c, corrupt, a, corrupt, b] {
            for i in stride(from: 0, to: packet.count, by: 137) {
                audit.receive(Data(packet[i...].prefix(137)))
            }
        }
        precondition(audit.rejected == 2 && audit.rawType == 8 && audit.historyType == 2)
        let live = audit.rawLayouts.cadence
        precondition(live.fullBuffers == 8 && live.adjacent == 1 && live.fullPairs == 1)
        precondition(live.discontinuous == 2 && audit.historyLayouts.cadence.fullPairs == 1)
        // Exercise the post-checksum layout layer separately with altered clock and count fields.
        for (offset, bytes) in [(15, [UInt8](repeating: 255, count: 4)), (15, [0]), (19, [1]),
                                (20, [0]), (24, [101]), (11, [3]), (630, [99])] {
            var changed = b
            changed.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
            var counts = LayoutCounts()
            for packet in [a, changed, c] { counts.count(packet[...]) }
            precondition(counts.cadence.fullPairs == 0)
            precondition(counts.cadence.adjacent == (offset == 630 ? 2 : 0))
        }
    }

    private static func checkOpticalBursts() {
        func record(_ index: UInt8, _ seconds: UInt8, _ burst: UInt16, _ crc: [UInt8],
                    padding: UInt8 = 0) -> Data {
            Data(fixture(88, [0x35, 0x41, 47, 26], [
                11: [index], 15: [seconds], 21: [UInt8(truncatingIfNeeded: burst), UInt8(burst >> 8)], 83: [padding]
            ], crc))
        }
        // First and last deltas reach opposite rails. Adjacent near-rail values must not count.
        let first = fixture(88, [0x35, 0x41, 47, 26], [
            11: [1], 15: [11], 21: [255, 255], 27: [255, 127, 254, 127, 1, 128], 73: [0, 128]
        ], [224, 173, 198, 199])
        guard case .optical(let codes, .max, 2) = CandidateRecord.decode(first[...]) else { preconditionFailure() }
        precondition(codes == [0])
        // A later in-domain sum cannot repair a broken prefix.
        var changed = first
        changed.replaceSubrange(23...30, with: [255, 255, 7, 0, 1, 0, 255, 255])
        guard case .optical([524287], .max, 1) = CandidateRecord.decode(changed[...]) else { preconditionFailure() }
        changed[25] = 8
        guard case .optical([], .max, 1) = CandidateRecord.decode(changed[...]) else { preconditionFailure() }
        var audit = NotificationAudit()
        audit.receive(Data(first.dropLast()))
        precondition(audit.historyLayouts.r26Report == nil)
        // The burst counter wraps to zero and then changes only in its high byte.
        audit.receive(Data(first.suffix(1)) + record(2, 12, 0, [72, 3, 18, 60]))
        audit.receive(record(3, 13, 0, [58, 35, 219, 30]) + record(4, 15, 0, [106, 67, 86, 197]))
        audit.receive(record(5, 16, 256, [76, 133, 171, 225]) + record(6, 17, 256, [99, 27, 139, 247]))
        let expected = "sameBurst+1s 2 sameBurstGap 1 burstChanges 2 deltaRailsIncludingRepeats 2"
        precondition(audit.historyLayouts.r26Report == expected && audit.historyType == 6)

        // A conflicting index, a malformed layout and a broken checksum each break the comparison.
        let seventh = record(7, 18, 256, [168, 197, 57, 164])
        audit.receive(record(6, 17, 512, [178, 61, 214, 246]) + seventh)
        audit.receive(record(7, 18, 256, [62, 245, 62, 211], padding: 1))
        audit.receive(record(8, 19, 256, [73, 222, 108, 8]))
        var damaged = Data(first)
        damaged[27] ^= 1
        audit.receive(damaged)
        audit.receive(record(9, 20, 256, [240, 253, 41, 185]))
        precondition(audit.rejected == 1 && audit.historyType == 11 && audit.historyLayouts.r26Report == expected)

        var replay = NotificationAudit()
        replay.receive(Data(first + first))
        precondition(replay.historyLayouts.r26Report ==
            "sameBurst+1s 0 sameBurstGap 0 burstChanges 0 deltaRailsIncludingRepeats 4")
    }

    private static func checkHistoryOrder() {
        func summary(_ id: UInt8, _ seconds: UInt8, _ crc: [UInt8], count: UInt8 = 0) -> [UInt8] {
            fixture(124, [0x3f, 0xb1, 47, 18], [11: [id], 15: [seconds], 23: [count]], crc)
        }
        func motion(_ id: UInt8, _ seconds: UInt8, _ crc: [UInt8]) -> [UInt8] {
            fixture(1244, [0x5c, 0x70, 47, 21], [
                11: [id], 15: [seconds], 21: [4, 100, 0, 1, 0, 3], 628: [100, 0, 0, 0, 5]
            ], crc)
        }
        let a = summary(9, 100, [238, 199, 94, 78])
        let b = summary(10, 101, [40, 114, 28, 4])
        let delayed = fixture(88, [0x35, 0x41, 47, 26], [11: [4], 15: [90]], [6, 222, 110, 59])
        let next = fixture(88, [0x35, 0x41, 47, 26], [11: [5], 15: [91]], [116, 254, 167, 25])
        let stream = [a, motion(9, 100, [184, 99, 91, 218]), delayed, b, next,
                      motion(10, 101, [11, 217, 143, 55]), b].flatMap { $0 }
        var observer = NotificationAudit()
        for i in stride(from: 0, to: stream.count, by: 93) {
            observer.receive(Data(stream[i...].prefix(93)))
        }
        precondition(observer.historyType == 7 && observer.rejected == 0)
        precondition(observer.historyLayouts.order.report ==
            "seconds +1 3 same 0 later 0 earlier 0 indexBack 0 repeat 1 conflict 0")
        for frame in [summary(10, 101, [57, 215, 169, 113], count: 1),
                      summary(10, 102, [102, 20, 180, 188]), b,
                      summary(11, 101, [86, 3, 96, 193]), summary(12, 104, [17, 236, 3, 167]),
                      summary(13, 103, [218, 104, 229, 85]), a] {
            observer.receive(Data(frame))
        }
        let expected = "seconds +1 3 same 1 later 1 earlier 1 indexBack 1 repeat 1 conflict 3"
        precondition(observer.historyLayouts.order.report == expected)
        // Never join across a malformed layout or a failed envelope.
        observer.receive(Data(summary(14, 104, [184, 63, 152, 142], count: 5)))
        observer.receive(Data(b))
        var corrupt = b
        corrupt[15] ^= 1
        observer.receive(Data(corrupt))
        observer.receive(Data(b))
        precondition(observer.rejected == 1 && observer.historyLayouts.order.report == expected)

        var wide = NotificationAudit()
        let maximum = [UInt8](repeating: 255, count: 4)
        func add(_ id: [UInt8], _ seconds: [UInt8], _ crc: [UInt8]) {
            wide.receive(Data(fixture(124, [0x3f, 0xb1, 47, 18], [11: id, 15: seconds], crc)))
        }
        add([255], [255], [200, 233, 61, 129])
        add([0, 1], [0, 1], [184, 36, 12, 178])
        add([1, 1], maximum, [2, 167, 53, 253])
        add([2, 1], [0], [232, 0, 59, 239])
        add(maximum, [1], [193, 203, 9, 175])
        add([0], [2], [166, 98, 231, 30])
        precondition(wide.historyType == 6 && wide.rejected == 0)
        precondition(wide.historyLayouts.order.report ==
            "seconds +1 2 same 0 later 1 earlier 1 indexBack 1 repeat 0 conflict 0")
    }

    private static func checkOpticalBlocks() {
        let header: [UInt8] = [181, 179, 47, 20]
        let populated = fixture(2140, header, [
            10: [0x81], 26: [2, 1, 0, 0, 2, 0, 0, 3], 40: [4],
            47: [0, 0, 248, 255, 255, 255, 7, 0, 77], 247: [255, 255, 255, 255, 4, 3, 2, 0],
            469: [91], 870: [1], 891: [42], 1091: [9],
            1292: [1, 7, 0, 0, 8, 0, 0, 9], 1306: [10], 1313: [11], 1513: [12],
            1714: [50], 1931: [34], 2131: [254, 255, 255, 255]
        ], [128, 50, 184, 61])
        guard case .opticalBlocks(let blocks) = CandidateRecord.decode(populated[...]) else { preconditionFailure() }
        precondition(blocks.map { $0.a.samples.count } == [2, 0, 1, 1, 50])
        precondition(blocks.map { $0.b.samples.count } == [2, 0, 1, 1, 50])
        precondition(blocks[0].a.samples == [-524288, 524287] && blocks[0].b.samples == [-1, 0x020304])
        precondition(blocks[2].a.samples == [42] && blocks[2].b.samples == [9])
        precondition(blocks[3].a.source == 7 && blocks[3].a.detector == 9 && blocks[3].a.samples == [11])
        precondition(blocks[3].b.source == 8 && blocks[3].b.detector == 10 && blocks[3].b.samples == [12])
        precondition(blocks[4].a.samples.last == 34 && blocks[4].b.samples.last == -2)
        var configured = populated
        for (i, byte) in [25, 447, 869, 1291, 1713].enumerated() { configured[byte] = UInt8(i + 1) }
        guard case .opticalBlocks(let changed) = CandidateRecord.decode(configured[...]) else { preconditionFailure() }
        precondition(changed.map(\.configuration) == [1, 2, 3, 4, 5])
        precondition(changed.map(\.a.samples) == blocks.map(\.a.samples))
        precondition(changed.map(\.b.samples) == blocks.map(\.b.samples))
        for size in 0..<populated.count {
            if case .opticalBlocks = CandidateRecord.decode(populated.prefix(size)) { preconditionFailure() }
        }
        let empty = fixture(2140, header, [:], [236, 18, 45, 186])
        let overfull = fixture(2140, header, [1714: [51]], [207, 10, 211, 194])
        let reserved = fixture(2140, header, [2135: [1]], [122, 34, 42, 205])
        let live = fixture(2140, [181, 179, 43, 20], [:], [15, 103, 53, 91])
        var outbound = populated
        outbound.replaceSubrange(4..<8, with: [0, 0, 180, 35])
        var audit = NotificationAudit()
        for frame in [populated, empty, overfull, reserved, live, outbound] {
            for i in stride(from: 0, to: frame.count - 1, by: 127) {
                audit.receive(Data(frame.dropLast()[i...].prefix(127)))
            }
            precondition(audit.partial)
            audit.receive(Data(frame.suffix(1)))
        }
        precondition(audit.valid == 6 && audit.inbound == 5 && audit.historyType == 4 && audit.rejected == 0)
        precondition(audit.historyLayouts.report == "R16 0 R17 0 R18 0 R20 1 R20empty 1 R21 0 R26 0 mismatch 2 unknown 0")
        precondition(audit.rawLayouts.report.hasSuffix("mismatch 0 unknown 0 liveR20ShapeOnly 0 emptyShape 1"))
        let rawHeader: [UInt8] = [181, 179, 43, 20]
        let candidate = fixture(2140, rawHeader, [26: [2], 1714: [50]], [3, 252, 131, 191])
        let tooMany = fixture(2140, rawHeader, [26: [2], 1714: [51]], [156, 181, 140, 23])
        let badTail = fixture(2140, rawHeader, [26: [2], 2135: [1]], [41, 157, 117, 24])
        var broken = candidate
        broken[26] ^= 1
        var rawOnly = NotificationAudit()
        for frame in [candidate, tooMany, badTail, broken] {
            for i in stride(from: 0, to: frame.count, by: 113) {
                rawOnly.receive(Data(frame[i...].prefix(113)))
            }
        }
        precondition(rawOnly.rawLayouts.report.hasSuffix("mismatch 2 unknown 0 liveR20ShapeOnly 1 emptyShape 0"))
        precondition(rawOnly.rejected == 1 && rawOnly.historyType == 0)
        precondition(rawOnly.rawLayouts.sampleReport == LayoutCounts().sampleReport)
        precondition(audit.rawLayouts.sampleReport == LayoutCounts().sampleReport)
        let counts = audit.historyLayouts.sampleReport
        precondition(counts.contains("R20AbyBlock 2,0,1,1,50 R20BbyBlock 2,0,1,1,50 R20AsourceSwitches 2 R20BsourceSwitches 2"))
        var damaged = populated
        damaged[6] ^= 1
        audit.receive(Data(damaged.prefix(8)))
        damaged = populated
        damaged[11] ^= 1
        for i in stride(from: 0, to: damaged.count, by: 512) {
            audit.receive(Data(damaged[i...].prefix(512)))
        }
        precondition(audit.rejectionSummary == "0 0 0 1 1" && !audit.partial && audit.historyType == 4)
        precondition(audit.historyLayouts.sampleReport == counts)

        // A malformed final block invalidates the earlier ones. Only A switches between
        // adjacent populated blocks. Empty blocks and frame boundaries break comparisons.
        func switched(_ last: UInt8, _ crc: [UInt8]) -> [UInt8] {
            fixture(2140, header, [26: [1, 1, 0, 0, 4], 448: [2, 2, 0, 0, 4], 1714: [last, 3, 0, 0, 5]], crc)
        }
        let valid = switched(1, [204, 199, 5, 86])
        var channel = NotificationAudit()
        for frame in [switched(51, [112, 150, 244, 134]), valid, valid] {
            for i in stride(from: 0, to: frame.count, by: 512) {
                channel.receive(Data(frame[i...].prefix(512)))
            }
        }
        precondition(channel.historyType == 3 && channel.historyLayouts.report.contains("mismatch 1 "))
        precondition(channel.historyLayouts.sampleReport.contains(
            "R20AbyBlock 2,4,0,0,2 R20BbyBlock 2,4,0,0,2 R20AsourceSwitches 2 R20BsourceSwitches 0"))
    }

    private static func checkEventShape() {
        // Same synthetic event, independent CRCs, two actual bytes and two padding bytes.
        let prefix = Data([170, 1, 20, 0, 1, 0, 33, 177, 48, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        let good = prefix + Data([2, 0, 1, 2, 0, 0, 182, 28, 83, 235])
        let long = prefix + Data([6, 0, 1, 2, 0, 0, 160, 94, 194, 112])
        let padding = prefix + Data([2, 0, 1, 2, 4, 0, 178, 217, 63, 143])
        var audit = NotificationAudit()
        audit.receive(good + long + padding, at: Date(timeIntervalSince1970: 60))
        audit.receive(good, at: Date(timeIntervalSince1970: 61))
        precondition(audit.eventType == 4 && audit.sizedEvents == 2 && audit.nearClock == 1)
    }

    private static func checkChunks() {
        // CRC-16/XMODEM check string and an independent two-byte length fixture.
        let bytes = Data("123456789".utf8)
        let single = Data([8]) + bytes + Data([0xc3, 0x31])
        for i in 1...bytes.count {
            var check = ChunkIntegrity()
            check.receive(Data([0x48, 9]) + bytes.prefix(i))
            precondition(check.partial && check.valid == 0)
            check.receive(Data([0x80, UInt8(i)]) + bytes.dropFirst(i) + Data([0xc3, 0x31]))
            precondition(!check.partial && check.valid == 1 && check.rejected == 0)
        }
        var check = ChunkIntegrity()
        check.receive(Data([0x48, 0x81, 1]) + Data(repeating: 12, count: 64))
        check.receive(Data([0xc0, 64]) + Data(repeating: 12, count: 64))
        check.receive(Data([0x80, 0x80, 1, 12, 0x72, 0x41]))
        precondition(check.valid == 1 && !check.partial)
        for malformed in [Data(), Data([9, 0, 0, 0]), Data([0x48, 0x80]), Data([0x48, 0xff, 0x7f, 1]),
                          Data([0x80, 1, 1, 2]), Data([8, 1, 2]), Data(repeating: 8, count: 513),
                          Data(single.dropLast()) + Data([0])] {
            let prior = check.rejected
            check.receive(malformed)
            precondition(!check.partial && check.rejected == prior + 1)
        }
        check.receive(Data([0x48, 9, 49]))
        check.receive(Data([0x80, 2]) + bytes.dropFirst() + Data([0xc3, 0x31]))
        check.receive(Data([0x48, 10, 49]))
        check.receive(Data([0x80, 1]) + bytes.dropFirst() + Data([0xc3, 0x31]))
        precondition(check.valid == 1 && check.rejected == 10 && !check.partial)
        check.receive(single)
        precondition(check.valid == 2 && !check.partial)
    }

    private static func checkRequests() {
        precondition(ProbeReason.windowFailure(controlCallbacks: 0, pendingReleases: 0) == .hrTimeout)
        precondition(ProbeReason.windowFailure(controlCallbacks: 1, pendingReleases: 1) == .release)
        precondition(ProbeReason.windowFailure(controlCallbacks: 1, pendingReleases: 0) == nil)
        func att(_ code: CBATTError.Code) -> NSError { NSError(domain: CBATTErrorDomain, code: code.rawValue) }
        func cb(_ code: CBError.Code) -> NSError { NSError(domain: CBErrorDomain, code: code.rawValue) }
        precondition(ProbeReason.classify(att(.insufficientAuthentication)) == .attAuthentication)
        precondition(ProbeReason.classify(att(.insufficientAuthorization)) == .attAuthorization)
        precondition(ProbeReason.classify(att(.insufficientEncryption)) == .attEncryption)
        precondition(ProbeReason.classify(att(.insufficientEncryptionKeySize)) == .attEncryption)
        precondition(ProbeReason.classify(att(.writeNotPermitted)) == .attOther)
        precondition(ProbeReason.classify(cb(.encryptionTimedOut)) == .cbEncryption)
        precondition(ProbeReason.classify(cb(.peerRemovedPairingInformation)) == .cbPairing)
        precondition(ProbeReason.classify(cb(.peripheralDisconnected)) == .cbDisconnected)
        precondition(ProbeReason.classify(cb(.unknown)) == .cbOther)
        precondition(ProbeReason.classify(NSError(domain: "synthetic", code: 5)) == .otherError)

        final class Item {}
        let a = Item(), b = Item()
        var requests = ProbeRequests<Item>()
        requests.channels = [a, b]
        precondition(requests.nextEnable() == nil)
        requests.hasControl = true
        precondition(requests.nextEnable() === a && requests.nextEnable() == nil)
        var denied = requests
        precondition(denied.confirm(a, notifying: false, error: att(.insufficientAuthorization)) == .attAuthorization)
        precondition(denied.cancel().isEmpty)
        var inactive = requests
        precondition(inactive.confirm(a, notifying: false, error: nil) == .notNotifying)
        precondition(inactive.cancel().isEmpty)
        var mismatch = requests
        precondition(mismatch.confirm(Item(), notifying: true, error: nil) == .channel)
        let pending = mismatch.cancel()
        precondition(pending.count == 1 && pending.first === a)
        precondition(mismatch.confirm(a, notifying: true, error: nil) == .channel && mismatch.cancel().isEmpty)
        precondition(requests.confirm(b, notifying: true, error: nil) == .order)
        precondition(requests.confirm(a, notifying: true, error: nil) == nil)
        var stale = requests
        precondition(stale.nextEnable() === b)
        precondition(stale.confirm(b, notifying: true, error: att(.invalidHandle)) == .attInvalidHandle)
        let release = stale.cancel(excluding: b)
        precondition(release.count == 1 && release.first === a)
        precondition(requests.nextEnable() === b && requests.confirm(b, notifying: true, error: nil) == nil)
        precondition(requests.nextEnable() == nil && requests.nextDisable() === b)
        var interrupted = requests
        precondition(interrupted.confirm(b, notifying: true, error: nil) == .stillNotifying)
        let remaining = interrupted.cancel()
        precondition(remaining.count == 1 && remaining.first === a)
        precondition(requests.confirm(b, notifying: false, error: nil) == nil)
        precondition(requests.nextDisable() === a && requests.confirm(a, notifying: false, error: nil) == nil)
        precondition(requests.nextDisable() == nil && requests.cancel().isEmpty)
    }
}
