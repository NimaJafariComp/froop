import Foundation
import zlib

// Invented frames with independently calculated header CRC and Python zlib checksums.
@main
struct SensorReviewCheck {
    static let revision = "50.44.1.0"
    private static let transitionFrame = Data([170, 1, 48, 0, 1, 0, 43, 65, 48, 1, 120, 0, 51, 0, 0, 0, 0, 0, 32, 0, 1, 2, 3, 0, 1, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 0, 205, 148, 251, 51])

    static func receipt(_ data: Data, _ id: Int64, route: UInt8 = 5, recording: Int64 = 1,
                        elapsed: Double? = nil, firmware: String = revision, received: Date? = nil) -> SensorReceipt {
        .init(recording: recording, id: id, anchor: 1, received: received ?? Date(timeIntervalSince1970: Double(id)),
              elapsed: elapsed ?? Double(id), route: route, revision: firmware, frame: data)
    }

    static func main() async throws {
        var motion = [UInt8](repeating: 0, count: 1244)
        motion[0..<12] = [170,1,212,4,1,0,92,112,43,21,0,7]
        motion[15] = 42
        motion[22..<30] = [100,0,100,0,3,0,255,255]
        motion[228] = 1
        motion[428] = 5
        motion[628..<634] = [100,0,100,0,5,2]
        motion[640] = 2
        motion[840] = 3
        motion[1040..<1042] = [252,255]
        motion[1240...] = [45,134,171,38]

        var light = [UInt8](repeating: 0, count: 2140)
        light[0..<12] = [170,1,84,8,1,0,181,179,43,20,0,7]
        light[15] = 42
        light[23] = 25
        for i in [26,1292,1714] {
            light[i..<(i+8)] = [25,4,1,0,5,0,0,3]
            light[i+14] = 7
            light[(i+21)..<(i+25)] = [255,255,255,255]
            light[i+221] = 2
        }
        light[2136...] = [118,172,109,33]

        checkOpticalTiming(light)
        var review = SensorReview()
        var storedLight = light
        storedLight[8] = 47
        storedLight[1291] = 255
        storedLight[1293] = 99
        let storedCRC = storedLight[8..<2136].withUnsafeBytes { crc32(0, $0.baseAddress, 2128) }
        for j in 0..<4 { storedLight[2136+j] = UInt8(truncatingIfNeeded: storedCRC >> (8*j)) }
        var historical = SensorReview()
        historical.append(receipt(Data(storedLight), 1))
        guard case let .optical(frame) = historical.additional?.detail else { preconditionFailure() }
        let fourth = frame.blocks[3]
        precondition(fourth.a.settings.configuration == 255 && fourth.a.source == 99 && fourth.a.detector == 3)
        precondition(fourth.b.source == 5 && fourth.b.detector == 7 && fourth.b.settings.drive == 0)
        precondition(frame.blocks[4].a.source == 4 && frame.blocks[1].a.samples.isEmpty && historical.optical.isEmpty)
        var opticalHistory = SensorReview.Window()
        opticalHistory.append(receipt(Data(storedLight), 1))
        precondition(opticalHistory.storedOptics.r20 == 1 && opticalHistory.storedOptics.codes == 150)
        precondition(opticalHistory.opticalPackets == 0 && opticalHistory.opticalWindows == 0)
        var accepted = [SensorReceipt]()
        var parser = StreamFrames()
        let stream = motion + light
        for i in stride(from: 0, to: stream.count, by: 185) {
            let ok = parser.receive(Data(stream[i..<min(i+185,stream.count)])) { frame in
                precondition(SensorReview.accepts(frame, revision: revision))
                let row = receipt(Data(frame), Int64(review.frames + 1))
                accepted.append(row)
                review.append(row)
            }
            precondition(ok)
        }
        precondition(!parser.partial && review.frames == 2 && review.alignedPairs == 1 && review.unscreened == 0)
        precondition(review.acceleration.count == 100 && review.acceleration.first == SIMD3(-1,1,5))
        precondition(review.gyro.count == 100 && review.gyro.first == SIMD3(2,3,-4))
        precondition(review.optical.map(\.count) == [25,25,25,25,25,25])
        precondition(review.optical.map(\.first) == [-1,2,-1,2,-1,2])
        precondition(review.opticalLabels[2] == "4A · S4 D3" && review.opticalLabels.last == "5B · S5 D7")
        precondition(review.motionSeconds == 42 && review.opticalSeconds == 42)
        precondition(review.sourceSeconds == 42 && review.latest == Date(timeIntervalSince1970: 2))
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = LiveDatabase(folder: folder)
        try await database.insert(PhoneReceipt(recording: 1, id: 1, received: Date(timeIntervalSince1970: 0),
                                               elapsed: 0, bpm: 70, startsSegment: false, rrBytes: Data()))
        for row in accepted { try await database.insert(row) }
        let archived = try await LiveDatabase(folder: folder).recentSensors(in: 1)
        precondition(archived == accepted)
        var replay = SensorReview()
        for row in archived { replay.append(row) }
        precondition(replay.acceleration == review.acceleration && replay.gyro == review.gyro &&
                     replay.optical == review.optical && replay.alignedPairs == 1)
        review.append(receipt(Data(light), 3))
        precondition(review.duplicates == 1 && review.frames == 2 && review.alignedPairs == 0)

        var short = motion
        short[24] = 3
        short[1240...] = [175,208,114,207]
        review.append(receipt(Data(short), 1, recording: 2))
        review.append(receipt(Data(light), 2, recording: 2))
        precondition(review.unscreened == 1 && review.acceleration.count == 3 && review.alignedPairs == 0)
        var clipped = motion
        clipped[28..<30] = [0,128]
        clipped[1240...] = [154,141,201,95]
        review.append(receipt(Data(clipped), 1, recording: 3))
        precondition(review.unscreened == 1 && review.acceleration.first?.x == Int16.min)

        var stored = motion
        stored[8] = 47
        stored[21] = 4
        stored[1240...] = [62,15,42,190]
        precondition(!SensorReview.accepts(stored[...], revision: revision))
        precondition(!SensorReview.accepts(motion[...], revision: "other"))
        var damaged = Data(motion)
        damaged[28] ^= 1
        var storedReview = SensorReview()
        storedReview.append(receipt(Data(stored), 1))
        guard case let .motion(full) = storedReview.additional?.detail else { preconditionFailure() }
        precondition(full.full && !full.clipped && full.onGrid && storedReview.motionSeconds == nil)
        precondition(storedReview.acceleration.isEmpty && storedReview.alignedPairs == 0)
        var window = SensorReview.Window()
        window.append(receipt(Data(stored), 1))
        for (i, counts) in [(0,100), (100,0), (2,3), (0,0), (101,1), (1,101), (1,1), (1,1)].enumerated() {
            var bytes = stored
            bytes[24] = UInt8(counts.0)
            bytes[630] = UInt8(counts.1)
            bytes[19] = 1
            bytes[27] = 255
            bytes[633] = 17
            bytes[28..<30] = [0,128]
            if i == 6 { bytes[23] = 1 }
            if i == 7 { bytes[629] = 1 }
            let crc = bytes[8..<1240].withUnsafeBytes { crc32(0, $0.baseAddress, 1232) }
            for j in 0..<4 { bytes[1240+j] = UInt8(truncatingIfNeeded: crc >> (8*j)) }
            let sample = receipt(Data(bytes), Int64(i + 2))
            storedReview.append(sample)
            window.append(sample)
            if i >= 3 { precondition(storedReview.additional == nil); continue }
            guard case let .motion(row) = storedReview.additional?.detail else { preconditionFailure() }
            precondition(row.acceleration.samples.count == counts.0 && row.gyro.samples.count == counts.1)
            precondition(row.acceleration.flags == 255 && row.gyro.flags == 17 && row.fraction == 1)
            precondition(row.clipped == (counts.0 > 0) && !row.onGrid && !row.full)
        }
        precondition(window.storedMotion == 4 && window.invalid == 5 && window.partialMotion == 3)
        precondition(window.clippedMotion == 2 && window.offGridMotion == 3 && window.motionPackets == 0)
        for bytes in [damaged, Data(light.dropLast()), Data(motion + light)] {
            var replay = SensorReview()
            replay.append(receipt(bytes, 1))
            precondition(replay.frames == 0 && replay.rejected == 1 && replay.sourceSeconds == nil)
        }
        try await checkAdditional(database)
        try await checkBufferedClocks(database)
        try await checkCompactClocks(database)
        try await checkCompactPairs(database)
        try await checkMotionWindow(database, template: motion, light: light)
        try await checkHistory(database, storedMotion: Data(stored), storedLight: Data(storedLight))
        let history = LiveDatabase(folder: folder.appending(path: "stored"))
        let origin = Date(timeIntervalSince1970: 0)
        try await history.insert(PhoneReceipt(recording: 1, id: 1, received: origin, elapsed: 0,
                                              bpm: 70, startsSegment: false, rrBytes: Data()))
        try await history.insert(receipt(Data(stored), 1))
        try await history.insert(receipt(Data(storedLight), 2))
        let first = try await history.sensorWindow(in: DateInterval(start: origin, duration: 2))
        precondition(first.storedMotion == 1 && first.storedOptics.packets == 0)
        let both = try await history.sensorWindow(in: DateInterval(start: origin, duration: 3))
        precondition(both.storedMotion == 1 && both.storedOptics.codes == 150 && both.invalid == 0)
        precondition(both.motionPackets == 0 && both.opticalPackets == 0 && both.motionWindows == 0)
        try await history.insert(receipt(Data(stored), 3))
        try await history.insert(receipt(Data(storedLight), 4))
        let copies = try await history.sensorWindow(in: DateInterval(start: origin, duration: 5))
        precondition(copies.storedMotion == 1 && copies.storedOptics.codes == 150)
        precondition(copies.repeatsByInput == [.optical:1, .motion:1] && copies.conflictsByInput.isEmpty)
        checkSteps()
        try await checkStepHours(LiveDatabase(folder: folder.appending(path: "hourly-steps")))
        checkWear()
        print("MG raw review passed signed axes, optical slots, clocks, steps, wear and recovery checks")
    }

    static func checkOpticalTiming(_ light: [UInt8]) {
        func packet(_ second: UInt8, stored: Bool = false, hz: UInt8 = 25,
                    edit: (inout [UInt8]) -> Void = { _ in }) -> Data {
            var bytes = light
            bytes[8] = stored ? 47 : 43
            bytes[10] = hz == 25 ? 129 : 1
            bytes[11] = second
            bytes[15] = second
            bytes[23] = hz
            for base in [26,1292,1714] { bytes[base] = hz }
            bytes[34...39] = [255,255,255,255,0,128]
            bytes[1294] = 0
            edit(&bytes)
            let crc = bytes[8..<2136].withUnsafeBytes { crc32(0, $0.baseAddress, 2128) }
            for j in 0..<4 { bytes[2136+j] = UInt8(truncatingIfNeeded: crc >> (8*j)) }
            return Data(bytes)
        }
        let first = packet(42), next = packet(43)
        for stored in [false, true] {
            var review = SensorReview()
            review.append(receipt(packet(42, stored: stored), 1))
            let frame: OpticalFrame?
            if case .optical(let f) = review.additional?.detail { frame = f } else { frame = review.liveOpticalFrame }
            guard let frame else { preconditionFailure() }
            precondition(frame.maverickRateHz == 25 && frame.ambientCandidate)
            precondition(frame.inputs == [1, 2, 3, 6, 5])
            var activity = SensorReview.Window()
            for n in 1...4 {
                let data = packet(UInt8(40+n), stored: stored) { bytes in
                    guard n == 2 || n == 3 else { return }
                    for base in [448,870] {
                        bytes[(base-1)...(base+420)] = Array(bytes[25...446])[...]
                        bytes[base+1] = base == 448 ? 3 : 2
                    }
                }
                activity.append(receipt(data, Int64(n)))
            }
            activity.finish()
            let pair = (stored ? activity.storedTiming : activity.liveTiming).pairActivity
            precondition(pair.pairedFrames == 2 && pair.boundedRuns == 1 && pair.longestBoundedRun == 2)
            precondition(SensorReview.OpticalSource.blocks(frame) == [.selected(4), .empty, .empty, .noDrive, .selected(4)])
            precondition(frame.blocks[0].a.settings.range == .max && frame.blocks[0].a.settings.offset == .min)
            precondition(frame.blocks[3].b.settings.routeBit == 1 && frame.blocks[0].a.settings.routeBit == 0)
            let routes = OpticalFrame.screened(frame.blocks)
            precondition(routes[1]?.peerDrive == 1 && routes[1]?.singleDriveSource == 4)
            for hz: UInt8 in [25, 50] {
                var window = SensorReview.Window()
                window.append(receipt(packet(42, stored: stored, hz: hz), 1))
                window.append(receipt(packet(43, stored: stored, hz: hz), 2))
                let timing = stored ? window.storedTiming : window.liveTiming
                precondition(timing.stable25 == (hz == 25 ? 1 : 0) && timing.stable50 == (hz == 50 ? 1 : 0))
                precondition(timing.configured25 + timing.configured50 == 2 && timing.unknown == 0)
                precondition(timing.screenedPackets == 2 && timing.singleSelector == 2 && timing.multipleSelectors == 0)
                var selectorWindow = SensorReview.Window()
                selectorWindow.append(receipt(packet(42, stored: stored, hz: hz) { $0[1715] = 9 }, 1))
                selectorWindow.append(receipt(packet(43, stored: stored, hz: hz) {
                    $0[1715] = 9
                    $0[1719] = 1
                }, 2))
                selectorWindow.append(receipt(packet(44, stored: stored, hz: hz) {
                    $0[28] = 0
                    $0[1716] = 0
                }, 3))
                let counts = stored ? selectorWindow.storedTiming : selectorWindow.liveTiming
                precondition(counts.screenedPackets == 3 && counts.singleSelector == 1 && counts.multipleSelectors == 1)
                let firstPair = SensorReview.Window.OpticalTiming.Path(first: 1, second: 5, rate: Int(hz))
                let otherPair = SensorReview.Window.OpticalTiming.Path(first: 4, second: 5, rate: Int(hz))
                precondition(counts.longestRuns == [firstPair: 1])
                func burst(_ second: UInt8, change: (inout [UInt8]) -> Void = { _ in }) -> Data {
                    packet(second, stored: stored, hz: hz) {
                        $0[1294] = 1
                        $0[1715] = 9
                        change(&$0)
                    }
                }
                var series = SensorReview.Window()
                for n in 1...5 {
                    let data = burst(UInt8(40+n)) { bytes in
                        if n == 3 { bytes[47...50] = [255,255,7,0] } // Rail on block 1 only.
                    }
                    series.append(receipt(data, Int64(n)))
                }
                series.finish()
                let result = stored ? series.storedTiming : series.liveTiming
                precondition(result.longestRuns == [firstPair: 2, otherPair: 5])
                precondition(result.multipleSelectors == 4 && result.screenedPackets == 4)
                var duplicate = SensorReview.Window()
                for (i, second) in [41,42,43,42].enumerated() {
                    duplicate.append(receipt(burst(UInt8(second)), Int64(i+1)))
                }
                duplicate.finish()
                let withheld = stored ? duplicate.storedTiming : duplicate.liveTiming
                precondition(withheld.longestRuns.isEmpty && withheld.excludedSegments == 1)
                var switched = SensorReview.Window()
                switched.append(receipt(burst(41), 1))
                switched.append(receipt(burst(42) { $0[38] = 1 }, 2))
                switched.append(receipt(burst(43), 4))
                switched.finish()
                let split = stored ? switched.storedTiming : switched.liveTiming
                precondition(split.longestRuns == [firstPair: 1, otherPair: 2])
                var lag = SensorReview.Window()
                lag.append(receipt(burst(41), 1))
                lag.append(receipt(burst(42), 2, elapsed: 5))
                let delayed = stored ? lag.storedTiming : lag.liveTiming
                precondition(delayed.longestRuns[firstPair] == (stored ? 2 : 1))
                precondition(window.opticalWindows == 0)
            }
        }
        var both = SensorReview()
        both.append(receipt(packet(42) { $0[31] = 2 }, 1))
        guard let active = both.liveOpticalFrame else { preconditionFailure() }
        precondition(SensorReview.OpticalSource.blocks(active)[0] == .bothDrives)
        for (offset, value, expected): (Int, UInt8, SensorReview.OpticalSource) in [
            (10, 0, .unknownRate), (19, 1, .invalidClock), (25, 1, .unscreened), (27, 0, .unknownSelector)
        ] {
            var example = SensorReview()
            example.append(receipt(packet(42) { $0[offset] = value }, 1))
            guard let optical = example.liveOpticalFrame else { preconditionFailure() }
            precondition(SensorReview.OpticalSource.blocks(optical)[0] == expected)
        }
        let routes = OpticalFrame.screened(active.blocks)
        precondition(routes[0]?.peerDrive == 2 && routes[0]?.singleDriveSource == nil)
        for offset in [10, 21, 25, 26, 27, 31, 33, 34, 38, 1291] {
            var changed = SensorReview.Window()
            changed.append(receipt(first, 1))
            changed.append(receipt(packet(43) { $0[offset] ^= 1 }, 2))
            precondition(changed.liveTiming.stable25 == 0 && changed.opticalPackets == 2)
        }
        for row in [receipt(first, 2), receipt(next, 3), receipt(next, 2, route: 4),
                    receipt(next, 2, recording: 2), receipt(next, 2, elapsed: 4)] {
            var split = SensorReview.Window()
            split.append(receipt(first, 1))
            split.append(row)
            precondition(split.liveTiming.stable25 == 0)
        }
        for hz: UInt8 in [25, 50] {
            var conflict = SensorReview.Window()
            let frames = [packet(42, hz: hz), packet(43, hz: hz),
                          packet(43, hz: hz) { $0[38] = 1 }, packet(44, hz: hz) { $0[38] = 1 }]
            for (i, frame) in frames.enumerated() { conflict.append(receipt(frame, Int64(i+1))) }
            precondition(conflict.liveTiming.stable25 == 0 && conflict.liveTiming.stable50 == 0)
            conflict.append(receipt(packet(45, hz: hz) { $0[38] = 1 }, 5))
            precondition(conflict.liveTiming.stable25 + conflict.liveTiming.stable50 == 1)
        }
        var unknown = SensorReview.Window()
        unknown.append(receipt(Data(light), 1))
        precondition(unknown.liveTiming.unknown == 1 && unknown.liveTiming.configured25 == 0)
    }

    // B222 and B282 synthetic fixtures. START and END sequences wrap.
    static let historyStart = Data([170,1,44,0,1,0,44,209,49,254,1,232,3,0,0,209,2,
                                    3,0,0,128,82,0,0,0,3,0,0,0,50,0,0,0,44,0,0,0,1,0,0,0,0,0,0,0,
                                    11,240,9,183,106,69,240])
    static let historyEnd = Data([170,1,28,0,1,0,35,209,49,1,2,232,3,0,0,243,2,
                                  2,0,0,0,239,190,173,222,0,1,0,0,0,0,0,20,72,237,134])

    static func checkHistory(_ database: LiveDatabase, storedMotion: Data, storedLight: Data) async throws {
        let start = historyStart, end = historyEnd
        let event = Data([170,1,16,0,1,0,32,129,48,0,10,0,123,0,0,0,0,0,0,0,100,237,228,137])
        func changed(_ bytes: Data, at offset: Int, to value: UInt32) -> Data {
            var result = bytes
            for i in 0..<4 { result[offset+i] = UInt8(truncatingIfNeeded: value >> (8*i)) }
            let tail = result.count - 4
            let crc = result[8..<tail].withUnsafeBytes { crc32(0, $0.baseAddress, UInt32(tail-8)) }
            for i in 0..<4 { result[tail+i] = UInt8(truncatingIfNeeded: crc >> (8*i)) }
            return result
        }
        func save(_ id: Int64, _ frames: [Data], split: Bool = false,
                  receiptTimeOffset: TimeInterval = 0) async throws -> [SensorReceipt] {
            try await database.insert(PhoneReceipt(recording: id, id: 1, received: Date(timeIntervalSince1970: 0),
                elapsed: 0, bpm: 65, startsSegment: false, rrBytes: Data()))
            let rows = frames.enumerated().map { index, frame in
                receipt(frame, Int64(index + 1), route: split && index == 1 ? 4 : 5, recording: id,
                        received: Date(timeIntervalSince1970: receiptTimeOffset + Double(index + 1)))
            }
            for row in rows { try await database.insert(row) }
            return rows
        }
        let noHistory = try await database.latestHistory()
        if case .some = noHistory { preconditionFailure() }
        let batch = try await save(101, [start, storedLight, storedMotion, end])
        guard case .saved(101, let transfer, 2, nil) = try await database.latestHistory() else { preconditionFailure() }
        precondition(transfer.id == 4 && transfer.received == batch.last?.received)
        let saved = try await database.checkHistory(in: 101, endingAt: 4)
        let matched = try await database.checkHistory(in: 101, endingAt: 4, received: batch)
        precondition(saved == .savedCount(2) && matched == .matchedCapture(records: 2, events: 0))
        let withoutSummaries = try await database.historyReview(in: 101, endingAt: 4)
        precondition(withoutSummaries.check == .savedCount(2) && withoutSummaries.summaries.isEmpty)
        var altered = batch
        altered[1] = receipt(changed(storedLight, at: 47, to: 123), 2, recording: 101)
        let mismatch = try await database.checkHistory(in: 101, endingAt: 4, received: altered)
        precondition(mismatch == .differentCapture)
        let page = try await database.sensorReplay(in: 101, after: 3, limit: 1)
        guard case .end(2) = page.first?.marker else { preconditionFailure() }
        precondition(page.first?.markerOrdinal == 4 && page.first?.sourceSeconds == nil)
        let mixed = try await save(102, [start, storedMotion, event, end], receiptTimeOffset: 10)
        guard case .unverified(let received) = try await database.latestHistory() else { preconditionFailure() }
        precondition(received == mixed.last?.received)
        let unknown = try await database.checkHistory(in: 102, endingAt: 4)
        let historical = try await database.checkHistory(in: 102, endingAt: 4, received: mixed, historicalEvents: [3])
        precondition(unknown == .ambiguousEvent && historical == .matchedCapture(records: 1, events: 1))
        var corrupt = storedLight
        corrupt[32] ^= 1
        let bad = [[start,storedLight,storedLight,end], [start,storedLight,Data(),end],
                   [start,storedLight,corrupt,end], [start,storedLight,storedMotion,changed(end, at: 17, to: 3)],
                   [changed(start, at: 33, to: 41),storedLight,storedMotion,end],
                   [start,start,storedMotion,end], [start,storedLight,storedMotion,end]]
        for (i, frames) in bad.enumerated() {
            let recording = Int64(110+i)
            let rows = try await save(recording, frames, split: i == bad.count - 1)
            let check = try await database.checkHistory(in: recording, endingAt: 4, received: rows)
            precondition(check == .incomplete)
        }
        var summary = Data(repeating: 0, count: 124)
        summary.replaceSubrange(0..<16, with: [170,1,116,0,1,0,63,177,47,18,0,3,0,0,0,51])
        summary = changed(summary, at: 15, to: 51)
        let skipped = changed(changed(summary, at: 11, to: 4), at: 15, to: 53)
        let missing = try await save(119, [start, summary, skipped, end])
        let gap = try await database.checkHistory(in: 119, endingAt: 4, received: missing)
        precondition(gap == .summaryDiscontinuity)
        let gappedReview = try await database.historyReview(in: 119, endingAt: 4)
        precondition(gappedReview.check == .summaryDiscontinuity && gappedReview.summaries.isEmpty)
        let condition = Data([170,1,28,0,1,0,35,209,48,1,29,0,51,0,0,0,0,0,11,0,1,0,1,0,244,1,17,3,3,2,255,0,114,172,151,92])
        _ = try await save(121, [condition, condition])
        let projected = try await database.sensorWindow(in: DateInterval(start: Date(timeIntervalSince1970: 0), duration: 3))
        guard let reading = projected.power.latest[29]?.report else { preconditionFailure() }
        precondition(projected.power.counts[29] == 2 && reading.seconds == 51)
        precondition(reading.value == .condition(pages: 65537, fillTenths: 500, levelTenths: 785, flash: 3, flag: 2, wrist: 255))
        var view = SensorReview()
        view.append(receipt(condition, 1))
        precondition(view.power != nil && view.wearEvent == nil && view.reportedOnBody == nil)
        view.append(receipt(storedMotion, 2))
        precondition(view.power == nil)
        for invalid in [changed(condition, at: 12, to: 0), changed(condition, at: 26, to: 1001),
                        changed(condition, at: 18, to: 13), changed(condition, at: 28, to: 0x01000000),
                        changed(condition, at: 28, to: 0x00000300)] {
            var review = SensorReview()
            review.append(receipt(invalid, 1))
            precondition(review.rejected == 1 && review.power == nil)
        }
        let marked = try await save(122, [start, condition, event, end, condition])
        let clipped = try await database.sensorReplay(in: 122, after: 1, limit: 2)
        precondition(clipped.last?.gaps == 2 && clipped.first?.power == nil && clipped.last?.wearEvent == nil)
        let after = try await database.sensorReplay(in: 122, after: 4, limit: 1)
        precondition(after.first?.power?.value == reading.value)
        let readback = try await database.checkHistory(in: 122, endingAt: 4,
                                                       received: Array(marked.prefix(4)), historicalEvents: [2,3])
        precondition(readback == .matchedCapture(records: 0, events: 2))
        let restricted = try await database.sensorWindow(in: DateInterval(start: Date(timeIntervalSince1970: 2), duration: 1))
        precondition(restricted.power.counts[29] == 1) // Only recording 121, outside any transfer.
        let level = Data([170, 1, 36, 0, 1, 0, 46, 177, 48, 1, 3, 0, 51, 0, 0, 0, 0, 0, 19, 0, 2, 17, 3, 0, 0, 60, 15, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 72, 126, 250, 31])
        let gauge = Data([170, 1, 28, 0, 1, 0, 35, 209, 48, 1, 63, 0, 51, 0, 0, 0, 0, 0, 12, 0, 3, 0, 128, 255, 255, 255, 255, 5, 0, 9, 0, 0, 231, 194, 199, 116])
        let charger = Data([170, 1, 24, 0, 1, 0, 34, 225, 48, 1, 110, 0, 51, 0, 0, 0, 0, 0, 8, 0, 1, 0, 1, 7, 0, 0, 0, 0, 236, 132, 58, 162])
        let other = Data([170, 1, 20, 0, 1, 0, 33, 177, 48, 1, 117, 0, 51, 0, 0, 0, 0, 0, 4, 0, 1, 8, 0, 0, 73, 152, 29, 132])
        let pack = Data([170, 1, 44, 0, 1, 0, 44, 209, 48, 1, 109, 0, 51, 0, 0, 0, 0, 0, 28, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 237, 97, 214, 47])
        _ = try await save(123, [level, gauge, charger, other, level, gauge])
        let power = try await database.sensorReplay(in: 123, after: 0, limit: 6)
        precondition(power[0].power?.value == .level(tenths: 785, millivolts: 3900, field9: 0, chargeCode: 1))
        precondition(power[1].power?.value == .gauge(current: .min, average: -1, thermalA: .max, thermalB: 5, remaining: 9))
        precondition(power[2].power?.value == .charger(status: 7, flag: 1))
        precondition(power[3].power?.value == .charger(status: 8, flag: nil))
        precondition(power.allSatisfy { $0.wearEvent == nil && $0.reportedOnBody == nil && $0.sourceSeconds == 51 })
        let both = try await database.sensorWindow(in: DateInterval(start: Date(timeIntervalSince1970: 1), duration: 6))
        precondition(both.power.pairedSeconds == 1 && both.power.counts[3] == 2 && both.power.counts[63] == 2)
        precondition(both.power.latest[3]?.received == Date(timeIntervalSince1970: 5))
        var reverse = SensorReview.Window()
        reverse.append(receipt(gauge, 1))
        reverse.append(receipt(level, 2))
        precondition(reverse.power.pairedSeconds == 1 && reverse.thermalCandidates == 0)
        for second in [receipt(level, 3), receipt(level, 2, route: 4), receipt(level, 2, recording: 2),
                       receipt(changed(level, at: 12, to: 52), 2)] {
            var split = SensorReview.Window()
            split.append(receipt(gauge, 1))
            split.append(second)
            precondition(split.power.pairedSeconds == 0)
        }
        for invalid in [pack, changed(level, at: 21, to: 1001), changed(level, at: 36, to: 0x01000000),
                        changed(gauge, at: 28, to: 0x01000000), changed(charger, at: 20, to: 0x00020001),
                        changed(other, at: 20, to: 2), changed(level, at: 12, to: 0)] {
            var badPower = SensorReview()
            badPower.append(receipt(invalid, 1))
            precondition(badPower.rejected == 1 && badPower.power == nil)
        }
        var invalidVoltage = SensorReview()
        invalidVoltage.append(receipt(changed(level, at: 25, to: 2000), 1))
        precondition(invalidVoltage.power?.value == .level(tenths: 785, millivolts: nil, field9: 0, chargeCode: 1))
        let tempLevelFrame = Data([170, 1, 20, 0, 1, 0, 33, 177, 48, 1, 17, 0, 51, 0, 0, 0, 0, 0, 1, 0, 2, 0, 0, 0, 158, 247, 7, 93])
        _ = try await save(125, [start, transitionFrame, tempLevelFrame, end])
        let hidden = try await database.sensorReplay(in: 125, after: 1, limit: 2)
        precondition(hidden.count == 2 && hidden.last?.gaps == 2 && hidden.allSatisfy { $0.thermalReport == nil })
        let thermalRows = try await save(124, [transitionFrame, tempLevelFrame])
        let thermalReplay = try await database.sensorReplay(in: 124, after: 0, limit: 2)
        guard case .transition(let change) = thermalReplay[0].thermalReport,
              case .level(let levelEvent) = thermalReplay[1].thermalReport else { preconditionFailure() }
        precondition(change.previous == 2 && change.next == 3 && change.duration == 513 && change.thermal == 255)
        precondition(levelEvent.size == 1 && levelEvent.seconds == 51)
        var events = SensorReview.Window()
        for row in thermalRows { events.append(row) }
        precondition(events.lastTransition != nil && events.lastLevel != nil && events.wearEvents == 0)
        precondition(events.thermalCandidates == 0 && events.experimentalMean == nil)
        for bad in [changed(transitionFrame, at: 20, to: 0x030401), changed(tempLevelFrame, at: 20, to: 258),
                    changed(tempLevelFrame, at: 12, to: 0)] {
            var rejected = SensorReview()
            rejected.append(receipt(bad, 1))
            precondition(rejected.rejected == 1 && rejected.thermalReport == nil)
        }
        var candidate = summary
        candidate[22] = 70
        candidate = changed(candidate, at: 73, to: 3300)
        checkStoredSleep(candidate)
        var fields = changed(candidate, at: 45, to: Float.nan.bitPattern)
        fields = changed(fields, at: 69, to: 0x7fff8000)
        fields = changed(fields, at: 73, to: 0xffffec78)
        fields = changed(fields, at: 104, to: 0xff000201)
        fields = changed(fields, at: 108, to: 0x0000ff80)
        fields = changed(fields, at: 113, to: Float.infinity.bitPattern)
        var fieldReview = SensorReview()
        fieldReview.append(receipt(fields, 1))
        guard case .summary(let raw) = fieldReview.additional?.detail else { preconditionFailure() }
        precondition(raw.axes45 == nil && raw.thermalA == .min && raw.thermalB == .max)
        precondition(raw.skinUnavailable && raw.status75 == .max && raw.status104 == 1 && raw.status105 == 2)
        precondition(raw.mean106 == 0 && raw.mean107 == 255 && raw.signal108 == nil && raw.signal109 == -1)
        precondition(raw.quality113 == nil)
        let later = changed(candidate, at: 15, to: 52)
        let anotherIndex = changed(candidate, at: 11, to: 4)
        let reversed = [candidate, tempLevelFrame, transitionFrame, candidate, anotherIndex, tempLevelFrame]
        for frames in [reversed, Array(reversed.reversed()), [transitionFrame, tempLevelFrame, start, candidate, end]] {
            var overlap = SensorReview.Window()
            for (i, data) in frames.enumerated() { overlap.append(receipt(data, Int64(i+1))) }
            overlap.finish()
            precondition(overlap.levelOverlap == 1 && overlap.transitionOverlap == 1)
            precondition(overlap.experimentalMean == nil)
        }
        for second in [receipt(candidate, 2, route: 4), receipt(candidate, 2, recording: 2),
                       receipt(candidate, 3), receipt(later, 2), receipt(summary, 2),
                       receipt(changed(candidate, at: 19, to: 0x46008000), 2)] {
            var separated = SensorReview.Window()
            separated.append(receipt(tempLevelFrame, 1))
            separated.append(second)
            precondition(separated.levelOverlap == 0)
        }
        var interrupted = SensorReview.Window()
        interrupted.append(receipt(tempLevelFrame, 1))
        interrupted.append(receipt(Data(), 2))
        interrupted.append(receipt(candidate, 3))
        precondition(interrupted.levelOverlap == 0)
        _ = try await save(126, [tempLevelFrame, candidate, changed(candidate, at: 73, to: 3400)])
        _ = try await save(127, [candidate, candidate, transitionFrame, transitionFrame])
        let clocks = try await database.sensorWindow(in: DateInterval(start: Date(timeIntervalSince1970: 1), duration: 4))
        precondition(clocks.levelOverlap == 0 && clocks.transitionOverlap == 1)
        let many = (1...513).map { changed(storedMotion, at: 11, to: UInt32($0)) }
        let long = try await save(120, [start] + many + [changed(end, at: 17, to: 513)])
        let full = try await database.checkHistory(in: 120, endingAt: 515, received: long)
        precondition(full == .matchedCapture(records: 513, events: 0))

        // R252. Receipt ordinals differ from band seconds. Fit the comparison to
        // explicitly chosen source endpoints, excluding both warmer outside rows.
        let samples = (0..<302).map { i in
            let outside = i == 0 || i == 301
            let code: UInt32 = [0: 100, 1: 70, 2: 91, 3: 160, 301: 98][i] ?? 0
            let rate: UInt32 = [1: 30, 300: 220][i] ?? 70
            let state: UInt32 = (1...100).contains(i) || (201...300).contains(i) ? 2 : 1
            let flags: UInt32 = i.isMultiple(of: 2) ? 0xca : 0x05
            let motion: Float = [2: 16, 3: 16.5, 4: -1][i] ?? 0
            let activity: UInt32 = [1: 1, 150: 7, 300: 2][i] ?? 0
            var row = changed(candidate, at: 11, to: UInt32(i + 3))
            row = changed(row, at: 15, to: UInt32(i + 51))
            row = changed(row, at: 19, to: 32767)
            row = changed(row, at: 22, to: rate)
            row = changed(row, at: 41, to: motion.bitPattern)
            row = changed(row, at: 57, to: UInt32(i / 3))
            row = changed(row, at: 63, to: activity)
            row = changed(row, at: 73, to: outside ? 4100 : 3300)
            row = changed(row, at: 81, to: state << 4 | flags)
            return changed(row, at: 82, to: code)
        }
        // R286. Source minute boundaries include both the anchor and the closing report.
        func beatBatch(_ id: Int64, offset: Int, count: Int = 61, rate: UInt32 = 60,
                       word: UInt32 = 1000, replace: UInt32? = nil) async throws {
            let rows = (0..<count).map { i in
                var row = changed(samples[i], at: 15, to: UInt32(80000 + offset + i))
                row = changed(row, at: 19, to: 32767 | (rate << 24))
                let value = i == 30 ? (replace ?? word) : word + UInt32(i % 2)
                return changed(row, at: 23, to: 1 | (value << 8))
            }
            _ = try await save(id, [start] + rows + [changed(end, at: 17, to: UInt32(count))], receiptTimeOffset: 180000)
        }
        let beatWindow = DateInterval(start: Date(timeIntervalSince1970: 80000), duration: 1200)
        try await beatBatch(9201, offset: 0)
        try await beatBatch(9202, offset: 0)
        try await beatBatch(9203, offset: 120, rate: 65)
        try await beatBatch(9204, offset: 240, word: 900)
        try await beatBatch(9205, offset: 360, replace: 0)
        try await beatBatch(9206, offset: 480, replace: 1001)
        try await beatBatch(9207, offset: 600, count: 31)
        try await beatBatch(9208, offset: 631, count: 30)
        let beatMinutes = try await database.storedBeatMinutes(in: beatWindow)
        precondition(beatMinutes.map(\.timingMatches) == [true, true, false])
        precondition(beatMinutes.map(\.countMatches) == [true, false, true])
        precondition(beatMinutes[0].start.timeIntervalSince1970 == 80000 + 32767.0 / 32768)
        let clippedBeats = try await database.storedBeatMinutes(in: DateInterval(start: beatWindow.start, duration: 60.5))
        precondition(clippedBeats.isEmpty)
        try await beatBatch(9209, offset: 0, replace: 998)
        let revisedBeats = try await database.storedBeatMinutes(in: beatWindow)
        precondition(revisedBeats.map(\.start) == beatMinutes.dropFirst().map(\.start))
        let thermalWindow = DateInterval(start: Date(timeIntervalSince1970: 50001), duration: 300)
        let delayed = samples.enumerated().map { changed($0.element, at: 15, to: UInt32(50000 + $0.offset)) }
        let thermalBatch = [start] + delayed + [changed(end, at: 17, to: 302)]
        _ = try await save(9001, thermalBatch, receiptTimeOffset: 90000)
        _ = try await save(9002, thermalBatch, receiptTimeOffset: 95000)
        let blocks = try await database.storedAverages(.temperature, in: thermalWindow)
        precondition(blocks.count == 1 && blocks[0].mean == 33 && blocks[0].unchanged && blocks[0].start == thermalWindow.start)
        let frozen = try await database.nightCoverage(in: thermalWindow)
        precondition(frozen.skinCelsius == nil && frozen.restingBPM == nil)
        let heart = try await database.storedAverages(.heartRate, in: thermalWindow)
        precondition(heart.count == 1 && heart[0].mean == 21110.0 / 300 && heart[0].start == thermalWindow.start)
        let partialWindow = DateInterval(start: thermalWindow.start, duration: 299.5)
        let shortHeart = try await database.storedAverages(.heartRate, in: partialWindow)
        precondition(shortHeart.isEmpty)
        let noMean = try await database.storedAverages(.temperature, in: partialWindow)
        precondition(noMean.isEmpty)
        _ = try await save(9003, [start, delayed[1], changed(delayed[2], at: 73, to: 3400), end], receiptTimeOffset: 99000)
        let conflicting = try await database.storedAverages(.temperature, in: thermalWindow)
        precondition(conflicting.isEmpty)
        let contestedHeart = try await database.storedAverages(.heartRate, in: thermalWindow)
        precondition(contestedHeart.isEmpty)
        var heartOnly = delayed.enumerated().map { changed($0.element, at: 15, to: UInt32(60000 + $0.offset)) }
        heartOnly[4] = changed(heartOnly[4], at: 73, to: 0)
        _ = try await save(9004, [start] + heartOnly + [changed(end, at: 17, to: 302)])
        let heartWindow = DateInterval(start: Date(timeIntervalSince1970: 60001), duration: 300)
        let validHeart = try await database.storedAverages(.heartRate, in: heartWindow)
        let noTemperature = try await database.storedAverages(.temperature, in: heartWindow)
        precondition(validHeart.first?.mean == heart.first?.mean && noTemperature.isEmpty)
        // R298. Changing skin readings and inactive sleep-state pulse in a complete block.
        let quiet = (0..<300).map { i in
            var row = changed(samples[i], at: 15, to: UInt32(61000 + i))
            row = changed(row, at: 22, to: i.isMultiple(of: 2) ? 60 : 62)
            row = changed(row, at: 63, to: 0)
            row = changed(row, at: 73, to: i.isMultiple(of: 2) ? 3350 : 3370)
            return changed(row, at: 81, to: 32)
        }
        let quietWindow = DateInterval(start: Date(timeIntervalSince1970: 61000), duration: 300)
        _ = try await save(9401, [start] + quiet + [changed(end, at: 17, to: 300)])
        let estimates = try await database.nightCoverage(in: quietWindow)
        precondition(estimates.skinCelsius == 33.6 && estimates.restingBPM == 61)
        precondition(abs(SkinTemperature.fahrenheit(33.6) - 92.48) < 0.0001)
        precondition(SkinTemperature.fahrenheit(0) == 32)
        precondition(SkinTemperature.changeInFahrenheit(-1) == -1.8)
        // Spring clock change, two blocks on one night and no credit for the selected night.
        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let morning = local.date(from: DateComponents(year: 2026, month: 3, day: 10))!
        func temperatureNight(_ id: Int64, daysAgo: Int, hundredths: UInt32, block: Int = 0, flat: Bool = false) async throws {
            let date = local.date(byAdding: .day, value: -daysAgo, to: morning)!
            let period = RateWindow.overnight(endingOn: date, calendar: local)!
            let first = UInt32(period.start.timeIntervalSince1970) + UInt32(block * 300)
            let rows = quiet.enumerated().map { i, frame in
                let row = changed(frame, at: 15, to: first + UInt32(i))
                return changed(row, at: 73, to: flat ? hundredths : (i.isMultiple(of: 2) ? hundredths - 1 : hundredths + 1))
            }
            _ = try await save(id, [start] + rows + [changed(end, at: 17, to: 300)])
        }
        try await temperatureNight(9410, daysAgo: 8, hundredths: 3400)
        try await temperatureNight(9411, daysAgo: 0, hundredths: 3420)
        try await temperatureNight(9412, daysAgo: 1, hundredths: 3360)
        try await temperatureNight(9413, daysAgo: 1, hundredths: 3380, block: 1)
        try await temperatureNight(9414, daysAgo: 2, hundredths: 3330)
        try await temperatureNight(9415, daysAgo: 3, hundredths: 3350, flat: true)
        let learning = try await database.skinReference(endingOn: morning, calendar: local)
        precondition(learning.count == 2 && learning.change(from: 34.2) == nil)
        try await temperatureNight(9416, daysAgo: 7, hundredths: 3340)
        let reference = try await database.skinReference(endingOn: morning, calendar: local)
        precondition(reference.count == 3 && reference.celsius == 33.4)
        precondition(abs(reference.change(from: 34.2)! - 1.44) < 0.0001)
        _ = try await save(9402, [start, changed(quiet[20], at: 22, to: 89), changed(end, at: 17, to: 1)])
        let withdrawn = try await database.nightCoverage(in: quietWindow)
        precondition(withdrawn.skinCelsius == nil && withdrawn.restingBPM == nil)
        let batchEnd = changed(end, at: 17, to: UInt32(samples.count + 1))
        _ = try await save(128, [start, samples[0], storedMotion] + samples.dropFirst() + [batchEnd])
        let interval = try await database.historyReview(in: 128, endingAt: Int64(samples.count + 3))
        precondition(interval.check == .savedCount(303) && interval.summaries.count == 302)
        let selected = StoredSummary.sleepComparison(interval.summaries, sourceSeconds: 52...351)
        precondition(selected?.screenedSkinCount == 300 && selected?.screenedSkin == 33)
        precondition(selected?.eligible82 == 2 && selected?.perReading82 == 80.5 && selected?.roundedCandidate82 == 81)
        let short = StoredSummary.sleepComparison(interval.summaries, sourceSeconds: 52...350)
        precondition(short?.screenedSkinCount == 299 && short?.screenedSkin == nil)
        precondition(short?.eligible82 == 2 && short?.roundedCandidate82 == 81)
        let selectedSummaries = SensorReview.StoredSelection(interval.summaries[1...300])
        precondition(selectedSummaries?.segment.screenedSkinCount == 300 && selectedSummaries?.segment.screenedSkin == 33)
        precondition(selectedSummaries?.segment.eligible82 == 2 && selectedSummaries?.segment.roundedCandidate82 == 81)
        guard let timeline = selectedSummaries?.timeline else { preconditionFailure("Missing saved heart-rate timeline") }
        precondition(timeline.rates.count == 300 && timeline.rates[0] == 30 && timeline.rates[299] == 220)
        precondition(timeline.firstAverage == 2060.0 / 30 && timeline.lastAverage == 75 && timeline.peakIndex == 299)
        let minute = SensorReview.StoredSelection(interval.summaries[1...60])?.timeline
        precondition(minute?.firstAverage == 2060.0 / 30 && minute?.lastAverage == 70)
        let underMinute = SensorReview.StoredSelection(interval.summaries[1...59])?.timeline
        precondition(underMinute?.firstAverage == nil && underMinute?.lastAverage == nil)
        var chartRows = interval.summaries
        for (i, rate) in [25, 250, 250, 24, 251].enumerated() {
            chartRows[10 + i] = StoredSummary(Array(changed(samples[10 + i], at: 22, to: UInt32(rate)))[...])!
        }
        guard let shortTimeline = SensorReview.StoredSelection(chartRows[1...60])?.timeline else {
            preconditionFailure("Missing short heart-rate timeline")
        }
        precondition(Array(shortTimeline.rates[9..<14]) == [25, 250, 250, nil, nil] && shortTimeline.peakIndex == 10)
        precondition(shortTimeline.firstAverage == nil && shortTimeline.lastAverage == nil)
        // R271. Positions stay relative to the current selection, including gaps.
        precondition(shortTimeline.index(at: -0.1) == 0 && shortTimeline.index(at: 0) == 0)
        precondition(shortTimeline.index(at: 0.5) == 30 && shortTimeline.index(at: 1) == 59)
        precondition(shortTimeline.index(at: 1.1) == 59)
        for invalid: Double in [.nan, .infinity, -.infinity] {
            precondition(shortTimeline.index(at: invalid) == 10)
        }
        precondition(shortTimeline.gap(at: 12) == 12..<14 && shortTimeline.gap(at: 13) == 12..<14)
        precondition(shortTimeline.gap(at: 11) == nil && shortTimeline.gap(at: 14) == nil)
        let leadingGap = SensorReview.StoredSelection(chartRows[14...15])?.timeline
        let trailingGap = SensorReview.StoredSelection(chartRows[12...13])?.timeline
        let onlyGap = SensorReview.StoredSelection(chartRows[13...14])?.timeline
        precondition(leadingGap?.gap(at: 0) == 0..<1 && leadingGap?.peakIndex == 1)
        precondition(trailingGap?.gap(at: 1) == 1..<2 && trailingGap?.index(at: 1) == 1)
        precondition(onlyGap?.gap(at: 0) == 0..<2 && onlyGap?.gap(at: 1) == 0..<2)
        precondition(onlyGap?.index(at: .nan) == 0)
        // R266. Clipping excludes both warmer outside rows. Changing pulse does
        // not make a repeated temperature into a new measurement.
        guard let thermal = selectedSummaries?.thermal else { preconditionFailure("Missing R266 selection") }
        precondition(selectedSummaries?.hasFullTemperatureCoverage == true)
        precondition(thermal.repeats == 299 && thermal.changes == 0 && thermal.longestUnchanged == 300)
        precondition(thermal.repeatsWithPulseChange == 2 && thermal.repeatsWithAuxiliaryChange == 0)
        var thermalSlice = Array(interval.summaries[0...7])
        var bothAuxiliaries = samples[2]
        bothAuxiliaries[69] ^= 1
        bothAuxiliaries[71] ^= 1
        thermalSlice[2] = StoredSummary(Array(changed(bothAuxiliaries, at: 73, to: 3300))[...])!
        thermalSlice[3] = StoredSummary(Array(changed(samples[3], at: 73, to: 60536))[...])!
        var oneAuxiliary = samples[5]
        oneAuxiliary[71] ^= 1
        thermalSlice[5] = StoredSummary(Array(changed(oneAuxiliary, at: 73, to: 3300))[...])!
        thermalSlice[6] = StoredSummary(Array(changed(samples[6], at: 73, to: 3400))[...])!
        let mixedThermal = SensorReview.StoredSelection(thermalSlice[...])?.thermal
        precondition(mixedThermal?.repeats == 2 && mixedThermal?.changes == 3)
        precondition(mixedThermal?.longestUnchanged == 2 && mixedThermal?.repeatsWithPulseChange == 1)
        precondition(mixedThermal?.repeatsWithAuxiliaryChange == 2)
        let clippedThermal = SensorReview.StoredSelection(thermalSlice[2...5])?.thermal
        precondition(clippedThermal?.repeats == 1 && clippedThermal?.changes == 0)
        precondition(clippedThermal?.longestUnchanged == 2 && clippedThermal?.repeatsWithPulseChange == 0)
        precondition(clippedThermal?.repeatsWithAuxiliaryChange == 1)
        guard let fiveMinute = selectedSummaries?.fiveMinute else { preconditionFailure("Missing R264 selection") }
        precondition(fiveMinute.rateSeconds == 300 && fiveMinute.meanBPM == 21_110.0 / 300)
        precondition(selectedSummaries?.pulse.rateOnly == 300)
        precondition(fiveMinute.sleepCodeSeconds == 200 && fiveMinute.stateChanges == 2)
        precondition(fiveMinute.motionSeconds == 298 && fiveMinute.activeSeconds == 2 && fiveMinute.unknownActivitySeconds == 1)
        precondition(selectedSummaries?.counterChange == 100)
        for bounds in [1...299, 0...300] {
            guard let selection = SensorReview.StoredSelection(interval.summaries[bounds]) else { preconditionFailure() }
            precondition(selection.fiveMinute == nil)
        }
        for badRate: UInt32 in [29, 221] {
            var rows = interval.summaries
            rows[150] = StoredSummary(Array(changed(samples[150], at: 22, to: badRate))[...])!
            let selection = SensorReview.StoredSelection(rows[1...300])
            precondition(selection?.rateCount == 300 && selection?.fiveMinute?.rateSeconds == 299)
            precondition(selection?.fiveMinute?.meanBPM == nil)
            precondition(selection?.fiveMinute?.stateChanges == 2 && selection?.fiveMinute?.motionSeconds == 298)
            guard let gappedTimeline = selection?.timeline else { preconditionFailure("Missing gapped heart-rate timeline") }
            precondition(gappedTimeline.rates[149] == nil && gappedTimeline.peakIndex == 299)
            precondition(gappedTimeline.firstAverage == timeline.firstAverage && gappedTimeline.lastAverage == timeline.lastAverage)
            let partial = SensorReview.StoredSelection(rows[0...300])
            precondition(partial?.segment.screenedSkinCount == 300 && partial?.hasFullTemperatureCoverage == false)
            precondition(selection?.thermal.repeats == 297 && selection?.thermal.longestUnchanged == 150)
        }
        var reset = interval.summaries
        reset[150] = StoredSummary(Array(changed(samples[150], at: 57, to: 1))[...])!
        let afterReset = SensorReview.StoredSelection(reset[1...300])
        precondition(afterReset?.counterChange == nil && afterReset?.fiveMinute?.meanBPM == fiveMinute.meanBPM)
        precondition(afterReset?.fiveMinute?.activeSeconds == 2)
        for broken in [samples[149], changed(samples[150], at: 11, to: 154),
                       changed(samples[150], at: 19, to: 0x46007ffe),
                       changed(samples[150], at: 19, to: 0x46008000)] {
            var rows = interval.summaries
            rows[150] = StoredSummary(Array(broken)[...])!
            precondition(SensorReview.StoredSelection(rows[1...300]) == nil)
        }
        for endpoints: ClosedRange<UInt32> in [50...351, 52...353, 1...302] {
            precondition(StoredSummary.sleepComparison(interval.summaries, sourceSeconds: endpoints) == nil)
        }
        let rejectedSummaries: [([Data], LiveDatabase.HistoryCheck)] = [
            ([samples[0], samples[0]], .incomplete),
            ([samples[0], event], .ambiguousEvent),
            ([samples[0], changed(samples[1], at: 19, to: 0x00468000)], .summaryDiscontinuity)
        ]
        for (i, rejected) in rejectedSummaries.enumerated() {
            let recording = Int64(129 + i)
            _ = try await save(recording, [start] + rejected.0 + [end])
            let review = try await database.historyReview(in: recording, endingAt: 4)
            precondition(review.check == rejected.1 && review.summaries.isEmpty)
        }

        // R253. Both sides of a packet page boundary can contain an END.
        let firstEnd = changed(end, at: 17, to: 1)
        let lastEnd = changed(end, at: 17, to: 4096)
        var badChecksum = end
        badChecksum[35] ^= 1
        let nonEnds = [start, badChecksum, changed(end, at: 17, to: 0),
                       changed(end, at: 17, to: 4097)]
        _ = try await save(132, Array(repeating: Data(), count: 119) + [firstEnd, lastEnd] + nonEnds)
        let ends = try await database.historyEnds(in: 132)
        precondition(ends == [120, 121])
        let firstPage = try await database.sensorReplay(in: 132, after: 0, limit: 120)
        let secondPage = try await database.sensorReplay(in: 132, after: 120, limit: 120)
        guard case .end(1) = firstPage.last?.marker, case .end(4096) = secondPage.first?.marker else {
            preconditionFailure()
        }
        precondition(firstPage.last?.markerOrdinal == 120 && secondPage.first?.markerOrdinal == 121)
        let incomplete = try await database.historyReview(in: 132, endingAt: 120)
        precondition(incomplete.check == .incomplete && incomplete.summaries.isEmpty)
        let otherEnds = try await database.historyEnds(in: 101)
        let absent = try await database.historyEnds(in: 127)
        let unknownRecording = try await database.historyEnds(in: 133)
        precondition(otherEnds == [4] && absent.isEmpty && unknownRecording.isEmpty)

        // R265. End ordinals repeat across recordings. A failed transfer cannot
        // return partial summaries or borrow the readings of a neighboring transfer.
        let first = try await save(134, [start, samples[0], samples[1], end,
                                         start, samples[299], samples[300], end])
        let second = try await save(135, [start, samples[2], samples[3], end,
                                          start, samples[298], samples[300], end],
                                    receiptTimeOffset: 1000)
        for (recording, receipts) in [(Int64(134), first), (Int64(135), second)] {
            let transfers = try await database.historyTransfers(in: recording)
            let endOrdinals = try await database.historyEnds(in: recording)
            precondition(endOrdinals == [4, 8] && transfers.map(\.id) == endOrdinals)
            precondition(transfers.map(\.received) == [receipts[3].received, receipts[7].received])
        }
        let firstEarly = try await database.historyReview(in: 134, endingAt: 4)
        let firstLate = try await database.historyReview(in: 134, endingAt: 8)
        let secondEarly = try await database.historyReview(in: 135, endingAt: 4)
        let secondLate = try await database.historyReview(in: 135, endingAt: 8)
        precondition(firstEarly.check == .savedCount(2) && firstEarly.summaries.map(\.pulse) == [70, 30])
        precondition(firstLate.check == .savedCount(2) && firstLate.summaries.map(\.pulse) == [70, 220])
        precondition(secondEarly.check == .savedCount(2) && secondEarly.summaries.map(\.pulse) == [70, 70])
        precondition(secondLate.check == .summaryDiscontinuity && secondLate.summaries.isEmpty)

        // R269. Each stream has its own index and producer clock. Match by
        // source second, with an optical route change at each oxygen boundary.
        var opticalTemplate = storedLight
        opticalTemplate[10] = 128
        opticalTemplate[1291] = 0
        opticalTemplate[1292] = 0
        opticalTemplate[1714] = 0
        func opticalFrame(_ i: Int, phase: UInt32 = 0, second: Int? = nil, index: Int? = nil) -> Data {
            var row = opticalTemplate
            row[27] = (1...30).contains(i) ? 7 : 4
            row = changed(row, at: 11, to: UInt32(200 + (index ?? i)))
            row = changed(row, at: 15, to: UInt32(51 + (second ?? i)))
            return changed(row, at: 19, to: phase)
        }
        func oxygenTransfer(_ recording: Int64, optical: [Data], phase: UInt32 = 0,
                            split: Bool = false, inContext: Int = 30) async throws
            -> (check: LiveDatabase.HistoryCheck, selection: SensorReview.StoredSelection?, clipped: SensorReview.StoredSelection?) {
            let summaries = (0..<32).map { i in
                var row = changed(samples[i], at: 19, to: phase | (70 << 24))
                row = changed(row, at: 81, to: i <= inContext ? 32 : 16)
                return changed(row, at: 82, to: (1...30).contains(i) ? 97 : 0)
            }
            let count = summaries.count + optical.count
            let frames = [start] + summaries + optical + [changed(end, at: 17, to: UInt32(count))]
            _ = try await save(recording, frames, split: split)
            let history = try await database.historyReview(in: recording, endingAt: Int64(frames.count))
            return (history.check,
                    SensorReview.StoredSelection(history.summaries[...], optical: history.optical),
                    SensorReview.StoredSelection(history.summaries.dropLast(), optical: history.optical))
        }
        let optical = (0..<32).map { opticalFrame($0) }
        // R288. An optical-only transfer has no R18 row to nominate its source night.
        func lightMinute(_ base: Int, count: Int = 60) -> [Data] {
            (0..<count).map { i in
                var frame = storedLight
                frame[10] = 129
                frame[1291] = 0
                frame[1294] = 0
                frame[1293] = 4
                frame = changed(frame, at: 11, to: UInt32(200 + i))
                frame = changed(frame, at: 15, to: UInt32(base + i))
                return changed(frame, at: 19, to: 327)
            }
        }
        func saveLight(_ id: Int64, _ rows: [Data]) async throws {
            _ = try await save(id, [start] + rows + [changed(end, at: 17, to: UInt32(rows.count))],
                               receiptTimeOffset: 200000)
        }
        let opticalWindow = DateInterval(start: Date(timeIntervalSince1970: 100000), duration: 600)
        let originalLight = lightMinute(100000)
        try await saveLight(9301, originalLight)
        try await saveLight(9302, originalLight)
        try await saveLight(9303, lightMinute(100060, count: 59))
        var switchedLight = lightMinute(100120)
        switchedLight[25] = changed(switchedLight[25], at: 19, to: 0)
        try await saveLight(9304, switchedLight)
        var otherLight = lightMinute(100180)
        otherLight[25] = changed(otherLight[25], at: 27, to: 0x05000109)
        try await saveLight(9305, otherLight)
        try await saveLight(9306, lightMinute(100240) + lightMinute(100240, count: 1))
        try await saveLight(9307, lightMinute(100300).map { changed($0, at: 1294, to: 1) })
        let opticalMinutes = try await database.storedOpticalMinutes(in: opticalWindow)
        precondition(opticalMinutes.map { $0.start.timeIntervalSince1970 } == [100000, 100300])
        precondition(opticalMinutes.map(\.sixSlots) == [true, false])
        let earlyCut = try await database.storedOpticalMinutes(in: DateInterval(start: opticalWindow.start, duration: 59.005))
        precondition(earlyCut.isEmpty)
        try await saveLight(9308, [changed(originalLight[15], at: 47, to: 7)])
        let unambiguous = try await database.storedOpticalMinutes(in: opticalWindow)
        precondition(unambiguous.map(\.start) == [opticalMinutes[1].start])
        // R285. Compare by source time even when all transfers arrive much later.
        func archiveOxygen(_ id: Int64, base: Int, code: UInt32, phase: UInt32 = 0,
                           codes: [UInt32] = [], state: UInt32 = 32) async throws {
            let summaries = (0..<32).map { i in
                var row = changed(samples[i], at: 15, to: UInt32(base + i))
                row = changed(row, at: 19, to: 70 << 24)
                row = changed(row, at: 81, to: state)
                let value = codes.indices.contains(i - 1) ? codes[i - 1] : code
                return changed(row, at: 82, to: (1...30).contains(i) ? value : 0)
            }
            let frames = (0..<32).map { opticalFrame($0, phase: phase, second: base - 51 + $0) }
            _ = try await save(id, [start] + summaries + frames + [changed(end, at: 17, to: 64)], receiptTimeOffset: 150000)
        }
        let oxygenWindow = DateInterval(start: Date(timeIntervalSince1970: 70000), duration: 3600)
        try await archiveOxygen(9101, base: 70000, code: 97)
        try await archiveOxygen(9102, base: 70000, code: 97)
        try await archiveOxygen(9103, base: 70600, code: 98)
        try await archiveOxygen(9104, base: 71200, code: 95, phase: 327)
        let reports = try await database.storedOxygenReports(in: oxygenWindow)
        precondition(reports.map { $0.start.timeIntervalSince1970 } == [70001, 70601, 71201])
        precondition(reports.map(\.hasContext) == [true, false, true])
        precondition(reports.map(\.candidate) == [97, nil, 95])
        precondition(reports.map(\.opticalMatch) == [true, true, false])
        let pair = LiveDatabase.OxygenComparison(reports)
        precondition(pair?.reports == 2 && pair?.seconds == 60 && pair?.reportMean == 96)
        precondition(reports[1].sleepMedian == nil)
        let truncated = try await database.storedOxygenReports(in: DateInterval(start: oxygenWindow.start, duration: 31))
        precondition(truncated.isEmpty)
        try await archiveOxygen(9105, base: 70000, code: 96)
        let revised = try await database.storedOxygenReports(in: oxygenWindow)
        precondition(revised.map(\.start) == reports.dropFirst().map(\.start))
        let vitalCoverage = try await database.nightCoverage(in: heartWindow)
        precondition(vitalCoverage == .init(pulseMinutes: 5, beatMinutes: 0, opticalMinutes: 0,
                                            oxygenReports: 0, temperatureMinutes: 0))
        let lightCoverage = try await database.nightCoverage(in: opticalWindow)
        precondition(lightCoverage.opticalMinutes == unambiguous.count && lightCoverage.pulseMinutes == 0)
        let intervalCoverage = try await database.nightCoverage(in: beatWindow)
        precondition(intervalCoverage.beatMinutes == revisedBeats.count && intervalCoverage.storedRMSSDMinutes == 0)
        let oxygenCoverage = try await database.nightCoverage(in: oxygenWindow)
        precondition(oxygenCoverage.oxygenReports == revised.count && oxygenCoverage.oxygenCandidate == 95)
        precondition(oxygenCoverage.oxygenComparison?.reports == 1 && oxygenCoverage.oxygenComparison?.reportMean == 95)
        // Unequal valid counts distinguish one vote per report from one per second.
        let mixedCodes: [UInt32] = Array(repeating: 94, count: 11) + Array(repeating: 97, count: 11)
        try await archiveOxygen(9106, base: 71800, code: 98, codes: mixedCodes)
        try await archiveOxygen(9107, base: 72400, code: 99, state: 48)
        try await archiveOxygen(9108, base: 73000, code: 1, codes: Array(repeating: 99, count: 20))
        let filtered = try await database.storedOxygenReports(in: oxygenWindow)
        let comparison = LiveDatabase.OxygenComparison(filtered)
        precondition(filtered.map(\.sleepMedian) == [nil, 95, 95.5, nil, nil])
        precondition(comparison?.reports == 2 && comparison?.seconds == 52)
        precondition(comparison?.reportMean == 95.25 && comparison?.readingMean == 4951.0 / 52)
        let overview = try await database.nightCoverage(in: oxygenWindow)
        precondition(overview.oxygenComparison == comparison)
        // Include mixed 98s but never count an all-98 report or a non-sleep state.
        precondition(filtered.map(\.estimatedPercent) == [nil, 95, 97, nil, 99])
        precondition(overview.oxygenEstimate == LiveDatabase.OxygenEstimate(filtered))
        precondition(overview.oxygenEstimate?.reports == 3 && overview.oxygenEstimate?.seconds == 80)
        precondition(overview.oxygenEstimate?.percent == 97)
        precondition(LiveDatabase.OxygenEstimate([reports[1]]) == nil)
        // Exactly five usable seconds qualify. Status bytes cannot contribute.
        try await archiveOxygen(9109, base: 73600, code: 160, codes: [70, 74, 94, 98, 100])
        try await archiveOxygen(9110, base: 74200, code: 128, codes: [69, 90, 92, 95, 97, 101])
        let sparseWindow = DateInterval(start: oxygenWindow.start, duration: 4800)
        let sparse = try await database.storedOxygenReports(in: sparseWindow)
        precondition(sparse.suffix(2).map(\.estimatedPercent) == [94, nil])
        let estimate = LiveDatabase.OxygenEstimate(sparse)
        precondition(estimate?.reports == 4 && estimate?.seconds == 85 && estimate?.percent == 96.25)
        precondition(LiveDatabase.OxygenComparison(sparse) == comparison)
        let contestedCoverage = try await database.nightCoverage(in: thermalWindow)
        precondition(contestedCoverage.temperatureMinutes == 0 && contestedCoverage.pulseMinutes == 0)
        let exact = try await oxygenTransfer(136, optical: optical)
        precondition(exact.check == .savedCount(64))
        guard let alignment = exact.selection?.oxygenWindows.alignment,
              let clipped = exact.clipped?.oxygenWindows.alignment else { preconditionFailure("Invalid R269 transfer fixture") }
        precondition(alignment.sameSecond == 30 && alignment.exactTicks == 30 && alignment.covered == 1)
        precondition(alignment.entryChanges == 1 && alignment.exitChanges == 1 && alignment.latestOffsetTicks == 0)
        precondition(alignment.overlaps == [1..<31])
        precondition(clipped.sameSecond == 0 && clipped.covered == 0 && clipped.latestOffsetTicks == nil)
        precondition(clipped.overlaps.isEmpty)

        for (recording, opticalPhase, summaryPhase, offset) in [(137, 327, 0, 327), (138, 0, 327, -327)] {
            let shifted = (0..<32).map { opticalFrame($0, phase: UInt32(opticalPhase)) }
            let transfer = try await oxygenTransfer(Int64(recording), optical: shifted, phase: UInt32(summaryPhase))
            let comparison = transfer.selection?.oxygenWindows.alignment
            precondition(comparison?.sameSecond == 30 && comparison?.exactTicks == 0 && comparison?.covered == 1)
            precondition(comparison?.latestOffsetTicks == offset)
        }
        for (recording, missing, matches) in [(139, 10, 29), (140, 31, 30)] {
            var partial = optical
            partial.remove(at: missing)
            let transfer = try await oxygenTransfer(Int64(recording), optical: partial)
            let comparison = transfer.selection?.oxygenWindows.alignment
            precondition(transfer.check == .savedCount(63))
            precondition(comparison?.sameSecond == matches && comparison?.exactTicks == matches)
            precondition(comparison?.covered == 0 && comparison?.latestOffsetTicks == nil && comparison?.overlaps.isEmpty == true)
        }
        for (recording, ambiguous) in [(141, opticalFrame(10, second: 9)), (142, opticalFrame(10, index: 8))] {
            var unordered = optical
            unordered[10] = ambiguous
            let transfer = try await oxygenTransfer(Int64(recording), optical: unordered)
            let comparison = transfer.selection?.oxygenWindows.alignment
            precondition(transfer.check == .savedCount(64))
            precondition(comparison?.sameSecond == 0 && comparison?.exactTicks == 0 && comparison?.covered == 0)
        }
        let routeMismatch = try await oxygenTransfer(143, optical: optical, split: true)
        precondition(routeMismatch.check == .incomplete && routeMismatch.selection == nil)
        for (recording, phase, matches) in [(144, 1, 29), (145, 327, 30)] {
            var interrupted = optical
            interrupted[10] = opticalFrame(10, phase: UInt32(phase))
            let transfer = try await oxygenTransfer(Int64(recording), optical: interrupted)
            let comparison = transfer.selection?.oxygenWindows.alignment
            precondition(transfer.check == .savedCount(64))
            precondition(comparison?.sameSecond == matches && comparison?.exactTicks == 29)
            precondition(comparison?.covered == 0 && comparison?.overlaps.isEmpty == true)
        }
        let contextShortfall = try await oxygenTransfer(146, optical: optical, inContext: 20)
        precondition(contextShortfall.selection?.oxygenWindows.alignment.covered == 1)
        precondition(contextShortfall.selection?.oxygenWindows.alignment.overlaps.isEmpty == true)

        // Eight complete quarters, five clean minutes and one with a large jump.
        let recoveryWindow = DateInterval(start: Date(timeIntervalSince1970: 2_000_000), duration: 7200)
        func recoveryRow(_ i: Int) -> Data {
            var row = changed(candidate, at: 11, to: UInt32(i + 3))
            row = changed(row, at: 15, to: UInt32(2_000_000 + i))
            row = changed(row, at: 19, to: UInt32(i < 900 ? 60 : 72) << 24)
            let ms: UInt32 = i == 330 ? 1230 : (i.isMultiple(of: 2) ? 990 : 1010)
            return changed(row, at: 23, to: i <= 360 ? 1 | (ms << 8) : 0)
        }
        for quarter in 0..<8 {
            let rows = (0..<900).map { recoveryRow(quarter * 900 + $0) }
            _ = try await save(Int64(9500 + quarter), [start] + rows + [changed(end, at: 17, to: 900)])
        }
        _ = try await save(9508, [start] + (0...60).map(recoveryRow) + [changed(end, at: 17, to: 61)])
        let overnight = try await database.nightCoverage(in: recoveryWindow)
        precondition(overnight.beatMinutes == 6 && overnight.storedRMSSDMinutes == 5)
        precondition(overnight.storedRMSSD == 20 && overnight.storedLowBPM == 60)
        let stress = try await database.storedStressMinutes(in: recoveryWindow)
        precondition(stress.count == 5 && stress.allSatisfy { $0.bpm == 60 && $0.rmssdMS == 20 })
        precondition(stress.first?.time.start == recoveryWindow.start && stress.last?.time.end == recoveryWindow.start + 300)
        let partialStress = try await database.storedStressMinutes(in: DateInterval(start: recoveryWindow.start, duration: 60))
        precondition(partialStress.isEmpty)
        let recovery = try await database.storedRecovery(in: recoveryWindow)
        precondition(recovery?.lowBPM == 60 && recovery?.variability == 20)
        let shortRecovery = try await database.storedRecovery(in: DateInterval(start: recoveryWindow.start, duration: 7199))
        precondition(shortRecovery == nil)
        _ = try await save(9509, [start, changed(recoveryRow(89), at: 22, to: 70), changed(end, at: 17, to: 1)])
        let revisedStress = try await database.storedStressMinutes(in: recoveryWindow)
        precondition(revisedStress == stress.enumerated().filter { $0.offset != 1 }.map { $0.element })
        let disputed = try await database.nightCoverage(in: recoveryWindow)
        precondition(disputed.storedRMSSDMinutes == 4 && disputed.storedRMSSD == nil && disputed.storedLowBPM == nil)

        // 50 bpm has an empty report every sixth second. At 75 bpm the fourth
        // holds two words. Neither pattern permits differences across the break.
        let mixedWindow = DateInterval(start: Date(timeIntervalSince1970: 2_100_000), duration: 301)
        let mixedRows = (0...300).map { i -> Data in
            var row = changed(candidate, at: 11, to: UInt32(i + 3))
            row = changed(row, at: 15, to: UInt32(2_100_000 + i))
            let slow = i <= 180
            row = changed(row, at: 19, to: UInt32(slow ? 50 : 75) << 24)
            let count: UInt32 = slow ? (i % 6 == 0 ? 0 : 1) : (i % 4 == 0 ? 2 : 1)
            row = changed(row, at: 23, to: count)
            let first: UInt32 = slow ? (i % 2 == 0 ? 1190 : 1210) : (i % 2 == 0 ? 780 : 820)
            return changed(row, at: 24, to: count == 2 ? first | (820 << 16) : first)
        }
        _ = try await save(9510, [start] + mixedRows + [changed(end, at: 17, to: 301)])
        let mixedRates = try await database.nightCoverage(in: mixedWindow)
        precondition(mixedRates.storedRMSSDMinutes == 5 && mixedRates.beatMinutes == 1)
        let pooled = (Double(120 * 400 + 90 * 1600) / 210).squareRoot()
        precondition(mixedRates.storedRMSSD == pooled)
        precondition(overnight.experimentalBreaths == nil && mixedRates.experimentalBreaths == nil)

        // Three distinct minutes of 15 cycles/minute in one-beat millisecond reports.
        let breathWindow = DateInterval(start: Date(timeIntervalSince1970: 2_200_000), duration: 241)
        let breaths = (0...240).map { i -> Data in
            var row = changed(recoveryRow(i), at: 15, to: UInt32(2_200_000 + i))
            let phase = Double(i) * Double.pi / 2 + Double.pi / 8
            let ms = UInt32((1000 + 40 * sin(phase)).rounded())
            row = changed(row, at: 23, to: 1 | (ms << 8))
            if i == 210 {
                row = changed(row, at: 23, to: 2)
                row = changed(row, at: 24, to: 980 | (1020 << 16))
            }
            return row
        }
        _ = try await save(9511, [start] + breaths + [changed(end, at: 17, to: 241)])
        _ = try await save(9512, [start] + Array(breaths[0...60]) + [changed(end, at: 17, to: 61)])
        let breathing = try await database.storedBreathing(in: breathWindow)
        let monitor = try await database.nightCoverage(in: breathWindow)
        precondition(breathing?.rate == 15 && breathing?.blocks == 3)
        precondition(monitor.experimentalBreaths == 15 && monitor.breathBlocks == 3)
        precondition(monitor.storedRMSSDMinutes == 4 && monitor.storedRMSSD == nil)
        let shortBreathWindow = DateInterval(start: breathWindow.start, duration: 180)
        let twoMinutes = try await database.storedBreathing(in: shortBreathWindow)
        precondition(twoMinutes == nil)
        _ = try await save(9513, [start, changed(breaths[80], at: 22, to: 70), changed(end, at: 17, to: 1)])
        let contestedBreaths = try await database.storedBreathing(in: breathWindow)
        precondition(contestedBreaths == nil)

        // A quiet baseline, ten minutes of movement and a one-minute quiet close.
        let activityWindow = DateInterval(start: Date(timeIntervalSince1970: 2_300_000.5), duration: 960)
        let workoutWindow = DateInterval(start: activityWindow.start.addingTimeInterval(300), duration: 600)
        let activityRows = (0...960).map { i -> Data in
            let active = (301...900).contains(i)
            var row = changed(candidate, at: 11, to: UInt32(i + 3))
            row = changed(row, at: 15, to: UInt32(2_300_000 + i))
            row = changed(row, at: 19, to: (UInt32(active ? 120 : 60) << 24) | 16384)
            row = changed(row, at: 57, to: UInt32(max(0, min(i - 300, 600)) * 2))
            row = changed(row, at: 61, to: active ? 1 << 16 : 0)
            return changed(row, at: 81, to: 0)
        }
        _ = try await save(9514, [start] + activityRows[0...499] + [changed(end, at: 17, to: 500)])
        _ = try await save(9515, [start] + activityRows[501...960] + [changed(end, at: 17, to: 460)])
        let gapActivities = try await database.storedActivities(in: activityWindow)
        let gapWorkout = try await database.storedWorkout(in: workoutWindow, zones: nil)
        precondition(gapActivities.isEmpty && gapWorkout == nil)
        _ = try await save(9516, [start, activityRows[499], activityRows[500], changed(end, at: 17, to: 2)])
        let suggestions = try await database.storedActivities(in: activityWindow)
        precondition(suggestions.count == 1 && suggestions[0].interval == workoutWindow)
        precondition(suggestions[0].movement == 1200 && suggestions[0].cadence == 120)
        precondition(suggestions[0].averageBPM == 119.9)
        let activityZones = HeartZones(cutoffs: [90, 110, 130, 150], effective: workoutWindow.start)
        let storedRun = try await database.storedWorkout(in: workoutWindow, zones: activityZones)
        precondition(storedRun?.storedBand == true && storedRun?.valid == true && storedRun?.source == .recording)
        precondition(storedRun?.recordingIDs == [9514, 9516, 9515] && storedRun?.effort?.count == 601)
        precondition(storedRun?.effort?.average == suggestions[0].averageBPM)
        precondition(storedRun?.effort?.times == [1, 0, 599, 0, 0])
        let editedWindow = DateInterval(start: workoutWindow.start.addingTimeInterval(0.5), duration: 600)
        let editedWorkout = try await database.storedWorkout(in: editedWindow, zones: activityZones)
        precondition(editedWorkout?.effort?.times == [0.5, 0, 599.5, 0, 0])
        let noClose = DateInterval(start: activityWindow.start, duration: 959)
        let stillOpen = try await database.storedActivities(in: noClose)
        precondition(stillOpen.isEmpty)
        _ = try await save(9517, [start, changed(activityRows[600], at: 81, to: 32), changed(end, at: 17, to: 1)])
        let contestedActivities = try await database.storedActivities(in: activityWindow)
        let staleWorkout = try await database.storedWorkout(in: workoutWindow, zones: nil)
        precondition(contestedActivities.isEmpty && staleWorkout == nil)

        // Pulse alone, movement alone and sleeping reports cannot suggest a workout.
        for offset in 1...3 {
            let modified = activityRows.enumerated().map { i, bytes -> Data in
                let adjusted = changed(bytes, at: 15, to: UInt32(2_300_000 + offset * 1000 + i))
                switch offset {
                case 1: return changed(adjusted, at: 57, to: 0)
                case 2: return changed(adjusted, at: 19, to: (60 << 24) | 16384)
                default: return i == 500 ? changed(adjusted, at: 81, to: 32) : adjusted
                }
            }
            _ = try await save(Int64(9517 + offset), [start] + modified + [changed(end, at: 17, to: 961)])
            let begin = activityWindow.start.addingTimeInterval(Double(offset * 1000))
            let rejected = try await database.storedActivities(in: DateInterval(start: begin, duration: 960))
            precondition(rejected.isEmpty)
            if offset == 3 {
                let asleep = DateInterval(start: begin.addingTimeInterval(300), duration: 600)
                let sleepingWorkout = try await database.storedWorkout(in: asleep, zones: nil)
                precondition(sleepingWorkout == nil)
            }
        }
    }

    static func checkStoredSleep(_ candidate: Data) {
        var rows = [UInt32: StoredSummary]()
        func row(_ i: UInt32, pulse: UInt8 = 63) -> StoredSummary {
            var frame = Array(candidate)
            for byte in 0..<4 {
                frame[11 + byte] = UInt8(truncatingIfNeeded: i >> (8 * byte))
                frame[15 + byte] = UInt8(truncatingIfNeeded: (i + 100) >> (8 * byte))
            }
            frame[19] = 0
            frame[20] = 64
            frame[22] = pulse
            frame[81] = i == 0 || i == 7202 ? 0 : i == 3600 ? 0x30 : 0x20
            return StoredSummary(frame[...])!
        }
        for i in UInt32(0)...7202 { rows[i + 100] = row(i, pulse: 55 + UInt8(i % 20)) }
        let night = StoredSleep(bySecond: rows, conflicts: [])
        precondition(night?.asleep == 7200 && night?.inBed.duration == 7201)
        precondition(night?.inBed.start.timeIntervalSince1970 == 101.5)
        precondition(night?.rates.isEmpty == true)
        let input = StoredSleep(bySecond: rows, conflicts: [], includeRates: true)!
        precondition(input.inBed == night?.inBed && input.rates.count == 7201)
        for i in 1...7201 { precondition(input.rates[i - 1] == Double(55 + i % 20)) }
        precondition(StoredSleep(bySecond: rows, conflicts: [3700]) == nil)
        rows[3700] = row(3600, pulse: 0)
        precondition(StoredSleep(bySecond: rows, conflicts: []) == nil)
        rows[3700] = nil
        precondition(StoredSleep(bySecond: rows, conflicts: [], includeRates: true) == nil)
        rows[3700] = row(3600)
        rows[7302] = nil
        precondition(StoredSleep(bySecond: rows, conflicts: []) == nil)
    }

    static func checkMotionWindow(_ database: LiveDatabase, template: [UInt8], light: [UInt8]) async throws {
        // Alternating 0.875 and 1.125 g along Z and +125 degrees/s about X
        // under the candidate scales. Include two warm-up packets.
        func receiptFor(_ i: Int, change: String = "") -> SensorReceipt {
            var bytes = template
            for k in 28..<1240 where !(628...639).contains(k) { bytes[k] = 0 }
            for k in 0..<100 {
                bytes[429 + 2*k] = k.isMultiple(of: 2) ? 14 : 18
                bytes[641 + 2*k] = 8
            }
            bytes[11] = UInt8(change == "duplicate" ? i-1 : i)
            bytes[15] = UInt8(i+40)
            if change == "phase" { bytes[19] = 71; bytes[20] = 1 }
            if change == "rail" { bytes[640] = 255; bytes[641] = 127 }
            if change == "short" { bytes[24] = 99 }
            let crc = bytes[8..<1240].withUnsafeBytes { crc32(0, $0.baseAddress, 1232) }
            for j in 0..<4 { bytes[1240+j] = UInt8(truncatingIfNeeded: crc >> (8*j)) }
            return SensorReceipt(recording: change == "session" ? 6 : 5, id: Int64(i),
                anchor: Int64(i), received: Date(timeIntervalSince1970: Double(1000+i)),
                elapsed: Double(i) + 0.5, route: change == "route" ? 4 : 5, revision: revision,
                frame: change == "break" ? Data() : Data(bytes))
        }
        for i in 1...62 {
            try await database.insert(PhoneReceipt(recording: 5, id: Int64(i),
                received: Date(timeIntervalSince1970: Double(1000+i)-0.5),
                elapsed: Double(i), bpm: 75, startsSegment: i == 6, rrBytes: Data(), contactConfirmed: i != 13 && i != 14))
            try await database.insert(receiptFor(i))
        }
        let start = Date(timeIntervalSince1970: 1001)
        let short = try await database.sensorWindow(in: DateInterval(start: start, duration: 61))
        precondition(short.motionWindows == 0 && short.peakRotationDPS == nil)
        let full = try await database.sensorWindow(in: DateInterval(start: start, duration: 62))
        // Last window lacks a closing receipt, first crosses a heart interruption.
        precondition(full.motionWindows == 12 && full.pulseBrackets == 10)
        // Missing confirmation at the final pulse of one window and the first of the next.
        precondition(full.contactWindows == 8)
        precondition(full.sourceWindows == 0 && full.matchedMeanBPM == nil)
        // B183. Identical first-block differences, independent zero-drive controls.
        var pairedRows = [SensorReceipt]()
        func optical(_ change: String = "") -> SensorReview.Window {
            var window = SensorReview.Window()
            func add(_ row: SensorReceipt) {
                if change.isEmpty { pairedRows.append(row) }
                window.append(row)
            }
            var ordinal: Int64 = 0
            for i in 1...62 {
                let row = receiptFor(i)
                var m = Array(row.frame)
                if i <= 30 {
                    for j in 0..<100 { m[429 + j * 2] = 16; m[641 + j * 2] = 0 }
                }
                func checked(_ bytes: [UInt8]) -> Data {
                    var result = bytes
                    let end = result.count - 4
                    let crc = result[8..<end].withUnsafeBytes { crc32(0, $0.baseAddress, UInt32(end-8)) }
                    for j in 0..<4 { result[end+j] = UInt8(truncatingIfNeeded: crc >> (8*j)) }
                    return Data(result)
                }
                let early = (change == "early" || change == "late") && i == 3
                let time = row.elapsed + (change == "late" && i >= 3 ? 3 : 0)
                if change == "early" && i >= 3 { m[11] += 1; m[15] += 1 }
                if !early {
                    ordinal += 1
                    add(receipt(checked(m), ordinal, elapsed: time))
                }
                var o = light
                o[11] = m[11]
                o[15] = m[15]
                o[1294] = 0
                if change == "offset" && i == 5 { o[38] = 8 }
                if change == "switch" && i >= 15 { o[38] = 8 }
                if change == "phase" { o[19] = 71; o[20] = 1 }
                if change == "short" { o[26] = 24 }
                for j in 0..<25 {
                    let t = i * 25 + j
                    for base in [26,1292,1714] {
                        for column in [21,221] {
                            let pos = base + column + j * 4
                            let prime = base == 1292 ? (column == 21 ? 173 : 137) : 211
                            o[pos] = UInt8(t * t % prime)
                            for k in 1...3 { o[pos+k] = 0 }
                        }
                    }
                }
                for _ in 0..<(change == "duplicate" && i == 5 ? 2 : 1) {
                    ordinal += 1
                    add(receipt(checked(o), ordinal, route: change == "route" ? 3 : 5,
                        recording: change == "session" ? 2 : 1, elapsed: early ? row.elapsed - 0.1 : time + 0.1))
                }
                if early {
                    ordinal += 1
                    add(receipt(checked(m), ordinal, elapsed: time))
                }
            }
            window.finish()
            return window
        }
        let optics = optical()
        precondition(optics.opticalWindows == 15 && optics.quietSpanCount == 1)
        // Quiet rows 3...30 span elapsed 3.6...30.6. Include both endpoints, split at 19.
        let base = Date(timeIntervalSince1970: 20_000)
        for i in 0...62 {
            let elapsed = i == 0 ? 0 : Double(i) + 0.6
            let bytes = i == 19 ? Data() : (i == 8 ? Data([1, 3, 2, 3]) : Data([1, 3]))
            for id: Int64 in [91, 92] {
                try await database.insert(PhoneReceipt(recording: id, id: Int64(i+1),
                    received: base.addingTimeInterval(i == 10 ? 64 : elapsed), elapsed: elapsed, bpm: 72,
                    startsSegment: i == 25, rrBytes: id == 91 ? bytes : Data([1, 3, 1, 3])))
            }
        }
        for row in pairedRows {
            let index = Int(row.elapsed)
            let anchor = Int64(row.frame[9] == 20 ? index + 1 : index)
            try await database.insert(SensorReceipt(recording: 91, id: row.id, anchor: anchor,
                received: base.addingTimeInterval(row.elapsed), elapsed: row.elapsed,
                route: row.route, revision: row.revision, frame: row.frame))
        }
        let clipped = try await database.sensorWindow(in: DateInterval(start: base, duration: 64))
        precondition(clipped.quietIntervals.longest == 8 && clipped.quietIntervals.eligible == 0)
        let saved = try await database.sensorWindow(in: DateInterval(start: base, duration: 65))
        precondition(saved.quietSpanCount == 1 && saved.quietIntervals.longest == 17)
        precondition(saved.quietIntervals.eligible == 1 && saved.quietIntervals.heldOutPairs == 8)
        // The last field is exactly at the closed optical end. The preceding anchor
        // is outside the optical span and the other recording must stay separate.
        var tail = QuietIntervals()
        try await database.addQuietIntervals(recording: 91, anchors: 25...31, elapsed: 25.6...30.6,
            in: DateInterval(start: base, duration: 65), to: &tail)
        precondition(tail.longest == 6)
        var splitIntervals = QuietIntervals()
        for i in 1...24 {
            let bytes: Data = i == 12 ? Data([0, 0]) : Data([1, 3])
            splitIntervals.receive(id: Int64(i), elapsed: Double(i), interrupted: i == 9, bytes: bytes)
        }
        splitIntervals.endSpan()
        precondition(splitIntervals.longest == 12 && splitIntervals.eligible == 0)
        precondition(optical("switch").quietSpanCount == 2)
        precondition(optical("offset").quietSpanCount == 1)
        let shape = optics.opticalComparison!
        precondition(shape.quietCount == 7 && shape.otherCount == 8)
        precondition(shape.quietCorrelation! > 0.999 && shape.otherCorrelation! > 0.999 && shape.controlAdvantage! > 0.1)
        precondition(optical("early").opticalWindows == 15)
        precondition(optical("late").opticalWindows == 14)
        precondition(optical("offset").opticalWindows == 14)
        for change in ["phase", "short", "route", "session", "duplicate"] {
            let invalid = optical(change)
            precondition(invalid.opticalWindows == 0 && invalid.opticalComparison == nil)
        }
        // Interleave C40 with R21, without any HRS anchors. Include exact header boundaries.
        func paired(_ change: String = "") -> SensorReview.Window {
            var review = SensorReview.Window()
            var ordinal: Int64 = 0
            for i in 1...62 {
                let motion = receiptFor(i, change: change == "fraction" ? "phase" : "")
                ordinal += 1
                review.append(receipt(motion.frame, ordinal, recording: 5, elapsed: motion.elapsed))
                if (change == "gap" && i == 5) || (change == "fraction" && i == 3) { continue }
                var pulse = [UInt8](repeating: 0, count: 32)
                pulse[0..<10] = [170,1,24,0,1,0,34,225,40,2]
                pulse[10] = UInt8(i + (change == "clock" ? 80 : 40))
                if change == "fraction" { pulse[14] = 70; pulse[15] = 1 }
                if change == "jitter" && i == 5 { pulse[15] = 100 }
                pulse[16] = UInt8(70 + i % 5)
                if change == "rate" && i == 5 { pulse[16] = 0 }
                pulse[26] = change == "off" && i == 5 ? 0 : (change == "unknown" ? 9 : 1)
                if change == "correction" && i == 62 {
                    pulse[10] = 97 // Replaces the final pulse in the last closed block.
                    pulse[26] = 0
                }
                let crc = pulse[8..<28].withUnsafeBytes { crc32(0, $0.baseAddress, 20) }
                for j in 0..<4 { pulse[28+j] = UInt8(truncatingIfNeeded: crc >> (8*j)) }
                let count = change == "duplicate" && i == 5 ? 2 : 1
                for _ in 0..<count {
                    ordinal += 1
                    review.append(receipt(Data(pulse), ordinal, route: change == "route" ? 3 : 5,
                        recording: change == "session" ? 6 : 5, elapsed: motion.elapsed + 0.25))
                }
            }
            review.finish()
            return review
        }
        let aligned = paired()
        precondition(aligned.motionWindows == 12 && aligned.pulseBrackets == 0)
        precondition(aligned.sourceWindows == 11 && aligned.matchedMeanBPM == 72)
        // Pulse 3 is missing. Pulse 4 is one tick before header 4, so it fills interval 3.
        precondition(paired("fraction").sourceWindows == 11)
        for change in ["gap", "rate", "jitter"] { precondition(paired(change).sourceWindows == 10) }
        for change in ["clock", "session", "off", "route", "duplicate", "unknown", "correction"] {
            let unmatched = paired(change)
            precondition(unmatched.sourceWindows == 0 && unmatched.matchedMeanBPM == nil)
        }
        precondition(full.peakVariationG == 0.125 && full.peakRotationDPS == 125)
        // Insert one transition without disturbing the otherwise continuous motion indices.
        var split = SensorReview.Window()
        for i in 1...62 {
            if i == 32 { split.append(receipt(off, 32, route: 4, recording: 5, elapsed: 32)) }
            let row = receiptFor(i)
            split.append(SensorReceipt(recording: 5, id: row.id + (i >= 32 ? 1 : 0), anchor: row.anchor,
                received: row.received, elapsed: row.elapsed, route: row.route, revision: revision, frame: row.frame))
        }
        split.finish()
        precondition(split.wearEvents == 1 && split.motionPackets == 62 && split.motionWindows == 0)
        for change in ["break", "session", "route", "duplicate", "phase", "rail", "short"] {
            var bad = SensorReview.Window()
            for i in 1...62 { bad.append(receiptFor(i, change: i == 31 ? change : "")) }
            bad.finish()
            precondition(bad.motionWindows == 0 && bad.pulseBrackets == 0 && bad.peakVariationG == nil)
        }
    }

    static func checkWindow(_ database: LiveDatabase, template: Data) async throws {
        let start = Date(timeIntervalSince1970: 1)
        let first = try await database.sensorWindow(in: DateInterval(start: start, duration: 2))
        precondition(first.motionPackets == 1 && first.opticalPackets == 1 && first.summaries == 0)
        let stored = try await database.sensorWindow(in: DateInterval(start: start.addingTimeInterval(2), duration: 1))
        precondition(stored.summaries == 1 && stored.thermalCandidates == 1 && stored.experimentalMean == nil)
        precondition(stored.oxygenCandidates == 0 && stored.ambiguousOxygen == 1 && stored.oxygenContext == 1)

        var oxygen = SensorReview.Window()
        for i in 1...5 {
            let values: [UInt8] = [98, 98, 97, 0, 3]
            let data = frame(i, oxygen: values[i-1]) { bytes in
                bytes[36] = UInt8(((i-1) % 4) << 4)
                bytes[81] = i <= 2 ? 48 : 0
            }
            oxygen.append(receipt(data, Int64(i)))
        }
        precondition(oxygen.sourceBits == [2,1,1,1] && oxygen.repeatedOxygen == 1)
        precondition(oxygen.oxygenInside == 2 && oxygen.oxygenOutside == 2)
        precondition(oxygen.oxygenZero == 1 && oxygen.oxygenOther == 1)
        precondition(oxygen.ambiguousOxygen == 2 && oxygen.oxygenCandidates == 1)
        oxygen.append(receipt(frame(7, oxygen: 3), 6))
        precondition(oxygen.repeatedOxygen == 1)
        precondition(stored.storedSleepFlags == 1 && stored.storedPulse.rates == 1)
        precondition(stored.storedPulse.rateOnly == 1 && stored.storedPulse.meanAbsoluteDifference == nil)
        precondition(stored.storedCounterReports == 1 && stored.storedCounterChange == nil)
        func frame(_ n: Int, skin: UInt16 = 3300, oxygen: UInt8 = 97,
                   edit: (inout Data) -> Void = { _ in }) -> Data {
            var bytes = template
            for offset in [11, 15] {
                for i in 0..<4 { bytes[offset+i] = UInt8(truncatingIfNeeded: (n + offset) >> (8*i)) }
            }
            bytes[73] = UInt8(truncatingIfNeeded: skin)
            bytes[74] = UInt8(skin >> 8)
            bytes[82] = oxygen
            edit(&bytes)
            let checksum = bytes[8..<120].withUnsafeBytes { crc32(0, $0.baseAddress, 112) }
            for i in 0..<4 { bytes[120+i] = UInt8(truncatingIfNeeded: checksum >> (8*i)) }
            return bytes
        }
        // R254. Outside records repeat the first interval or reset the counter.
        // Neither edge should affect a comparison within the selected seconds.
        func selectionRow(_ i: Int, source: UInt8 = 0, count: UInt8? = nil,
                          phase: UInt16 = 0) -> StoredSummary {
            let counts: [UInt8] = [201, 100, 103, 103, 107, 108, 50]
            let rates: [UInt8] = [120, 25, 60, 250, 0, 251, 24]
            let activities: [UInt8] = [0, 0, 1, 2, 2, 0, 1]
            let counter = count ?? counts[i]
            let data = frame(i + 1) { bytes in
                bytes[19] = UInt8(truncatingIfNeeded: phase)
                bytes[20] = UInt8(phase >> 8)
                bytes[22] = rates[i]
                bytes[23] = i < 3 || i == 4 ? 1 : 0
                bytes[24] = i < 3 ? 232 : 0
                bytes[25] = i < 3 ? 3 : 0
                bytes[57] = source == 0 ? counter : UInt8(200 - i * 10)
                bytes[58] = 0
                bytes[61] = source == 0 ? 0 : counter
                bytes[62] = 0
                bytes[63] = activities[i]
                bytes[64] = source
            }
            guard let row = StoredSummary(Array(data)[...]) else { preconditionFailure("Invalid R254 fixture") }
            return row
        }
        let selectionRows = (0...6).map { selectionRow($0) }
        guard let clipped = SensorReview.StoredSelection(selectionRows[1...5]) else { preconditionFailure() }
        precondition(clipped.meanRate == 335.0 / 3 && clipped.rateCount == 3)
        precondition(clipped.pulse.compared == 2 && clipped.pulse.meanAbsoluteDifference == 17.5)
        precondition(clipped.intervals.repeats == 1 && clipped.intervals.missingSlots == 1)
        precondition(clipped.intervals.longestReports == 1)
        precondition(clipped.counterChange == 8 && clipped.activityPairs == 2)
        let anchor = SensorReview.StoredSelection(selectionRows[2...2])
        precondition(anchor?.counterChange == nil && anchor?.intervals.repeats == 0)
        precondition(anchor?.intervals.longestReports == 1)
        let noRate = SensorReview.StoredSelection(selectionRows[4...6])
        precondition(noRate?.meanRate == nil && noRate?.rateCount == 0)
        let alternateSelection = (1...5).map { selectionRow($0, source: 16) }
        let alternateCounter = SensorReview.StoredSelection(alternateSelection[...])
        precondition(alternateCounter?.counterChange == 8 && alternateCounter?.activityPairs == 2)
        for badCounter in [selectionRow(2, count: 1), selectionRow(2, count: 105),
                           selectionRow(2, source: 16), selectionRow(2, source: 32)] {
            let result = SensorReview.StoredSelection([selectionRows[1], badCounter, selectionRows[3]][...])
            precondition(result?.counterChange == nil && result?.rateCount == 3)
            precondition(result?.intervals.repeats == 1)
        }
        for broken in [[], [selectionRows[1], selectionRows[1]], [selectionRows[1], selectionRows[3]],
                       [selectionRow(1, phase: 32768)], [selectionRows[1], selectionRow(2, phase: 1)]] {
            precondition(SensorReview.StoredSelection(broken[...]) == nil)
        }
        func bursts(_ change: String = "", spacing: Int = 0, edit: (Int, inout Data) -> Void = { _, _ in }) -> SensorReview.Window.OxygenWindows {
            var w = SensorReview.Window()
            for i in 1...(32 + spacing) {
                let inside = (2...31).contains(i) || (spacing > 0 && (spacing+2...spacing+31).contains(i))
                let code: UInt8 = inside ? (change == "sparse" && i > 5 ? 3 : 97) :
                    (change == "betweenPartial" && i == 200 ? 97 : 0)
                let second = change == "betweenGap" && i >= 200 ? i + 1 : i
                let data = frame(second, oxygen: code) { bytes in
                    bytes[81] = 32
                    bytes[75] = 0
                    bytes[77] = 1
                    bytes[79] = change == "marker" ? (inside ? 98 : 6) : 2
                    bytes[80] = inside ? 1 : 12
                    if i == 14 {
                        if change == "rail" { bytes[80] = 240 }
                        if change == "clock" { bytes[20] = 128 }
                        if change == "short" { bytes[82] = 0 }
                    }
                    if inside { edit(i - 2, &bytes) }
                }
                w.append(receipt(data, Int64(i), route: change == "split" && i == 14 ? 4 : 5,
                                 firmware: change == "revision" && i == 14 ? "other" : revision))
            }
            w.finish()
            return w.oxygenWindows
        }
        let channels = bursts(spacing: 1200)
        precondition(channels.complete == 2 && channels.candidates == 2 && channels.periodic == 1)
        precondition(channels.transitions == 2 && channels.markers == 0)
        // R268. Start-to-start spacing includes the 30-second report.
        for (spacing, shortMatch, longMatch) in [(599, 0, 0), (600, 1, 0), (601, 0, 0),
                                                (1199, 0, 0), (1200, 0, 1), (1201, 0, 0)] {
            let timing = bursts(spacing: spacing)
            precondition(timing.complete == 2 && timing.pairs == 1)
            precondition(timing.latestSpacingSeconds == spacing && timing.latestGapSeconds == spacing - 30)
            precondition(timing.shortGap == shortMatch && timing.longGap == longMatch)
            precondition(timing.periodic == ((1199...1200).contains(spacing) ? 1 : 0))
        }
        for condition in ["betweenPartial", "betweenGap"] {
            let timing = bursts(condition, spacing: 600)
            precondition(timing.complete == 2 && timing.pairs == 0)
            precondition(timing.latestSpacingSeconds == nil && timing.latestGapSeconds == nil)
            precondition(timing.shortGap == 0 && timing.longGap == 0)
        }
        let savedBursts = (1...632).map { second in
            let hasCode = (2...31).contains(second) || (602...631).contains(second)
            return StoredSummary(Array(frame(second, oxygen: hasCode ? 97 : 0))[...])!
        }
        guard let fullTiming = SensorReview.StoredSelection(savedBursts[...])?.oxygenWindows,
              let clippedTiming = SensorReview.StoredSelection(savedBursts.dropLast())?.oxygenWindows else {
            preconditionFailure("Invalid R268 selection fixture")
        }
        precondition(fullTiming.complete == 2 && fullTiming.pairs == 1 && fullTiming.shortGap == 1)
        precondition(fullTiming.latestSpacingSeconds == 600 && fullTiming.latestGapSeconds == 570)
        precondition(clippedTiming.complete == 1 && clippedTiming.pairs == 0 && clippedTiming.latestGapSeconds == nil)
        let marker = bursts("marker")
        precondition(marker.complete == 1 && marker.transitions == 0 && marker.markers == 1)
        let rail = bursts("rail"), sparse = bursts("sparse")
        precondition(rail.candidates == 1 && rail.transitions == 0 && sparse.complete == 1 && sparse.candidates == 0)
        // R267. Compare the stricter firmware hypothesis independently of the five-code screen.
        precondition(channels.overTwentyInContext == 2 && channels.dependentOn98 == 0)
        let twenty = bursts { i, b in if i >= 20 { b[82] = 101 } }
        precondition(twenty.candidates == 1 && twenty.overTwenty == 0 && twenty.overTwentyInContext == 0)
        let borderline = bursts { i, b in
            b[82] = i < 10 ? 70 : i < 20 ? 100 : i == 20 ? 98 : 69
            b[81] = i.isMultiple(of: 2) ? 48 : 32
        }
        precondition(borderline.overTwenty == 1 && borderline.overTwentyInContext == 1 && borderline.dependentOn98 == 1)
        let outside = bursts { i, b in if i >= 20 { b[81] = 16 } }
        precondition(outside.overTwenty == 1 && outside.overTwentyInContext == 0 && outside.dependentOn98 == 0)
        let robust = bursts { i, b in if i >= 21 { b[82] = 98 } }
        precondition(robust.overTwentyInContext == 1 && robust.dependentOn98 == 0)
        for change in ["clock", "short", "split", "revision"] { precondition(bursts(change).complete == 0) }
        var changedRevision = SensorReview.Window()
        changedRevision.append(receipt(frame(1), 1))
        changedRevision.append(receipt(frame(2), 2, firmware: "other"))
        precondition(changedRevision.repeatedOxygen == 0)
        func firstBurst(after delay: Int = 3, entryFraction: UInt16 = 0, burstFraction: UInt16 = 0,
                        code: UInt8 = 97, skip: Int? = nil, trailingZero: Bool = true,
                        edit: (Int, inout Data) -> Void = { _, _ in }) -> SensorReview.Window.OxygenWindows {
            var window = SensorReview.Window()
            var ordinal: Int64 = 0
            let onset = delay + 2
            let end = onset + (trailingZero ? 30 : 29)
            for i in 1...end where i != skip {
                let data = frame(i, oxygen: (onset..<(onset + 30)).contains(i) ? code : 0) { bytes in
                    bytes[81] = i == 1 ? 0 : 32
                    let fraction = i == onset ? burstFraction : (i == 2 ? entryFraction : 0)
                    bytes[19] = UInt8(truncatingIfNeeded: fraction)
                    bytes[20] = UInt8(fraction >> 8)
                    edit(i, &bytes)
                }
                ordinal += 1
                // A pulled history can arrive much faster than its source clock.
                window.append(receipt(data, ordinal, elapsed: Double(ordinal) / 10))
            }
            window.finish()
            return window.oxygenWindows
        }
        let immediate = firstBurst(after: 0).firstBurst
        precondition(immediate.entries == 1 && immediate.complete == 1 && immediate.eligible == 1)
        precondition(immediate.timed == 1 && immediate.near == 0 && immediate.latestTicks == 0)
        let statusOnly = firstBurst(after: 1176, code: 160).firstBurst
        precondition(statusOnly.entries == 1 && statusOnly.complete == 1 && statusOnly.eligible == 0)
        precondition(statusOnly.timed == 1 && statusOnly.near == 1 && statusOnly.latestTicks == 1176 * 32768)
        for (seconds, entry, burst, near) in [(1173, 8, 7, 0), (1173, 8, 8, 1), (1179, 8, 7, 1), (1179, 8, 8, 0)] {
            let timing = firstBurst(after: seconds, entryFraction: UInt16(entry), burstFraction: UInt16(burst)).firstBurst
            precondition(timing.timed == 1 && timing.near == near)
            precondition(timing.latestTicks == Int64(seconds * 32768 + burst - entry))
        }
        for timing in [firstBurst(entryFraction: 32768).firstBurst, firstBurst(burstFraction: 32768).firstBurst] {
            precondition(timing.complete == 1 && timing.eligible == 1 && timing.timed == 0 && timing.latestTicks == nil)
        }
        let alreadyInState = firstBurst { _, bytes in bytes[81] = 32 }.firstBurst
        precondition(alreadyInState.entries == 0 && alreadyInState.complete == 0)
        let early = firstBurst { i, bytes in if i == 3 { bytes[82] = 1 } }.firstBurst
        precondition(early.entries == 1 && early.complete == 0)
        let burstGap = firstBurst(skip: 3).firstBurst
        precondition(burstGap.entries == 1 && burstGap.complete == 0)
        let partial = firstBurst(trailingZero: false).firstBurst
        precondition(partial.entries == 1 && partial.complete == 0)
        let interrupted = firstBurst { i, bytes in if i == 7 { bytes[81] = 0 } }.firstBurst
        precondition(interrupted.entries == 2 && interrupted.complete == 0)
        func comparison(_ change: String = "") -> SensorReview.Window {
            var w = SensorReview.Window()
            var rows = [StoredSummary]()
            for i in 1...5 {
                let data = frame(change == "gap" && i > 2 ? i+1 : i,
                                 skin: [4100, 3401, 3300, 60536, 3100][i-1],
                                 oxygen: [100, 98, 160, 91, 0][i-1]) { bytes in
                    bytes[81] = i == 1 || change == "none" ? 48 : 35
                    if change == "even" && i == 5 { bytes[81] = 0 }
                    if change == "invalid" && i == 4 { bytes[20] = 128 }
                }
                rows.append(StoredSummary(Array(data)[...])!)
                w.append(receipt(data, Int64(i)))
            }
            w.finish()
            if change != "invalid" {
                let reference = StoredSummary.inspect82(rows)
                precondition(w.stateMedian == reference?.state2MedianSkin && w.stateCodeMean == reference?.state2Mean82)
            }
            return w
        }
        let byState = comparison()
        precondition(byState.stateMedian == 33 && byState.stateTemperatures == 3)
        precondition(byState.stateCodeMean == 94.5 && byState.stateCodes == 2 && byState.stateAmbiguous == 1)
        precondition(comparison("even").stateMedian == 33.505)
        for change in ["none", "invalid", "gap"] {
            let rejected = comparison(change)
            precondition(rejected.stateMedian == nil && rejected.stateCodeMean == nil)
        }
        var alternate = SensorReview.Window()
        for i in 1...2 {
            let data = frame(i) { bytes in
                bytes[23] = 3
                bytes[24] = 1
                bytes[28] = 2
                bytes[57] = 100
                bytes[61] = UInt8(i * 2)
                bytes[64] = 0x10
                bytes[81] = i == 1 ? 32 : 48
            }
            alternate.append(receipt(data, Int64(i)))
        }
        precondition(alternate.storedCounterChange == 2 && alternate.counterChange == nil)
        precondition(alternate.storedSleepFlags == 1 && alternate.storedPulse.nonzeroFields == 4)
        precondition(alternate.storedPulse.incomplete == 2 && alternate.livePulse.incomplete == 0)
        var rates = SensorReview.Window()
        for i in 1...2 {
            let sample = frame(i) { bytes in
                bytes[22] = i == 1 ? 60 : 80
                bytes[23] = 2
                bytes[24...27] = Data([132, 3, 76, 4]) // 900, 1100
            }
            rates.append(receipt(sample, Int64(i)))
        }
        precondition(rates.storedPulse.compared == 2 && rates.storedPulse.meanAbsoluteDifference == 10)
        precondition(rates.livePulse.compared == 0)
        precondition(rates.storedIntervals.repeats == 1 && rates.storedIntervals.longestReports == 1)
        precondition(alternate.storedIntervals.missingSlots == 2 && alternate.storedIntervals.longestReports == 0)
        func beat(_ n: Int, _ words: [UInt16], phase: UInt16 = 0) -> Data {
            frame(n) { bytes in
                bytes[19] = UInt8(truncatingIfNeeded: phase)
                bytes[20] = UInt8(phase >> 8)
                bytes[23] = UInt8(words.count)
                for (j, word) in words.enumerated() {
                    bytes[24 + j*2] = UInt8(truncatingIfNeeded: word)
                    bytes[25 + j*2] = UInt8(word >> 8)
                }
            }
        }
        var excluded = SensorReview.Window()
        for i in 1...2 { excluded.append(receipt(beat(i, [500]), Int64(i))) }
        precondition(excluded.storedIntervals.repeats == 1 && excluded.storedIntervals.longestReports == 0)
        var beats = SensorReview.Window()
        for (i, words) in [[UInt16(845)], [900], [550,550]].enumerated() {
            beats.append(receipt(beat(i+1, words), Int64(i+1)))
        }
        let spanCheck = beats.storedIntervals
        precondition(spanCheck.longestReports == 3 && spanCheck.longestFields == 4)
        precondition(spanCheck.summedMilliseconds == 2000 && spanCheck.residualSpan == 100)
        for bad in [receipt(beat(4, []), 4), receipt(beat(4, [800,0,810]), 4),
                    receipt(beat(4, [500]), 4), receipt(beat(4, [550,550]), 4),
                    receipt(beat(4, [901], phase: 1), 4), receipt(beat(4, [901], phase: 32768), 4),
                    receipt(beat(4, [901]), 4, route: 3), receipt(beat(4, [901]), 5),
                    receipt(beat(4, [901]), 4, recording: 2), receipt(beat(4, [901]), 4, elapsed: 0),
                    receipt(beat(5, [901]), 4), receipt(beat(3, [901]), 4), receipt(Data(), 4)] {
            var split = beats
            split.append(bad)
            split.append(receipt(beat(5, [990]), 5))
            precondition(split.storedIntervals.longestReports == 3)
        }
        beats.append(receipt(beat(5, [810]), 4))
        precondition(beats.storedIntervals.breaks == 1)
        precondition(beats.storedIntervals.indexGaps == 1 && beats.storedIntervals.timeGaps == 1)
        var reordered = SensorReview.Window()
        for (index, time) in [(1,1), (1,1), (2,2), (3,4), (5,5), (6,6)] {
            let data = frame(index) { bytes in
                bytes[15] = UInt8(time + 15)
                bytes[23] = 1
                bytes[24] = UInt8(index)
                bytes[25] = 3
            }
            reordered.append(receipt(data, Int64(reordered.summaries + 1)))
        }
        let gaps = reordered.storedIntervals
        precondition(gaps.nonadvancing == 1 && gaps.indexGaps == 1 && gaps.timeGaps == 1)
        precondition(gaps.breaks == 3 && gaps.longestReports == 2 && gaps.summedMilliseconds == 774)
        var reversed = reordered
        reversed.append(receipt(beat(1, [700]), 7))
        precondition(reversed.storedIntervals.nonadvancing == 2 && reversed.storedIntervals.breaks == 4)
        reordered.append(receipt(beat(1, [700]), 7, route: 3))
        precondition(reordered.storedIntervals.nonadvancing == 1 && reordered.storedIntervals.breaks == 3)
        for n in 6...8 { beats.append(receipt(beat(n, [UInt16(990+n)]), Int64(n-1))) }
        precondition(beats.storedIntervals.longestReports == 4 && beats.storedIntervals.summedMilliseconds == 2991)
        precondition(beats.storedIntervals.residualSpan == 9)
        for next in [frame(3), frame(3) { $0[64] = 0x20 },
                     frame(3) { $0[64] = 0x10; $0[61] = 3 },
                     frame(3) { $0[64] = 0x10; $0[61] = 10 }] {
            var broken = alternate
            broken.append(receipt(next, 3))
            precondition(broken.storedCounterChange == nil)
        }
        func activity(_ n: Int, _ counter: UInt8, _ code: UInt8, source: UInt8 = 0) -> Data {
            frame(n) { bytes in
                bytes[57] = source == 0 ? counter : 30
                bytes[59] = 90
                bytes[60] = code == 255 ? 1 : 0
                bytes[61] = source == 0 ? 0 : counter
                bytes[63] = code
                bytes[64] = source
            }
        }
        var movement = SensorReview.Window()
        let records = [activity(1, 1, 0), activity(2, 2, 1), activity(3, 6, 2),
                       activity(4, 7, 255), activity(5, 8, 1, source: 16), activity(6, 9, 2, source: 16),
                       activity(7, 16, 1, source: 16), activity(8, 17, 0, source: 16),
                       activity(9, 18, 2, source: 32), activity(10, 19, 1), activity(12, 20, 2)]
        for (i, data) in records.enumerated() { movement.append(receipt(data, Int64(i+1))) }
        precondition(movement.storedCounterChange == nil && movement.activityPairs == 3)
        precondition(movement.activityCodes == [2,4,4,1] && movement.unknownCadence == 1)
        precondition(movement.alternateSources == 4 && movement.storedCounterReports == 10)
        precondition(movement.motionPackets == 0 && movement.counterChange == nil)
        var badClock = SensorReview.Window()
        for i in 1...2 {
            badClock.append(receipt(frame(i) { $0[19] = 0; $0[20] = 128 }, Int64(i)))
        }
        precondition(badClock.thermal.repeats == 0 && badClock.thermal.longestUnchanged == 0)
        var run = SensorReview.Window()
        for i in 1...299 { run.append(receipt(frame(i), Int64(i))) }
        precondition(run.experimentalMean == nil)
        for bad in [receipt(frame(299), 300), receipt(frame(301), 300), receipt(frame(300), 301),
                    receipt(frame(300), 300, route: 4), receipt(frame(300), 300, recording: 2),
                    receipt(frame(300), 300, elapsed: 1), receipt(frame(300, skin: 60536), 300),
                    receipt(frame(300) { $0[19] ^= 1 }, 300), receipt(frame(300) { $0[20] = 128 }, 300),
                    receipt(Data(), 300), receipt(frame(300), 300, firmware: "other")] {
            var split = run
            split.append(bad)
            precondition(split.thermal.repeats == 298 && split.thermal.longestUnchanged == 299)
            precondition(split.thermal.changes == 0 && split.thermal.repeatsWithPulseChange == 0)
            split.append(receipt(frame(301), 301))
            precondition(split.experimentalMean == nil)
        }
        var restarted = run
        restarted.append(receipt(frame(300), 300, elapsed: 1))
        restarted.append(receipt(frame(301), 301))
        precondition(restarted.thermal.repeats == 299 && restarted.thermal.longestUnchanged == 299)
        run.append(receipt(frame(300), 300))
        precondition(run.storedCounterChange == 0)
        precondition(run.experimentalMean == 33 && run.repeatedThermal == 299 && run.oxygenCandidates == 300)
        precondition(run.thermal.repeats == 299 && run.thermal.longestUnchanged == 300)
        precondition(run.thermal.changes == 0 && run.thermal.repeatsWithPulseChange == 0)
        var changingPulse = run
        changingPulse.append(receipt(frame(301) {
            $0[22] = $0[22] == 80 ? 90 : 80
            $0[69] ^= 1
            $0[71] ^= 1
        }, 301))
        changingPulse.append(receipt(frame(302, skin: 3400), 302))
        precondition(changingPulse.thermal.repeats == 300 && changingPulse.thermal.longestUnchanged == 301)
        precondition(changingPulse.thermal.changes == 1 && changingPulse.thermal.repeatsWithPulseChange == 1)
        precondition(changingPulse.thermal.repeatsWithAuxiliaryChange == 1)
        run.append(receipt(frame(300), 301))
        precondition(run.experimentalMean == nil)

        // One continuous replay longer than a full packet page.
        let recording: Int64 = 4
        try await database.insert(PhoneReceipt(recording: recording, id: 1, received: start, elapsed: 0,
                                               bpm: 65, startsSegment: false, rrBytes: Data()))
        for i in 10...522 {
            try await database.insert(receipt(beat(i, [UInt16(i.isMultiple(of: 2) ? 999 : 1001)]), Int64(i), recording: recording))
        }
        let span = DateInterval(start: Date(timeIntervalSince1970: 10), duration: 513)
        let long = try await database.sensorWindow(in: span)
        precondition(long.summaries == 513 && long.experimentalMean == 33)
        precondition(long.storedIntervals.longestReports == 513 && long.storedIntervals.residualSpan == 1)
        precondition(long.storedIntervals.summedMilliseconds == 512000)
        let original = beat(10, [999])
        func saved(_ end: Int) async throws -> SensorReview.Window {
            try await database.sensorWindow(in: DateInterval(start: span.start, duration: Double(end - 10)))
        }
        try await database.insert(receipt(original, 523, recording: recording))
        let replayed = try await saved(524)
        precondition(replayed.summaries == 513 && replayed.repeatsByInput[.summary, default: 0] == 1)
        precondition(replayed.conflictsByInput[.summary, default: 0] == 0 && replayed.experimentalMean == 33)
        precondition(replayed.storedIntervals.longestReports == 513 && replayed.storedPulse.compared == 513)
        // The same millisecond projection with a different raw fraction is a conflict.
        try await database.insert(receipt(beat(10, [999], phase: 1), 524, recording: recording))
        try await database.insert(receipt(original, 525, recording: recording))
        let conflict = try await saved(526)
        precondition(conflict.summaries == 512 && conflict.conflictsByInput[.summary, default: 0] == 4)
        precondition(conflict.repeatsByInput[.summary, default: 0] == 0 && conflict.experimentalMean == nil)
        precondition(conflict.storedPulse.compared == 512 && conflict.storedIntervals.longestReports == 512)
        precondition(conflict.storedCounterChange == nil && conflict.thermalCandidates == 512)
        let page = try await database.sensorReplay(in: recording, after: 522, limit: 3)
        precondition(page.count == 3 && page.last?.frames == 3)
        let bounded = try await saved(524)
        precondition(bounded.conflictsByInput[.summary, default: 0] == 0 && bounded.repeatsByInput[.summary, default: 0] == 1)
        try await database.insert(receipt(original, 526, route: 4, recording: recording))
        var damaged = original
        damaged[70] ^= 1
        try await database.insert(receipt(damaged, 527, route: 4, recording: recording))
        let isolated = try await saved(528)
        precondition(isolated.summaries == 513 && isolated.invalid == 1 && isolated.conflictsByInput[.summary, default: 0] == 4)
        let changedUnknown = frame(10) { data in
            data[23] = 1
            data[24] = 231
            data[25] = 3
            data[119] = 1
        }
        try await database.insert(receipt(changedUnknown, 528, route: 4, recording: recording))
        let unknown = try await saved(529)
        precondition(unknown.conflictsByInput[.summary, default: 0] == 6 && unknown.summaries == 512)
        let onlyConflicts = try await database.sensorWindow(in: DateInterval(start: Date(timeIntervalSince1970: 526), duration: 3))
        precondition(onlyConflicts.summaries == 0 && onlyConflicts.conflictsByInput[.summary, default: 0] == 2 && onlyConflicts.invalid == 1)
        let interleaved = [beat(1,[890]),beat(1,[890]),beat(2,[895])]
        for (i, data) in interleaved.enumerated() {
            try await database.insert(receipt(data, Int64(530+i), recording: recording))
        }
        let gap = try await database.sensorWindow(in: DateInterval(start: Date(timeIntervalSince1970: 530), duration: 3))
        precondition(gap.summaries == 2 && gap.repeatsByInput[.summary] == 1 && gap.storedCounterChange == nil)
        precondition(gap.storedIntervals.longestReports == 1 && gap.storedIntervals.breaks == 1)
        try await database.delete(recording)
        let cleared = try await database.sensorWindow(in: span)
        precondition(cleared.summaries == 0 && cleared.experimentalMean == nil)
    }

    static func checkElectricalContinuity(raw: Data, filtered: Data, database: LiveDatabase) async throws {
        func packet(_ n: Int, rawSource: Bool = false, stored: Bool = false, count: Int? = nil,
                    fraction: UInt16 = 7, progress: UInt8 = 10, leads: Bool = true) -> Data {
            var frame = rawSource ? raw : filtered
            frame[8] = stored ? 47 : 43
            frame[11] = UInt8(n)
            frame[15] = UInt8(51 + n)
            frame[19] = UInt8(truncatingIfNeeded: fraction)
            frame[20] = UInt8(fraction >> 8)
            frame[22] = leads ? 10 : 2
            frame[25] = progress
            frame[26] = 0
            let codes = count ?? (rawSource ? 500 : 100)
            frame[32] = UInt8(truncatingIfNeeded: codes)
            frame[33] = UInt8(codes >> 8)
            let end = frame.count - 4
            let crc = frame[8..<end].withUnsafeBytes { crc32(0, $0.baseAddress, uInt(end - 8)) }
            for i in 0..<4 { frame[end+i] = UInt8(truncatingIfNeeded: crc >> (8*i)) }
            return frame
        }
        func replay(_ rows: [Data]) -> SensorReview.Window {
            var w = SensorReview.Window()
            for (i, bytes) in rows.enumerated() { w.append(receipt(bytes, Int64(i + 1))) }
            w.finish()
            return w
        }
        precondition(replay([packet(1)]).liveECG.filteredBlock?.count == 100)
        precondition(replay([packet(1, leads: false)]).liveECG.filteredBlock == nil)
        precondition(replay([packet(1, count: 99)]).liveECG.filteredBlock == nil)
        precondition(replay([packet(1, rawSource: true)]).liveECG.rawBlock == nil)
        // Independent impulses at the first and last positions in each part
        // of the 100-position comparison, straddling the raw packet boundary.
        func impulses(_ original: Data, _ slots: [Int], negative: Bool = false) -> Data {
            var data = original
            let isRaw = data[9] == 16
            let width = isRaw ? 3 : 2
            let size = width * (isRaw ? 500 : 100)
            data[34..<(34 + size)] = Data(repeating: 0, count: size)
            for slot in slots {
                let offset = 34 + slot * width
                if isRaw { data[offset+2] = 1 }
                else {
                    data[offset] = negative ? 255 : 1
                    data[offset+1] = negative ? 255 : 0
                }
            }
            let end = data.count - 4
            let crc = data[8..<end].withUnsafeBytes { crc32(0, $0.baseAddress, uInt(end - 8)) }
            for i in 0..<4 { data[end+i] = UInt8(truncatingIfNeeded: crc >> (8*i)) }
            return data
        }
        let previous = impulses(packet(1, rawSource: true, stored: true), [368,498])
        let current = impulses(packet(2, rawSource: true, stored: true), [3,363])
        precondition(replay([previous]).storedECG.rawBlock?[368] == 1)
        let target = impulses(packet(2), [0,26,27,99])
        for frames in [[previous,current,target], [target,previous,current], [previous,target,current]] {
            let match = replay(frames).ecgAlignment
            precondition(match.blocks == 1 && match.withheld == 0 && match.meanCorrelation == 1)
        }
        let inverse = impulses(packet(2), [0,26,27,99], negative: true)
        precondition(replay([previous,current,inverse]).ecgAlignment.meanCorrelation == -1)
        for frames in [[current,target], [previous,Data(),current,target], [previous,current,packet(2, fraction: 8)],
                       [previous,current,packet(3)], [previous,current,packet(2,count: 99)],
                       [previous,current,impulses(packet(2), [])], [previous,current,packet(2, stored: true)],
                       [previous,current,packet(1,progress: 30),target]] {
            let rejected = replay(frames).ecgAlignment
            precondition(rejected.blocks == 0 && rejected.meanCorrelation == nil)
        }
        for frames in [[previous,current,target,target], [previous,current,previous,target]] {
            let rejected = replay(frames).ecgAlignment
            precondition(rejected.blocks == 0 && rejected.withheld == 1)
        }
        for last in [receipt(target, 3, route: 4), receipt(target, 3, recording: 2), receipt(target, 4)] {
            var window = SensorReview.Window()
            window.append(receipt(previous, 1))
            window.append(receipt(current, 2))
            window.append(last)
            window.finish()
            precondition(window.ecgAlignment.blocks == 0)
        }
        let start = Date(timeIntervalSince1970: 4000)
        for (i, data) in [target,previous,current,current,impulses(current,[3])].enumerated() {
            try await database.insert(receipt(data, Int64(4000+i)))
        }
        let unique = try await database.sensorWindow(in: DateInterval(start: start, duration: 4))
        precondition(unique.ecgAlignment.blocks == 1 && unique.repeatsByInput[.electrical] == 1)
        let clipped = try await database.sensorWindow(in: DateInterval(start: start, duration: 2))
        precondition(clipped.ecgAlignment.blocks == 0)
        let conflict = try await database.sensorWindow(in: DateInterval(start: start, duration: 5))
        precondition(conflict.ecgAlignment.blocks == 0 && conflict.ecgAlignment.withheld == 1)
        precondition(conflict.conflictsByInput[.electrical] == 3)
        let overLimit = replay([previous,current] + (1...121).map { packet($0) })
        precondition(overLimit.ecgAlignment.blocks == 0 && overLimit.ecgAlignment.withheld == 1)
        for stored in [false, true] {
            for rawSource in [false, true] {
                func timing(_ frames: [Data]) -> SensorReview.Window.ElectricalContinuity {
                    let w = replay(frames)
                    let stream = stored ? w.storedECG : w.liveECG
                    return rawSource ? stream.rawTiming : stream.filteredTiming
                }
                let a = packet(1, rawSource: rawSource, stored: stored)
                let b = packet(2, rawSource: rawSource, stored: stored)
                let c = packet(3, rawSource: rawSource, stored: stored)
                let short = packet(2, rawSource: rawSource, stored: stored, count: 1)
                let partial = timing([a,short,c])
                precondition(partial.longest == 1 && partial.full == 2 && partial.partial == 1)
                precondition(timing([a,b,c]).longest == 3 && timing([a,c]).longest == 1)
                precondition(timing([a,b,c,b]).longest == 0 && timing([a,b,b]).excludedSegments == 1)
                precondition(timing([a,Data(),b]).longest == 1)
                precondition(timing([a,packet(2, rawSource: rawSource, stored: stored, fraction: 8)]).longest == 1)
                precondition(timing([packet(1, rawSource: rawSource, stored: stored, fraction: 32768)]).longest == 0)
                precondition(timing([a,packet(2, rawSource: rawSource, stored: stored, progress: 1)]).longest == 1)
            }
        }
        var separate = SensorReview.Window()
        separate.append(receipt(packet(1), 1))
        separate.append(receipt(packet(2), 2, route: 4))
        separate.append(receipt(packet(3), 3, route: 4, recording: 2))
        separate.append(receipt(packet(4), 5, route: 4, recording: 2))
        separate.finish()
        precondition(separate.liveECG.filteredTiming.longest == 1)
        // The ECG page receives only the contiguous contact attempt, without its tail.
        let firstECG = impulses(packet(1), [0])
        let lastECG = impulses(packet(2, progress: 100), [99], negative: true)
        let trace = replay([firstECG, lastECG, packet(3)]).liveECG.reviewSamples
        precondition(trace?.count == 200 && trace?.first == 1 && trace?.last == -1)
        precondition(replay([firstECG, packet(3, progress: 100)]).liveECG.reviewSamples == nil)
        let attempt = replay([packet(1), packet(2, leads: false), packet(3), packet(4, progress: 100),
                              packet(5), packet(7)]).liveECG
        precondition(attempt.attempts == 2 && attempt.interruptions == 1 && attempt.reviews == 1)
        precondition(attempt.reviewBlocks == 2 && attempt.afterReview == 2 && attempt.continuousAfterReview == 1)
        let restart = replay([packet(1), packet(2, progress: 100), packet(3), packet(4, progress: 100)]).liveECG
        precondition(restart.attempts == 1 && restart.reviews == 1 && restart.reviewBlocks == 2)
        precondition(restart.afterReview == 2 && restart.continuousAfterReview == 2)
        let empty = replay([packet(1, rawSource: true, stored: true),
                            packet(2, rawSource: true, stored: true, count: 0),
                            packet(3, rawSource: true, stored: true)])
        precondition(empty.storedECG.rawTiming.longest == 1 && empty.storedECG.raw == 1000)
        precondition(empty.storedECG.rawTiming.partial == 0)
        let invalid = replay([packet(1), packet(3, progress: 100)]).liveECG
        precondition(invalid.withheld == 1 && invalid.reviews == 0)
        let capped = replay((1...121).map { packet($0, progress: $0 == 4 ? 100 : 10) }).liveECG
        precondition(capped.withheld == 1 && capped.reviews == 0)
        let mixed = replay([packet(1), packet(1, rawSource: true, stored: true),
                            packet(2, progress: 100), packet(2, rawSource: true, stored: true)])
        precondition(mixed.liveECG.filteredTiming.longest == 2 && mixed.storedECG.rawTiming.longest == 2)
        precondition(mixed.liveECG.reviews == 1 && mixed.storedECG.reviews == 0)
    }

    static func checkBufferedClocks(_ database: LiveDatabase) async throws {
        func packet(_ tag: UInt8, _ index: UInt8, second: UInt32 = 1, fraction: UInt16 = 7,
                    edit: (inout Data) -> Void = { _ in }) -> Data {
            var bytes = Data(repeating: 0, count: 188)
            bytes.replaceSubrange(0..<16, with: [170,1,180,0,1,0,3,177,47,22,128,index,0,0,0,40])
            bytes[21] = tag
            for i in 0..<4 { bytes[23+i] = UInt8(truncatingIfNeeded: second >> (8*i)) }
            bytes[27] = UInt8(truncatingIfNeeded: fraction)
            bytes[28] = UInt8(fraction >> 8)
            bytes[35] = 1
            edit(&bytes)
            let crc = bytes[8..<184].withUnsafeBytes { crc32(0, $0.baseAddress, 176) }
            for i in 0..<4 { bytes[184+i] = UInt8(truncatingIfNeeded: crc >> (8*i)) }
            return bytes
        }
        func replay(_ frames: [Data]) -> SensorReview.Window {
            var w = SensorReview.Window()
            for (i, bytes) in frames.enumerated() { w.append(receipt(bytes, Int64(i+1))) }
            w.finish()
            return w
        }
        for tag: UInt8 in [5,9] {
            let a = packet(tag, 1)
            let cases = [a, packet(tag, 2, second: 40), packet(tag, 3, second: 41),
                         packet(tag, 4, second: 0), packet(tag, 5, second: .max),
                         packet(tag, 6, fraction: 32768), packet(tag, 7, fraction: 32767) { $0[20] = 128 }]
            let w = replay(cases)
            let times = tag == 5 ? w.buffered5 : w.buffered9
            precondition(times.earlier == 1 && times.sameSecond == 1 && times.later == 1 && times.invalid == 4)
            precondition(times.uniqueScreened == (tag == 5 ? 1 : 3) && times.repeatedKeys == 0)
            precondition(w.storedOptics.r22 == 7 && w.opticalPackets == 0 && w.opticalWindows == 0)
            let flat = packet(tag, 2) { $0[35] = 0 }
            let partial = packet(tag, 3) { $0[36] = 128; $0[35] = 0 }
            let rail = packet(tag, 4) { $0[31] = 254; $0[32] = 255; $0[33] = 7 }
            for invalid in [flat, partial, rail] {
                let single = replay([invalid])
                precondition(single.buffered5.uniqueScreened + single.buffered9.uniqueScreened == 0)
            }
            let rivals = replay([a,flat,partial])
            let competing = tag == 5 ? rivals.buffered5 : rivals.buffered9
            precondition(competing.total == 3 && competing.repeatedKeys == 1 && competing.uniqueScreened == 0)
            var split = SensorReview.Window()
            split.append(receipt(a,1))
            split.append(receipt(a,2,route:4))
            split.append(receipt(a,1,recording:2))
            split.finish()
            let separate = tag == 5 ? split.buffered5 : split.buffered9
            precondition(separate.uniqueScreened == 3 && separate.repeatedKeys == 0)
        }
        let stale = packet(5, 1) { $0[91] = 255 }
        precondition(replay([stale]).buffered5.uniqueScreened == 1)
        precondition(replay([packet(5, 1) { $0[10] = 0 }]).buffered5.uniqueScreened == 0)
        let a = packet(5, 1)
        let frames = [a,a,packet(9, 2),packet(5, 3, fraction: 8),packet(5, 4),packet(5, 4, second: 3)]
        for (i, data) in frames.enumerated() { try await database.insert(receipt(data,Int64(5000+i))) }
        func window(_ count: Int) async throws -> SensorReview.Window {
            try await database.sensorWindow(in: DateInterval(start: Date(timeIntervalSince1970: 5000), duration: Double(count)))
        }
        let unique = try await window(4)
        precondition(unique.repeatsByInput[.optical] == 1 && unique.buffered5.uniqueScreened == 2)
        precondition(unique.buffered9.uniqueScreened == 1 && unique.buffered5.repeatedKeys == 0)
        let repeated = try await window(5)
        precondition(repeated.buffered5.repeatedKeys == 1 && repeated.buffered5.uniqueScreened == 1)
        let conflict = try await window(6)
        precondition(conflict.conflictsByInput[.optical] == 2 && conflict.buffered5.uniqueScreened == 1)
        precondition(conflict.buffered5.repeatedKeys == 1 && conflict.buffered9.uniqueScreened == 1)
    }

    static func checkCompactClocks(_ database: LiveDatabase) async throws {
        func packet(_ i: UInt8, _ second: UInt8, _ fraction: UInt16, _ burst: UInt16, partial: Bool = false) -> Data {
            var bytes = Data(repeating: 0, count: 88)
            bytes.replaceSubrange(0..<16, with: [170,1,80,0,1,0,53,65,47,26,0,i,0,0,0,second])
            bytes[19] = UInt8(truncatingIfNeeded: fraction)
            bytes[20] = UInt8(fraction >> 8)
            bytes[21] = UInt8(truncatingIfNeeded: burst)
            bytes[22] = UInt8(burst >> 8)
            if partial { bytes[28] = 128 }
            let crc = bytes[8..<84].withUnsafeBytes { crc32(0, $0.baseAddress, 76) }
            for j in 0..<4 { bytes[84+j] = UInt8(truncatingIfNeeded: crc >> (8*j)) }
            return bytes
        }
        let a = packet(1,40,32752,.max), b = packet(2,41,0,0)
        let frames = [a,a,b,packet(3,42,0,0),packet(4,43,0,3),packet(5,44,32768,4),
                      packet(6,45,0,5,partial:true),packet(7,46,0,6)]
        for (i, data) in frames.enumerated() { try await database.insert(receipt(data,Int64(5100+i))) }
        let saved = try await database.sensorWindow(in: DateInterval(start: Date(timeIntervalSince1970: 5100), duration: 8))
        let t = saved.compactTiming
        precondition(saved.storedOptics.r26 == 7 && saved.repeatsByInput[.optical] == 1)
        precondition(t.projected == 5 && t.invalid == 1 && t.partial == 1 && t.collisions == 1)
        precondition(t.same == 1 && t.advanced == 1 && t.other == 1)
        var boundary = SensorReview.Window()
        boundary.append(receipt(packet(1,40,32751,.max), 1))
        boundary.append(receipt(b,2))
        precondition(boundary.compactTiming.collisions == 0 && boundary.compactTiming.advanced == 1)
        for other in [receipt(b, 2, route: 4), receipt(b, 2, recording: 2), receipt(b, 3)] {
            var split = SensorReview.Window()
            split.append(receipt(a,1))
            split.append(other)
            precondition(split.compactTiming.collisions == 0 && split.compactTiming.advanced == 0)
        }
    }

    static func checkCompactPairs(_ database: LiveDatabase) async throws {
        func updated(_ frame: Data, _ edit: (inout Data) -> Void) -> Data {
            var bytes = frame
            edit(&bytes)
            let tail = bytes.count - 4
            let crc = bytes[8..<tail].withUnsafeBytes { crc32(0, $0.baseAddress, UInt32(tail - 8)) }
            for j in 0..<4 { bytes[tail+j] = UInt8(truncatingIfNeeded: crc >> (8*j)) }
            return bytes
        }
        let compact = updated(Data(repeating: 0, count: 88)) {
            $0.replaceSubrange(0..<16, with: [170,1,80,0,1,0,53,65,47,26,0,3,0,0,0,51])
            $0[19] = 37
            $0.replaceSubrange(75..<83, with: [0,0,0,63,96,3,65,14])
        }
        let summary = updated(Data(repeating: 0, count: 124)) {
            $0.replaceSubrange(0..<16, with: [170,1,116,0,1,0,63,177,47,18,0,3,0,0,0,51])
            $0.replaceSubrange(41..<45, with: [0,0,0,63])
            $0.replaceSubrange(75..<77, with: [96,3])
            $0[81] = 225
            $0[82] = 98
        }
        func replay(_ rows: [SensorReceipt]) -> SensorReview.Window {
            var window = SensorReview.Window()
            for row in rows { window.append(row) }
            window.finish()
            return window
        }
        func frames(_ frames: [Data]) -> SensorReview.Window {
            replay(frames.enumerated().map { receipt($1, Int64($0+1)) })
        }
        let valid = frames([historyStart, summary, compact, historyEnd]).compactMatches
        precondition(valid.pairs == 1 && valid.motion == 1 && valid.status == 1 && valid.flags == 1)
        let reverse = frames([compact, summary]).compactMatches
        precondition(reverse.pairs == 1 && reverse.motion == 1 && reverse.status == 1 && reverse.flags == 1)
        for field in [75,79,81] {
            let mismatch = updated(compact) { $0[field] ^= 1 }
            let counts = frames([summary, mismatch]).compactMatches
            precondition(counts.pairs == 1 && counts.motion == (field == 75 ? 0 : 1) &&
                         counts.status == (field == 79 ? 0 : 1) && counts.flags == (field == 81 ? 0 : 1))
        }
        for wrong in [updated(compact) { $0[11] += 1 }, updated(compact) { $0[15] += 1 },
                      updated(compact) { $0[28] = 128 }, updated(compact) { $0[20] = 128 }] {
            precondition(frames([summary, wrong]).compactMatches.pairs == 0)
        }
        for invalid in [updated(summary) { $0[20] = 128 }, updated(summary) { $0[44] = 127 }] {
            precondition(frames([compact, invalid]).compactMatches.pairs == 0)
        }
        for marker in [historyStart, historyEnd] {
            precondition(frames([summary, marker, compact]).compactMatches.pairs == 0)
        }
        for other in [receipt(compact, 2, route: 4), receipt(compact, 2, recording: 2), receipt(compact, 3)] {
            precondition(replay([receipt(summary, 1), other]).compactMatches.pairs == 0)
        }
        let condition = Data([170,1,28,0,1,0,35,209,48,1,29,0,51,0,0,0,0,0,11,0,1,0,1,0,244,1,17,3,3,2,255,0,114,172,151,92])
        let sameRoute = replay([receipt(summary, 1), receipt(condition, 2), receipt(compact, 3)])
        precondition(sameRoute.power.counts[29] == 1 && sameRoute.compactMatches.pairs == 1)
        let changedRoute = replay([receipt(summary, 1), receipt(condition, 2, route: 4), receipt(compact, 3)])
        precondition(changedRoute.power.counts[29] == 1 && changedRoute.compactMatches.pairs == 0)
        for (i, records) in [
            [summary, compact, compact],
            [summary, compact, updated(compact) { $0[79] ^= 1 }],
            [compact, summary, updated(summary) { $0[75] ^= 1 }]
        ].enumerated() {
            let start = 5300 + 10 * i
            for (j, data) in records.enumerated() { try await database.insert(receipt(data, Int64(start+j))) }
            let clips = try await database.sensorWindow(in: DateInterval(start: Date(timeIntervalSince1970: Double(start)), duration: 3))
            precondition(clips.compactMatches.pairs == (i == 0 ? 1 : 0))
            if i == 0 { precondition(clips.repeatsByInput[.optical] == 1) }
            else { precondition(clips.conflictsByInput[i == 1 ? .optical : .summary] == 2) }
        }
    }

    static func checkPulseMatches(_ database: LiveDatabase, template: Data) async throws {
        func packet(stored: Bool, second: UInt32 = 51, fraction: UInt16 = 0x123, index: UInt8 = 3,
                    rate: UInt8 = 70, words: [UInt16] = [900, 1100], wear: UInt8 = 1) -> Data {
            var bytes = stored ? template : Data(repeating: 0, count: 32)
            if stored {
                bytes[11] = index
            } else {
                bytes.replaceSubrange(0..<10, with: [170,1,24,0,1,0,34,225,40,2])
                bytes[26] = wear
            }
            let rateOffset = stored ? 22 : 16
            let fractionOffset = stored ? 19 : 14
            let secondsOffset = stored ? 15 : 10
            for index in 0..<4 {
                bytes[secondsOffset + index] = UInt8(truncatingIfNeeded: second >> (8 * index))
            }
            bytes[fractionOffset] = UInt8(truncatingIfNeeded: fraction)
            bytes[fractionOffset+1] = UInt8(fraction >> 8)
            bytes[rateOffset] = rate
            bytes[rateOffset+1] = UInt8(words.count)
            for (i, word) in words.enumerated() {
                bytes[rateOffset+2+2*i] = UInt8(truncatingIfNeeded: word)
                bytes[rateOffset+3+2*i] = UInt8(word >> 8)
            }
            let end = bytes.count - 4
            let checksum = bytes[8..<end].withUnsafeBytes { crc32(0, $0.baseAddress, uInt(end - 8)) }
            for i in 0..<4 { bytes[end+i] = UInt8(truncatingIfNeeded: checksum >> (8*i)) }
            return bytes
        }
        func replay(_ rows: [SensorReceipt]) -> SensorReview.Window {
            var window = SensorReview.Window()
            for row in rows { window.append(row) }
            window.finish()
            return window
        }
        func frames(_ data: [Data]) -> SensorReview.Window {
            replay(data.enumerated().map { receipt($1, Int64($0+1)) })
        }

        let live = packet(stored: false)
        let stored = packet(stored: true)
        for order in [[live, stored], [stored, live]] {
            let w = frames(order)
            let matched = w.pulseMatches
            precondition(matched.pairs == 1 && matched.rateMatches == 1 && matched.countMatches == 1)
            precondition(matched.withWords == 1 && matched.wordMatches == 1 && matched.ambiguous == 0)
            precondition(matched.liveOnly == 0 && matched.storedOnly == 0 && matched.phaseOnlySeconds == 0)
            precondition(w.livePulse.compared == 1 && w.storedPulse.compared == 1)
            precondition(w.livePulse.nonzeroFields == 2 && w.storedPulse.nonzeroFields == 2)
        }

        let differences = frames([
            live, packet(stored: true, rate: 71),
            packet(stored: false, second: 52), packet(stored: true, second: 52, words: [1100, 900]),
            packet(stored: false, second: 53), packet(stored: true, second: 53, words: [900]),
            packet(stored: false, second: 54, rate: 0, words: []),
            packet(stored: true, second: 54, rate: 0, words: []),
            packet(stored: false, second: 55, words: [900, 0]),
            packet(stored: true, second: 55, words: [900, 0])
        ]).pulseMatches
        precondition(differences.pairs == 5 && differences.rateMatches == 4 && differences.countMatches == 4)
        precondition(differences.withWords == 4 && differences.wordMatches == 2 && differences.ambiguous == 0)

        let next = packet(stored: false, second: 52, fraction: 0x123 + 8192, words: [1024])
        let end = packet(stored: false, second: 53, words: [976])
        let clock = frames([live, next, end]).liveClock
        precondition(clock.longestReports == 3 && clock.units == 2000 && clock.duration == 2)
        let short = frames([live, next]).liveClock
        precondition(short.duration == 1.25 && short.units == 1024)
        for other in [receipt(next, 2, recording: 2), receipt(next, 2, route: 4),
                      receipt(next, 2, firmware: "50.41.1.0"), receipt(next, 3), receipt(end, 2),
                      receipt(packet(stored: false, second: 52), 2),
                      receipt(packet(stored: false, second: 52, words: [0]), 2)] {
            precondition(replay([receipt(live, 1), other]).liveClock.longestReports == 1)
        }
        precondition(frames([live, stored, next]).liveClock.longestReports == 1)

        let unsupported = replay([receipt(live, 1), receipt(stored, 2, firmware: "50.41.1.0")])
        precondition(unsupported.pulseMatches.liveOnly == 1 && unsupported.pulseMatches.storedOnly == 0)
        precondition(unsupported.invalid == 1 && unsupported.pulseMatches.pairs == 0)
        let shifted = packet(stored: true, fraction: 0x124)
        for (other, phaseOnlySeconds) in [(receipt(stored, 2, recording: 2), 0),
                                         (receipt(stored, 2, route: 4), 0),
                                         (receipt(packet(stored: true, second: 52), 2), 0),
                                         (receipt(shifted, 2), 1)] {
            let unmatched = replay([receipt(live, 1), other]).pulseMatches
            precondition(unmatched.pairs == 0 && unmatched.liveOnly == 1 && unmatched.storedOnly == 1)
            precondition(unmatched.phaseOnlySeconds == phaseOnlySeconds)
        }
        let shiftedWithRepeats = frames([live, live, shifted, shifted,
                                         packet(stored: false, fraction: 0x125),
                                         packet(stored: true, fraction: 0x126)]).pulseMatches
        precondition(shiftedWithRepeats.pairs == 0 && shiftedWithRepeats.ambiguous == 0)
        precondition(shiftedWithRepeats.liveOnly == 2 && shiftedWithRepeats.storedOnly == 2)
        precondition(shiftedWithRepeats.phaseOnlySeconds == 1)
        let separated = replay([receipt(live, 1), receipt(shifted, 2),
                                receipt(live, 3, route: 4), receipt(shifted, 4, route: 4),
                                receipt(live, 5, recording: 2), receipt(shifted, 6, recording: 2)]).pulseMatches
        precondition(separated.liveOnly == 3 && separated.storedOnly == 3 && separated.phaseOnlySeconds == 3)
        precondition(frames([packet(stored: false, fraction: 32768), packet(stored: true, fraction: 32768)])
            .pulseMatches.pairs == 0)
        precondition(replay([receipt(live, 1), receipt(stored, 3)]).pulseMatches.pairs == 1)
        let unrelated = packet(stored: false, fraction: 0x125)
        let sharedSecond = frames([live, stored, unrelated, shifted]).pulseMatches
        precondition(sharedSecond.pairs == 1 && sharedSecond.liveOnly == 1 && sharedSecond.storedOnly == 1)
        precondition(sharedSecond.phaseOnlySeconds == 0)
        for repeatPacket in [live, packet(stored: true, index: 4)] {
            let late = frames([live, stored, unrelated, shifted, repeatPacket]).pulseMatches
            precondition(late.pairs == 0 && late.ambiguous == 1)
            precondition(late.liveOnly == 1 && late.storedOnly == 1 && late.phaseOnlySeconds == 0)
        }

        // Keep these receipts outside the other replay windows.
        for (i, retry) in [stored, packet(stored: true, rate: 71)].enumerated() {
            let start = 6000 + 10 * i
            for (j, data) in [stored, live, retry].enumerated() {
                try await database.insert(receipt(data, Int64(start+j)))
            }
            let interval = DateInterval(start: Date(timeIntervalSince1970: Double(start)), duration: 3)
            let w = try await database.sensorWindow(in: interval)
            precondition(w.livePulse.compared == 1 && w.pulseMatches.pairs == (i == 0 ? 1 : 0))
            precondition(w.pulseMatches.ambiguous == i && w.storedPulse.compared == (i == 0 ? 1 : 0))
            precondition(w.pulseMatches.liveOnly == 0 && w.pulseMatches.storedOnly == 0 && w.pulseMatches.phaseOnlySeconds == 0)
            if i == 0 { precondition(w.repeatsByInput[.summary] == 1) }
            else { precondition(w.conflictsByInput[.summary] == 2) }
        }

        let matchingRR = Data([132, 3, 76, 4])
        let noRR = Data()
        func neighbors(_ scenario: Int, before: (Double, Data), after: (Int64, Double, Data, Bool)?,
                       compact: [(Double, Data)], bounds: Range<Double> = 0..<2,
                       anchorWall: Double? = nil) async throws -> SensorReview.Window {
            let recording = Int64(2600 + scenario)
            let origin = Date(timeIntervalSince1970: 25_000 + Double(scenario) * 10)
            try await database.insert(PhoneReceipt(recording: recording, id: 1,
                received: origin.addingTimeInterval(anchorWall ?? before.0), elapsed: before.0,
                bpm: 70, startsSegment: false, rrBytes: before.1))
            if let (ordinal, elapsed, bytes, interrupted) = after {
                try await database.insert(PhoneReceipt(recording: recording, id: ordinal,
                    received: origin.addingTimeInterval(elapsed), elapsed: elapsed,
                    bpm: 70, startsSegment: interrupted, rrBytes: bytes))
            }
            for (index, report) in compact.enumerated() {
                try await database.insert(SensorReceipt(recording: recording, id: Int64(index + 1), anchor: 1,
                    received: origin.addingTimeInterval(report.0), elapsed: report.0,
                    route: 5, revision: revision, frame: report.1))
            }
            return try await database.sensorWindow(in: DateInterval(
                start: origin.addingTimeInterval(bounds.lowerBound), duration: bounds.upperBound - bounds.lowerBound))
        }

        let following = try await neighbors(0, before: (0, noRR), after: (2, 1.25, matchingRR, false),
                                            compact: [(0.75, live)]).pulseNeighbors
        precondition(following.after == 1 && following.before == 0 && following.rateMatches == 1)
        precondition(following.compared == 1 && following.wordMatches == 1 && following.unmatched == 0)

        let mismatch = packet(stored: false, rate: 71, words: [1100, 900])
        let preceding = try await neighbors(1, before: (0, matchingRR), after: nil,
                                            compact: [(0.5, mismatch)]).pulseNeighbors
        precondition(preceding.before == 1 && preceding.after == 0 && preceding.rateMatches == 0)
        precondition(preceding.compared == 1 && preceding.wordMatches == 0)

        let tie = try await neighbors(2, before: (0, matchingRR), after: (2, 0.75, matchingRR, false),
                                      compact: [(0.5, live)]).pulseNeighbors
        precondition(tie.ambiguous == 1 && tie.before == 0 && tie.after == 0 && tie.compared == 0)

        let secondReport = packet(stored: false, second: 52)
        let shared = try await neighbors(3, before: (0, noRR), after: (2, 1.25, matchingRR, false),
                                         compact: [(0.75, live), (1, secondReport)]).pulseNeighbors
        precondition(shared.ambiguous == 2 && shared.before == 0 && shared.after == 0 && shared.compared == 0)

        let edge = try await neighbors(4, before: (0, matchingRR), after: (2, 1, matchingRR, false),
                                       compact: [(0.5, live)], bounds: 0..<1).pulseNeighbors
        precondition(edge.before == 1 && edge.after == 0 && edge.ambiguous == 0)

        let clipped = try await neighbors(5, before: (0, matchingRR), after: nil,
                                          compact: [(0.5, live)], bounds: 0.25..<1).pulseNeighbors
        precondition(clipped.unmatched == 1 && clipped.before == 0 && clipped.after == 0)

        for (index, next) in [(2, 1.25, matchingRR, true), (3, 1.25, matchingRR, false),
                              (2, 1.25, Data([0, 0]), false), (2, 1.251, matchingRR, false)].enumerated() {
            let absent = try await neighbors(6 + index, before: (0, matchingRR),
                                             after: (Int64(next.0), next.1, next.2, next.3),
                                             compact: [(0.75, live)]).pulseNeighbors
            precondition(absent.unmatched == 1 && absent.before == 0 && absent.after == 0)
        }

        let clockConflict = try await neighbors(10, before: (0, matchingRR), after: nil,
                                                compact: [(0.5, live)], anchorWall: 0.75).pulseNeighbors
        precondition(clockConflict.unmatched == 1 && clockConflict.before == 0 && clockConflict.after == 0)

        let empty = packet(stored: false, words: [])
        let neither = try await neighbors(11, before: (0, noRR), after: nil,
                                          compact: [(0.5, empty)]).pulseNeighbors
        precondition(neither.before == 1 && neither.bothEmpty == 1 && neither.compared == 0)
        let one = try await neighbors(12, before: (0, matchingRR), after: nil,
                                      compact: [(0.5, empty)]).pulseNeighbors
        precondition(one.before == 1 && one.oneEmpty == 1 && one.compared == 0)

        let duplicate = try await neighbors(13, before: (0, matchingRR), after: (2, 1.25, matchingRR, false),
                                            compact: [(0.25, live), (1, live)]).pulseNeighbors
        precondition(duplicate.ambiguous == 2 && duplicate.before == 0 && duplicate.after == 0)

        let removed = packet(stored: false, wear: 0)
        for (index, pair) in [[live, removed], [removed, live]].enumerated() {
            let corrected = try await neighbors(15 + index, before: (0, matchingRR), after: (2, 1.25, matchingRR, false),
                                                compact: [(0.25, pair[0]), (1, pair[1])]).pulseNeighbors
            precondition(corrected.ambiguous == 1 && corrected.before == 0 && corrected.after == 0)
        }

        let zeroWord = packet(stored: false, words: [0])
        let invalid = try await neighbors(14, before: (0, matchingRR), after: nil,
                                          compact: [(0.5, zeroWord)]).pulseNeighbors
        precondition(invalid.unmatched == 1 && invalid.before == 0 && invalid.oneEmpty == 0)

        try await checkBeatClocks(database) { second, word in
            packet(stored: false, second: second, rate: 60, words: [word])
        }
        try await checkFiveMinutePulse(database) { second, rate, wear in
            packet(stored: false, second: second, rate: rate, words: [], wear: wear)
        }
    }

    static func checkBeatClocks(_ database: LiveDatabase, packet: (UInt32, UInt16) -> Data) async throws {
        enum Case: CaseIterable {
            case aligned, missing, changedRoute, wrongWords, duplicate, drift, restart
            case boundary, lateGap, tie, sharedGap, sharedDuplicate
        }
        for (index, scenario) in Case.allCases.enumerated() {
            let recording = Int64(50000 + index)
            let date = Date(timeIntervalSince1970: 8_000_000 + Double(index * 200))
            let period = DateInterval(start: date, duration: 130)
            for i in 0...120 {
                let id = Int64(i + 1)
                let shift: Double = switch scenario {
                case .drift, .lateGap: Double(max(0, 30 - abs(i - 30))) * 0.05
                case .boundary: Double(max(0, 16 - abs(i - 30))) / 16
                default: 0
                }
                let t = Double(i) + shift
                let word = UInt16(1000 + i % 2)
                try await database.insert(PhoneReceipt(recording: recording, id: id,
                    received: date.addingTimeInterval(t), elapsed: t, bpm: 60, startsSegment: false,
                    rrBytes: Data([UInt8(truncatingIfNeeded: word), UInt8(word >> 8)]), contactConfirmed: true))
                let gap = scenario == .missing ? 30 : scenario == .lateGap ? 50 : scenario == .sharedGap ? 60 : 121
                if i == gap { continue }
                let arrival = t + (scenario == .tie && i == 120 ? 0.5 : 0.1)
                try await database.insert(SensorReceipt(recording: recording,
                    id: i > gap ? id - 1 : id, anchor: id,
                    received: date.addingTimeInterval(arrival), elapsed: arrival,
                    route: scenario == .changedRoute && i == 30 ? 4 : 5,
                    revision: scenario == .restart && i == 30 ? "other" : revision,
                    frame: packet(UInt32(500 + i), scenario == .wrongWords && i == 30 ? 900 : word)))
            }
            if scenario == .tie {
                try await database.insert(PhoneReceipt(recording: recording, id: 122,
                    received: date.addingTimeInterval(121), elapsed: 121, bpm: 60, startsSegment: false,
                    rrBytes: Data([233, 3]), contactConfirmed: true))
            }
            if scenario == .duplicate || scenario == .sharedDuplicate {
                try await database.insert(SensorReceipt(recording: recording, id: 122, anchor: 121,
                    received: date.addingTimeInterval(123), elapsed: 123, route: 5, revision: revision,
                    frame: packet(scenario == .duplicate ? 530 : 560, 1000)))
            }
            let coverage = try await database.overnightCoverage(in: period)!
            precondition(coverage.beatSpans == [.init(recording: recording, first: 1, last: 61),
                                                .init(recording: recording, first: 61, last: 121)])
            let result = try await database.sensorWindow(in: period, checking: coverage.beatSpans).pulseNeighbors.clocks
            let expected: SensorReview.PulseNeighbors.ClockReview = switch scenario {
            case .aligned, .boundary: .init(total: 2, matched: 2)
            case .sharedGap: .init(total: 2)
            case .sharedDuplicate: .init(total: 2, ambiguous: 2)
            case .tie, .duplicate: .init(total: 2, matched: 1, ambiguous: 1)
            case .drift: .init(total: 2, matched: 1, drift: 1)
            case .wrongWords: .init(total: 2, matched: 1, different: 1)
            case .missing, .changedRoute, .restart, .lateGap: .init(total: 2, matched: 1)
            }
            precondition(result == expected, "\(scenario): \(result)")
            let foreign = try await database.sensorWindow(in: period, checking: [
                .init(recording: recording + 1, first: 1, last: 61)])
            precondition(foreign.pulseNeighbors.clocks.incomplete == 1)
        }
    }

    static func checkFiveMinutePulse(_ database: LiveDatabase, packet: (UInt32, UInt8, UInt8) -> Data) async throws {
        enum Fault: CaseIterable {
            case missingSecond, duplicateTick, clockGap, offBody, invalidLowRate, invalidHighRate
            case rateMismatch, interrupted, changedRoute, drift, wallJump, transition
        }
        let origin = Date(timeIntervalSince1970: 1_500_000)
        let interval = DateInterval(start: origin, duration: 305)
        let recording: Int64 = 2630
        let changed = 150
        func rate(_ index: Int, fault: Fault?) -> UInt8 {
            if index == changed {
                if fault == .invalidLowRate { return 29 }
                if fault == .invalidHighRate { return 221 }
            }
            return switch index {
            case 0: 30
            case 299: 220
            case 300: 200
            default: 70
            }
        }
        func heart(_ index: Int, contact: Bool, fault: Fault?) -> PhoneReceipt {
            let elapsed = Double(index + (fault == .clockGap && index > changed ? 3 : 0)) * (fault == .drift ? 0.98 : 1)
            let bpm = fault == .rateMismatch && index == changed + 1 ? 71 : Int(rate(index - 1, fault: fault))
            return PhoneReceipt(recording: recording, id: Int64(index + 1),
                                received: origin.addingTimeInterval(elapsed - (fault == .wallJump && index > changed ? 1 : 0)), elapsed: elapsed, bpm: bpm,
                                startsSegment: fault == .interrupted && index == changed + 1,
                                rrBytes: Data(), contactConfirmed: contact)
        }
        func compact(_ index: Int, fault: Fault?) -> SensorReceipt {
            var second = 1000 + index
            if fault == .missingSecond && index >= changed { second += 1 }
            if fault == .duplicateTick && index == changed { second -= 1 }
            let elapsed = Double(index + (fault == .clockGap && index >= changed ? 3 : 0)) * (fault == .drift ? 0.98 : 1) + 0.75
            let wear: UInt8 = fault == .offBody && index == changed ? 0 : 1
            return SensorReceipt(recording: recording, id: Int64(index + (fault == .transition && index >= changed ? 2 : 1)), anchor: Int64(index + 1),
                                 received: origin.addingTimeInterval(elapsed - (fault == .wallJump && index >= changed ? 1 : 0)), elapsed: elapsed,
                                 route: fault == .changedRoute && index == changed ? 4 : 5, revision: revision,
                                 frame: packet(UInt32(second), rate(index, fault: fault), wear))
        }
        func neighbor(_ row: PhoneReceipt) -> HeartReceipt {
            HeartReceipt(id: row.id, received: row.received, bpm: row.bpm, startsSegment: row.startsSegment,
                         elapsed: row.elapsed, contactConfirmed: row.contactConfirmed, intervalBytes: row.rrBytes)
        }
        func measure(_ count: Int, contact: Bool, fault: Fault? = nil) -> SensorReview.PulseNeighbors {
            var window = SensorReview.Window()
            for index in 0..<count {
                if fault == .transition && index == changed {
                    window.append(SensorReceipt(recording: recording, id: Int64(index + 1), anchor: Int64(index + 1),
                        received: origin.addingTimeInterval(Double(index)), elapsed: Double(index),
                        route: 5, revision: revision, frame: transitionFrame), interval: interval)
                }
                window.append(compact(index, fault: fault),
                              heart: neighbor(heart(index, contact: contact, fault: fault)),
                              following: neighbor(heart(index + 1, contact: contact, fault: fault)), interval: interval)
            }
            window.finish()
            return window.pulseNeighbors
        }
        let expected = Double(21_110) / 300
        for index in 0...301 {
            try await database.insert(heart(index, contact: true, fault: nil))
        }
        for index in 0...300 {
            try await database.insert(compact(index, fault: nil))
        }
        let saved = try await database.sensorWindow(in: interval).pulseNeighbors
        precondition(saved.bothEmpty == 301 && saved.fiveMinuteCount == 1)
        precondition(saved.latestFiveMinute?.meanBPM == expected && saved.latestFiveMinute?.confirmedSeconds == 300)

        let unknown = measure(300, contact: false)
        precondition(unknown.fiveMinuteCount == 1 && unknown.latestFiveMinute?.meanBPM == expected)
        precondition(unknown.latestFiveMinute?.confirmedSeconds == 0)
        precondition(measure(299, contact: true).latestFiveMinute == nil)
        for fault in Fault.allCases {
            let result = measure(300, contact: true, fault: fault)
            precondition(result.fiveMinuteCount == 0 && result.latestFiveMinute == nil, "\(fault)")
        }
    }

    static func checkAdditional(_ database: LiveDatabase) async throws {
        var review = SensorReview()
        var summary = Data(repeating: 0, count: 124)
        summary.replaceSubrange(0..<16, with: [170, 1, 116, 0, 1, 0, 63, 177, 47, 18, 0, 3, 0, 0, 0, 51])
        summary[22] = 70
        summary[57] = 15
        summary[73] = 228
        summary[74] = 12
        summary[81] = 32
        summary[82] = 98
        summary.replaceSubrange(120..<124, with: [78, 34, 108, 225])

        try await database.insert(receipt(summary, 3))
        try await checkWindow(database, template: summary)
        try await checkPulseMatches(database, template: summary)
        let page = try await database.sensorReplay(in: 1, after: 2, limit: 1)
        guard case let .summary(row) = page.first?.additional?.detail else { preconditionFailure() }
        precondition(row.thermalHypothesis.skin == 33 && row.maverickIMUCounter == 15)
        precondition(!row.maverickStatesAgree && row.maverickMotionState == .wake && row.maverickOxygenCandidate == nil)
        var matched = Array(summary)
        matched[35] = 0x40
        matched[82] = 96
        matched[108] = 128
        matched[113...116] = [255,255,255,255]
        guard let copy = StoredSummary(matched[...]) else { preconditionFailure() }
        precondition(copy.maverickStatesAgree && copy.maverickOxygenCandidate == 96)
        precondition(copy.raw108 == 128 && copy.signal108 == nil && copy.raw113 == .max && copy.quality113 == nil)
        precondition(row.maverickState == .sleep && row.code82 == 98 && page.first?.pulseSeconds == nil)
        var raw = Data(repeating: 0, count: 1584)
        raw.replaceSubrange(0..<16, with: [170, 1, 40, 6, 1, 0, 205, 224, 43, 16, 0, 3, 0, 0, 0, 51])
        raw[32] = 1
        raw[34] = 255
        raw[35] = 255
        raw[36] = 255
        raw.replaceSubrange(1580..<1584, with: [165, 197, 15, 80])

        review.append(receipt(raw, 1))
        guard case let .electrical(samples, status) = review.additional?.detail else { preconditionFailure() }
        precondition(samples == [-1] && status.sampleFlags == [252] && review.additional?.transport == .live)
        var filtered = Data(repeating: 0, count: 240)
        filtered.replaceSubrange(0..<16, with: [170, 1, 232, 0, 1, 0, 17, 225, 47, 17, 0, 3, 0, 0, 0, 51])
        filtered[32] = 1
        filtered[34] = 2
        filtered[26] = 4
        filtered.replaceSubrange(236..<240, with: [199, 99, 155, 170])

        try await checkElectricalContinuity(raw: raw, filtered: filtered, database: database)
        var electrical = SensorReview.Window()
        electrical.append(receipt(raw, 1))
        electrical.append(receipt(filtered, 2))
        precondition(electrical.liveECG.raw == 1 && electrical.storedECG.raw == 0)
        precondition(electrical.liveECG.filtered == 0 && electrical.storedECG.filtered == 1)
        precondition(electrical.liveECG.flagged == 1 && electrical.storedECG.withReasons == 1)
        var lead = raw
        lead[1534] = 1
        lead[1535] = 255
        lead[1536] = 255
        lead[1558] = 128
        let leadCRC = lead[8..<1580].withUnsafeBytes { crc32(0, $0.baseAddress, 1572) }
        for j in 0..<4 { lead[1580+j] = UInt8(truncatingIfNeeded: leadCRC >> (8*j)) }
        electrical.append(receipt(lead, 3))
        precondition(electrical.liveECG.leadPairs == 1 && electrical.storedECG.leadPairs == 0)
        var detail = SensorReview()
        detail.append(receipt(lead, 1))
        guard case .electrical(_, let diagnostic) = detail.additional?.detail else { preconditionFailure() }
        precondition(diagnostic.maverickLeadIQ == [SIMD2<Int16>(-1, -32768)])
        var flagged = filtered
        flagged[22] = 10
        flagged[26] = 0x83
        let flagCRC = flagged[8..<236].withUnsafeBytes { crc32(0, $0.baseAddress, 228) }
        for j in 0..<4 { flagged[236+j] = UInt8(truncatingIfNeeded: flagCRC >> (8*j)) }
        electrical.append(receipt(flagged, 4))
        precondition(electrical.storedECG.reports == 2 && electrical.storedECG.leadsOn == 1)
        precondition(electrical.storedECG.running == 1 && electrical.storedECG.unknownReasons == 1)
        precondition(electrical.liveECG.reports == 0)
        review.append(receipt(filtered, 2))
        guard case let .electrical(values, flags) = review.additional?.detail else { preconditionFailure() }
        precondition(values == [2] && flags.r17?.unreadableReason == 4 && review.additional?.transport == .stored)
        var paired = Data(repeating: 0, count: 188)
        paired.replaceSubrange(0..<16, with: [170, 1, 180, 0, 1, 0, 3, 177, 47, 22, 0, 3, 0, 0, 0, 51])
        paired[21] = 3
        paired[73] = 1
        paired.replaceSubrange(184..<188, with: [122, 152, 162, 0])

        review.append(receipt(paired, 3))
        guard case let .research(record) = review.additional?.detail else { preconditionFailure() }
        precondition(record.optical.map { $0.prefix.count } == [24, 24])
        precondition(record.motionSummary == 0 && record.axesSummary == .zero)
        var summaryBytes = Array(paired)
        summaryBytes[131...134] = [0, 0, 128, 63]
        summaryBytes[135...138] = [0, 0, 0, 192]
        let decoded = ResearchRecord(summaryBytes[...])
        precondition(decoded?.motionSummary == 1 && decoded?.axesSummary?.x == -2)
        func research(_ subtype: UInt8) -> ResearchRecord {
            var bytes = paired
            bytes[21] = subtype
            bytes[23] = 12
            bytes[25] = 2
            bytes[27] = 7
            bytes[29] = 9
            bytes[141] = 3
            if subtype == 6 {
                bytes[26] = 0
                bytes[27] = 128
                bytes[76] = 255
                bytes[77] = 127
            }
            bytes[176] = 5
            bytes[180] = 8
            let crc = bytes[8..<184].withUnsafeBytes { crc32(0, $0.baseAddress, 176) }
            for j in 0..<4 { bytes[184+j] = UInt8(truncatingIfNeeded: crc >> (8*j)) }
            var fields = SensorReview.Window()
            fields.append(receipt(bytes, 3))
            precondition(fields.researchSteps == (subtype == 9 ? 0 : 1) && fields.researchCadence == (subtype == 6 ? 1 : 0))
            precondition(fields.stepPackets == 0 && fields.counterChange == nil)
            precondition(fields.storedOptics.r22 == (subtype == 6 ? 0 : 1))
            var isolated = SensorReview()
            isolated.append(receipt(bytes, 3))
            guard case let .research(row) = isolated.additional?.detail else { preconditionFailure() }
            let inputs = isolated.additional?.inputs
            switch subtype {
            case 4: precondition(inputs == [.optical, .steps])
            case 6:
                precondition(inputs == [.motion, .steps])
                precondition(fields.researchMotion == 1 && fields.researchVectors == 25 && fields.researchRails == 2)
                precondition(fields.storedMotion == 0 && fields.motionPackets == 0 && fields.motionWindows == 0)
                var duplicates = SensorReview.StoredReplay()
                let a = receipt(bytes, 1), b = receipt(bytes, 2)
                duplicates.inspect(a)
                duplicates.inspect(b)
                var once = SensorReview.Window()
                once.append(a, collisions: duplicates.collisions)
                once.append(b, collisions: duplicates.collisions)
                precondition(once.researchVectors == 25 && once.researchSteps == 1)
                precondition(once.repeatsByInput == [.motion: 1, .steps: 1])
            default: precondition(inputs == [.optical])
            }
            return row
        }
        let mixed = research(4)
        precondition(mixed.stepCount == 0 && mixed.cadence == nil && mixed.optical.count == 1)
        let activity = research(6)
        precondition(activity.stepCount == 12 && activity.cadence == 8 && activity.activity == 2)
        precondition(activity.signChanges == SIMD3(5, 0, 0) && activity.embeddedSeconds == nil)
        let timed = research(9)
        precondition(timed.embeddedSeconds == 131084 && timed.embeddedFraction == 7 && timed.embeddedIndexLow == 9)
        precondition(timed.source == 3 && timed.stepCount == nil && timed.activity == nil)
        var short = Data(repeating: 0, count: 88)
        short.replaceSubrange(0..<16, with: [170, 1, 80, 0, 1, 0, 53, 65, 47, 26, 0, 3, 0, 0, 0, 51])
        short[23] = 255
        short[24] = 255
        short[25] = 255
        short[26] = 255
        short[27] = 255
        short[28] = 127
        short.replaceSubrange(84..<88, with: [216, 89, 27, 70])

        review.append(receipt(short, 4))
        guard case let .compact(prefix, _, rails, motionCode) = review.additional?.detail else { preconditionFailure() }
        precondition(motionCode == 0)
        precondition(rails == 1 && prefix == [-1] && review.alignedPairs == 0 && review.unscreened == 4)
        var compressed = SensorReview.Window()
        compressed.append(receipt(paired, 3))
        compressed.append(receipt(short, 4))
        precondition(compressed.storedOptics.codes == 49 && compressed.storedOptics.packets == 2)
        precondition(compressed.storedOptics.incomplete == 1 && compressed.storedOptics.ambiguous == 1)
        precondition(compressed.opticalPackets == 0)
        var storedRaw = raw
        storedRaw[8] = 47
        let rawCRC = storedRaw[8..<1580].withUnsafeBytes { crc32(0, $0.baseAddress, 1572) }
        for j in 0..<4 { storedRaw[1580+j] = UInt8(truncatingIfNeeded: rawCRC >> (8*j)) }
        let batch = [raw,storedRaw,filtered,paired,short]
        for (i, data) in (batch + batch).enumerated() {
            try await database.insert(receipt(data, Int64(i+600)))
        }
        let start = Date(timeIntervalSince1970: 600)
        let same = try await database.sensorWindow(in: DateInterval(start: start, duration: 10))
        precondition(same.repeatsByInput == [.electrical:2, .optical:2] && same.conflictsByInput.isEmpty)
        precondition(same.storedECG.raw == 1 && same.storedECG.filtered == 1 && same.liveECG.raw == 2)
        precondition(same.storedOptics.codes == 49 && same.storedOptics.packets == 2)
        try await database.insert(receipt(flagged, 610))
        let mixedReplay = try await database.sensorWindow(in: DateInterval(start: start, duration: 11))
        precondition(mixedReplay.conflictsByInput == [.electrical:3] && mixedReplay.storedECG.filtered == 0)
        precondition(mixedReplay.storedECG.raw == 1 && mixedReplay.liveECG.raw == 2 && mixedReplay.storedOptics.codes == 49)
        short[28] = 0
        review.append(receipt(short, 5))
        precondition(review.additional == nil && review.rejected == 1)
        review.append(receipt(summary, 6, firmware: "50.41.1.0"))
        precondition(review.additional == nil && review.rejected == 2)
        precondition(SensorReview.PulseFields([900, 1100], rate: 60, eligible: true).candidateBPM == 60)
        for limit: UInt16 in [333, 500, 2400] {
            let fields = SensorReview.PulseFields([limit], rate: 60, eligible: true)
            precondition(fields.status == .boundary && fields.candidateBPM == nil)
        }
        precondition(SensorReview.PulseFields([400], rate: 60, eligible: true).candidateBPM == 150)
        precondition(SensorReview.PulseFields([600, 900], rate: 60, eligible: true).candidateBPM == 80)
        precondition(SensorReview.PulseFields([600, 901], rate: 60, eligible: true).status == .spread)
        var reports = SensorReview.PulseComparison()
        reports.add(.init([1000], rate: 0, eligible: true))
        reports.add(.init([1000], rate: 60, eligible: false))
        reports.add(.init([500], rate: 60, eligible: true))
        reports.add(.init([999, 0, 1001], rate: 60, eligible: true))
        precondition(reports.rejected == 2 && reports.atLimit == 1 && reports.incomplete == 1)
        precondition(reports.meanAbsoluteDifference == nil)
        for bad: [UInt16] in [[], [0, 900], [332], [2401], [500, 751]] {
            precondition(SensorReview.PulseFields(bad, rate: 60, eligible: true).candidateBPM == nil)
        }
    }

    static func checkStepHours(_ database: LiveDatabase) async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        func insert(_ recording: Int64, offset: Int, values: [UInt8], delay: Int = 0, drift: Bool = false) async throws {
            try await database.insert(PhoneReceipt(recording: recording, id: 1, received: day,
                elapsed: 0, bpm: 60, startsSegment: false, rrBytes: Data()))
            for (i, value) in values.enumerated() {
                var bytes = [UInt8](repeating: 0, count: 36)
                bytes[0..<11] = [170,1,28,0,1,0,35,209,41,1,UInt8(i + 1)]
                let second = UInt32(day.timeIntervalSince1970) + UInt32(offset + i)
                for j in 0..<4 { bytes[14+j] = UInt8(truncatingIfNeeded: second >> (8*j)) }
                if drift && i > 0 { bytes[19] = 64 }
                bytes[20] = value
                bytes[22] = 1
                let checksum = bytes[8..<32].withUnsafeBytes { crc32(0, $0.baseAddress, 24) }
                for j in 0..<4 { bytes[32+j] = UInt8(truncatingIfNeeded: checksum >> (8*j)) }
                let t = Double(offset + i + delay)
                try await database.insert(receipt(Data(bytes), Int64(i + 1), recording: recording,
                    elapsed: t, received: day.addingTimeInterval(t)))
            }
        }
        try await insert(1, offset: 3599, values: [4, 7, 9, 0, 1, 8])
        try await insert(2, offset: 3599, values: [4, 7, 9, 0, 1, 8])
        try await insert(3, offset: 7210, values: [1, 1])
        try await insert(4, offset: 11000, values: [1, 4], delay: 10)
        let end = day.addingTimeInterval(25 * 3600)
        let hours = try await database.stepHours(on: day, through: end, calendar: calendar)
        precondition(hours.count == 25 && hours[0].change == 3 && hours[0].seconds == 1)
        precondition(hours[1].change == 3 && hours[1].seconds == 2)
        precondition(hours[2].change == 0 && hours[2].seconds == 1)
        precondition(hours.dropFirst(3).allSatisfy { $0.change == nil && $0.seconds == 0 })
        let liveOnly = LiveDatabase.StepTotals(hours: hours)
        precondition(liveOnly.live == 6 && liveOnly.liveSeconds == 4 && liveOnly.stored == nil)
        let walk = DateInterval(start: day.addingTimeInterval(3599), duration: 1)
        let split = try await database.stepHours(on: day, through: end, calendar: calendar, excluding: [walk])
        precondition(LiveDatabase.StepTotals(hours: split).live == 6)
        precondition(split.reduce(0) { $0 + $1.outsideWorkout } == 3)
        precondition(LiveDatabase.StepTotals(hours: [hours[2]]).live == 0)
        try await insert(5, offset: 3599, values: [4, 6])
        let conflict = try await database.stepHours(on: day, through: day.addingTimeInterval(3610), calendar: calendar)
        precondition(conflict.count == 2 && conflict[0].change == nil && conflict[1].change == 1)

        // A later sync can replay the same band seconds under different phone recording IDs.
        func history(_ recording: Int64, offset: Int, counters: [UInt8], alternate: Bool = false,
                     switchAt: Int? = nil, incomplete: Bool = false, phase: UInt16 = 0,
                     pulse: [UInt8] = [0, 0], drift: Bool = false) async throws {
            let arrival = end.addingTimeInterval(100)
            try await database.insert(PhoneReceipt(recording: recording, id: 1, received: arrival,
                elapsed: 0, bpm: 60, startsSegment: false, rrBytes: Data()))
            var frames = [historyStart]
            for (i, count) in counters.enumerated() {
                var bytes = [UInt8](repeating: 0, count: 124)
                bytes[0..<12] = [170,1,116,0,1,0,63,177,47,18,0,UInt8(i + 3)]
                let second = UInt32(day.timeIntervalSince1970 + Double(offset + i))
                for j in 0..<4 { bytes[15+j] = UInt8(truncatingIfNeeded: second >> (8*j)) }
                bytes[19] = UInt8(truncatingIfNeeded: phase)
                bytes[20] = drift && i > 0 ? 64 : UInt8(phase >> 8)
                bytes[22] = pulse[i]
                if alternate || i == switchAt {
                    bytes[64] = 16
                    bytes[61] = count
                } else { bytes[57] = count }
                let checksum = bytes[8..<120].withUnsafeBytes { crc32(0, $0.baseAddress, 112) }
                for j in 0..<4 { bytes[120+j] = UInt8(truncatingIfNeeded: checksum >> (8*j)) }
                frames.append(Data(bytes))
            }
            if !incomplete { frames.append(historyEnd) }
            for (i, frame) in frames.enumerated() {
                try await database.insert(receipt(frame, Int64(i + 1), recording: recording,
                    received: arrival.addingTimeInterval(Double(i + 1))))
            }
        }
        try await history(6, offset: 7210, counters: [5, 8])
        try await history(7, offset: 7210, counters: [5, 8])
        try await history(8, offset: 3599, counters: [9, 11], alternate: true)
        try await history(9, offset: 3800, counters: [0, 3], switchAt: 1)
        try await history(10, offset: 4000, counters: [2, 0])
        try await history(11, offset: 4200, counters: [1, 7])
        try await history(12, offset: 4500, counters: [2, 3], incomplete: true)
        try await history(13, offset: 14500, counters: [1, 1])
        try await insert(15, offset: 89999, values: [2, 4], delay: 1)
        try await history(16, offset: 89999, counters: [2, 5])
        try await insert(17, offset: 19000, values: [3, 4])
        try await history(18, offset: 19000, counters: [3, 4], phase: 24576)
        try await insert(28, offset: 23000, values: [1, 3], drift: true)
        try await history(29, offset: 23000, counters: [1, 4], drift: true)
        let stored = try await database.stepHours(on: day, through: end.addingTimeInterval(500), calendar: calendar)
        precondition(stored[0].storedChange == 2 && stored[0].storedSeconds == 1 && stored[0].overlapSeconds == 0)
        precondition(stored[1].storedChange == nil && stored[1].change == 1)
        precondition(stored[2].storedChange == 3 && stored[2].change == 0 && stored[2].overlapSeconds == 1)
        precondition(stored[4].storedChange == 0 && stored[4].storedSeconds == 1)
        precondition(stored[5].change == 1 && stored[5].storedChange == 1 && stored[5].overlapSeconds == 0)
        precondition(stored[24].change == 2 && stored[24].storedChange == 3 && stored[24].overlapSeconds == 1)
        precondition(stored[6].seconds == 0 && stored[6].storedSeconds == 0)
        let totals = LiveDatabase.StepTotals(hours: stored)
        precondition(totals.live == 4 && totals.liveSeconds == 4 && totals.overlapSeconds == 2)
        precondition(totals.stored == 9 && totals.storedSeconds == 5)
        precondition(LiveDatabase.StepTotals(hours: [stored[4]]).stored == 0)
        let syncDay = try await database.stepHours(on: end, through: end.addingTimeInterval(500), calendar: calendar)
        precondition(syncDay.allSatisfy { $0.storedChange == nil && $0.change == nil })
        let empty = LiveDatabase.StepTotals(hours: syncDay)
        precondition(empty.live == nil && empty.stored == nil && empty.overlapSeconds == 0)
        try await history(14, offset: 7210, counters: [5, 7])
        let rejected = try await database.stepHours(on: day, through: end, calendar: calendar)
        precondition(rejected[2].storedChange == nil && rejected[2].overlapSeconds == 0 && rejected[2].change == 0)

        let yesterday = day.addingTimeInterval(-86400)
        try await history(19, offset: -1, counters: [1, 2], phase: 16384, pulse: [65, 91])
        try await history(20, offset: -1, counters: [1, 2], phase: 16384, pulse: [65, 91])
        try await history(21, offset: -86401, counters: [1, 2], incomplete: true, pulse: [180, 160])
        try await history(22, offset: -90000, counters: [1, 2], pulse: [29, 221])
        try await history(23, offset: -85501, counters: [1, 2], pulse: [72, 81])
        let dates = try await database.storedPulseDays(before: end, calendar: calendar)
        precondition(dates == [yesterday, day])
        let phone = try await database.recordedDays(before: end, calendar: calendar)
        precondition(!phone.contains(yesterday))
        let priorDay = DateInterval(start: yesterday, end: day)
        try await history(27, offset: -85501, counters: [1, 2], pulse: [72, 81])
        let replayed = try await database.dailyCoverage(in: priorDay)
        precondition(replayed?.storedSeconds == 1 && replayed?.average == 72)
        let bandChart = try await database.chartRates(in: priorDay, allowHistory: true)
        let liveChart = try await database.chartRates(in: priorDay, allowHistory: false)
        precondition(bandChart.bandOnly && bandChart.windows.map(\.count) == [1, 1, 1])
        precondition(!liveChart.bandOnly && liveChart.windows.isEmpty)
        let saved = try await database.storedPulse(in: priorDay)
        precondition(saved.windows.map(\.count) == [1, 1, 1] && saved.range == "65–81 bpm")
        precondition(saved.windows.map(\.start) == [yesterday, yesterday.addingTimeInterval(900), day.addingTimeInterval(-900)])
        let clipped = try await database.storedPulse(in: DateInterval(start: day, duration: 0.5))
        precondition(clipped.windows.isEmpty)
        let next = try await database.storedPulse(in: DateInterval(start: day, duration: 1))
        precondition(next.range == "91 bpm" && next.windows.first?.count == 1)
        let mixed = try await database.chartRates(in: DateInterval(start: day, duration: 1), allowHistory: true)
        precondition(!mixed.bandOnly && mixed.windows.first?.high == 60)
        try await history(24, offset: -85501, counters: [1, 2], pulse: [72, 99])
        let excluded = try await database.dailyCoverage(in: priorDay)
        precondition(excluded?.storedSeconds == 0 && excluded?.average == nil)
        let changed = try await database.chartRates(in: priorDay, allowHistory: true)
        precondition(changed.bandOnly && changed.conflicts == 1 && changed.windows.count == 2)
        let contested = try await database.storedPulse(in: priorDay)
        precondition(contested.conflicts == 1 && contested.range == "65–72 bpm" && contested.windows.count == 2)

        // Keep a conflicting day discoverable without offering a fabricated range.
        try await history(25, offset: -120000, counters: [1, 2], pulse: [68, 70])
        try await history(26, offset: -120000, counters: [1, 2], pulse: [74, 73])
        let disputedDay = calendar.dateInterval(of: .day, for: day.addingTimeInterval(-120000))!
        let marked = try await database.storedPulseDays(before: end, calendar: calendar)
        let disputed = try await database.storedPulse(in: disputedDay)
        precondition(marked.contains(disputedDay.start) && disputed.conflicts == 2 && disputed.range == nil)
        let phoneStreak = try await RecordingStreak.read(from: database, through: end, calendar: calendar)
        let combined = try await database.recordingStreak(through: end, calendar: calendar)
        precondition(phoneStreak.count == 1 && combined.count == 2)
        precondition(combined.week.filter(\.bandOnly).map(\.date) == [yesterday])
        precondition(combined.week.last?.date == day && combined.week.last?.bandOnly == false)
        try await history(32, offset: -120010, counters: [1, 2], pulse: [70, 71])
        let late = try await database.recordingStreak(through: end, calendar: calendar)
        precondition(late.count == 3 && late.week.filter(\.bandOnly).count == 2)
        let cutoff = end.addingTimeInterval(-1)
        let week = RateTrend.Span.week.interval(through: cutoff, calendar: calendar)!
        let savedWeek = try await database.storedTrend(in: week, through: cutoff, calendar: calendar)
        precondition(savedWeek.trend.dayCount == 7 && savedWeek.trend.quarters.isEmpty)
        precondition(savedWeek.trend.days.map(\.start) == [disputedDay.start, yesterday, day])
        precondition(savedWeek.trend.days.map(\.count) == [2, 2, 1] && savedWeek.conflicts == 4)
        let single = try await database.storedTrend(in: priorDay, through: cutoff, calendar: calendar)
        precondition(single.trend.quarters.map(\.low) == [72, 65] && single.conflicts == 1)
        let partial = try await database.storedTrend(in: week, through: day + 0.5, calendar: calendar)
        precondition(partial.trend.days.last?.start == yesterday)
        let month = RateTrend.Span.month.interval(through: cutoff, calendar: calendar)!
        let savedMonth = try await database.storedTrend(in: month, through: cutoff, calendar: calendar)
        precondition(savedMonth.trend.days.map(\.count) == [2, 2, 1] && savedMonth.conflicts == 4)
        let before = try await database.recordingStreak(through: day.addingTimeInterval(-120010), calendar: calendar)
        precondition(before.count == 0)
        try await history(31, offset: -85000, counters: [1, 2], pulse: [80, 81])
        try await history(30, offset: -84990, counters: [3, 4], pulse: [100, 101])
        let zones = HeartZones(cutoffs: [90, 110, 130, 150], effective: yesterday)
        let band = try await database.dailyCoverage(in: priorDay, zones: zones)
        precondition(band?.average == 90 && band?.storedSeconds == 2 && band?.missing == 86398)
        precondition(band?.gapCount == 1 && band?.longestGap?.duration == 9)
        precondition(band?.zoneTimes == [1, 1, 0, 0, 0])
    }

    static func checkSteps() {
        func steps(_ index: UInt8, _ value: UInt8, _ crc: [UInt8], status: UInt8 = 1) -> Data {
            var bytes = [UInt8](repeating: 0, count: 36)
            bytes[0..<11] = [170,1,28,0,1,0,35,209,41,1,index]
            bytes[14] = 40 + index
            bytes[20] = value
            bytes[22] = status
            bytes[32...] = ArraySlice(crc)
            return Data(bytes)
        }
        let first = steps(1,5,[36,95,64,80])
        let next = steps(2,8,[232,46,17,29])
        var review = SensorReview()
        var window = SensorReview.Window()
        window.append(receipt(first, 1))
        precondition(window.counterChange == nil)
        window.append(receipt(next, 2))
        precondition(window.counterChange == 3)
        window.append(receipt(next, 3))
        precondition(window.counterChange == nil)
        review.append(receipt(first, 1))
        precondition(review.stepChange == nil && review.stepCounter == 5)
        review.append(receipt(next, 2))
        precondition(review.stepChange == 3 && review.stepCounter == 8)
        review.append(receipt(steps(3,9,[166,176,206,126]), 3))
        precondition(review.stepChange == 1)
        review.append(receipt(steps(4,1,[124,242,53,252]), 4))
        precondition(review.stepChange == nil && review.gaps == 1)
        review.append(receipt(steps(5,9,[163,86,67,2]), 5))
        precondition(review.stepChange == nil && review.gaps == 2)
        review.append(receipt(steps(6,9,[191,77,127,62],status: 0), 6))
        precondition(review.stepChange == nil && review.reportedOnBody == false)
        review.append(receipt(steps(7,9,[160,244,199,41]), 7))
        precondition(review.stepChange == nil)
        review.append(receipt(steps(8,9,[144,20,129,45]), 8))
        precondition(review.stepChange == 0)
        for bad in [receipt(next, 3), receipt(next, 2, route: 4), receipt(next, 2, elapsed: 4),
                    receipt(next, 2, firmware: "other"), receipt(next, 2, route: 7)] {
            var isolated = SensorReview()
            isolated.append(receipt(first, 1))
            isolated.append(bad)
            precondition(isolated.stepChange == nil && isolated.gaps > 0)
        }
        review.append(receipt(first, 1, recording: 2))
        review.append(receipt(Data(), 2, recording: 2))
        review.append(receipt(next, 3, recording: 2))
        precondition(review.stepChange == nil && review.gaps == 1 && review.frames == 2)
    }

    static let off = Data([170,1,16,0,1,0,32,129,48,0,10,0,40,0,0,0,0,0,0,0,65,25,77,82])

    static func checkWear() {
        let on = Data([170,1,16,0,1,0,32,129,48,0,9,0,39,0,0,0,0,0,0,0,238,176,90,96])
        let pulse = Data([170,1,24,0,1,0,34,225,40,2,50,0,0,0,0,0,72,2,0,4,255,3,0,0,0,0,1,0,151,144,32,183])
        var review = SensorReview()
        review.append(receipt(on, 1, route: 4))
        precondition(review.wearEvent == true && review.reportedOnBody == nil)
        review.append(receipt(off, 2, route: 4))
        var window = SensorReview.Window()
        window.append(receipt(pulse, 3))
        precondition(window.pulsePackets == 1 && window.livePulse.compared == 1 && window.onBodyPulsePackets == 1)
        var absent = Array(pulse)
        absent[26] = 0
        let crc = absent[8..<28].withUnsafeBytes { crc32(0, $0.baseAddress, 20) }
        for j in 0..<4 { absent[28+j] = UInt8(truncatingIfNeeded: crc >> (8*j)) }
        window.append(receipt(Data(absent), 4))
        var offBody = SensorReview()
        offBody.append(receipt(Data(absent), 4))
        precondition(offBody.compactFields?.words == [1024, 1023] && offBody.compactFields?.candidateBPM == nil)
        precondition(window.pulsePackets == 2 && window.onBodyPulsePackets == 1)
        precondition(window.livePulse.compared == 1 && window.livePulse.rejected == 1)
        review.append(receipt(pulse, 3))
        precondition(review.wearEvent == false && review.reportedOnBody == true)
        precondition(review.compactFields?.words == [1024,1023] && review.pulseSeconds == 50 && review.wearSeconds == 40)
        review.append(receipt(Data(), 4))
        precondition(review.wearEvent == nil && review.reportedOnBody == nil && review.compactFields == nil)
    }
}
