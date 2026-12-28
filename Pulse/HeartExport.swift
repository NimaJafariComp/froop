import Foundation
import HealthKit

struct ReceiptCoverage {
    struct Gap: Identifiable {
        let id: Int64
        let before, after: Date
        let seconds: TimeInterval
        var fastSteps = 0
        var clusterCount: Int { fastSteps >= 2 ? fastSteps + 1 : 0 }
    }

    private(set) var seconds: TimeInterval = 0
    private(set) var gaps = 0
    private(set) var longest: TimeInterval = 0
    private(set) var recentGaps: [Gap] = []
    private(set) var bars = [Double](repeating: 0, count: 60)

    private(set) var rateRanges = [ClosedRange<Int>?](repeating: nil, count: 60)
    private(set) var peak: HeartReceipt?

    func rateSpan(at index: Int) -> Range<Int> {
        RateBins.selection(in: rateRanges, at: index)
    }

    func rateBucket(at elapsed: TimeInterval, span: TimeInterval) -> Int {
        guard span > 0, elapsed > 0 else { return 0 }
        guard elapsed < span else { return rateRanges.count - 1 }
        return min(rateRanges.count - 1, Int(elapsed / span * Double(rateRanges.count)))
    }

    // Plot only actual readings. Time covered between readings is tracked separately.
    mutating func record(_ sample: HeartReceipt, span: TimeInterval) {
        let bucket = rateBucket(at: sample.elapsed, span: span)
        if let range = rateRanges[bucket] {
            rateRanges[bucket] = min(range.lowerBound, sample.bpm)...max(range.upperBound, sample.bpm)
        } else {
            rateRanges[bucket] = sample.bpm...sample.bpm
        }
        if sample.bpm > (peak?.bpm ?? 0) { peak = sample }
    }

    mutating func add(from previous: HeartReceipt, to current: HeartReceipt, span: TimeInterval) {
        let delta = current.elapsed - previous.elapsed
        let wall = current.received.timeIntervalSince(previous.received)
        guard !current.startsSegment, delta <= LiveSession.maximumCoverageGap,
              wall <= LiveSession.maximumCoverageGap else {
            gaps += 1
            longest = max(longest, delta)
            if recentGaps.count == 5 { recentGaps.removeFirst() }
            recentGaps.append(Gap(id: current.id, before: previous.received, after: current.received, seconds: delta))
            return
        }
        // Count only the contiguous run immediately after this gap. Never move a receipt.
        if delta < 0.1, wall < 0.1, let gap = recentGaps.last,
           previous.id - gap.id == Int64(gap.fastSteps) {
            recentGaps[recentGaps.count - 1].fastSteps += 1
        }
        seconds += delta
        // Split a covered interval across bar boundaries, preserving sub-second gaps.
        let start = previous.elapsed / span * Double(bars.count)
        let end = current.elapsed / span * Double(bars.count)
        for i in Int(start)..<Int(end.rounded(.up)) {
            bars[i] += min(end, Double(i + 1)) - max(start, Double(i))
        }
    }
}

extension Recording {
    enum ExportError: Error { case inconsistent }

    // A complete pass before requesting access prevents a late invalid page from causing a partial export.
    @MainActor @discardableResult
    func checkHeartRate(in database: LiveDatabase, now: Date = .now,
                        send: (([HeartReceipt]) async throws -> Void)? = nil) async throws -> ReceiptCoverage {
        guard elapsed.isFinite, elapsed >= 0 else { throw ExportError.inconsistent }
        var coverage = ReceiptCoverage()
        var last: HeartReceipt?
        while true {
            try Task.checkCancellation()
            let batch = try await database.exportBatch(in: id, after: last?.id ?? 0)
            if batch.isEmpty { break }
            for sample in batch {
                guard sample.id <= count, sample.received <= now, sample.elapsed <= elapsed,
                      abs(sample.received.timeIntervalSince(start) - sample.elapsed) <= 1,
                      sample.id != 1 || sample.received == start,
                      sample.bpm >= low && sample.bpm <= high else { throw ExportError.inconsistent }
                if let last {
                    let wall = sample.received.timeIntervalSince(last.received)
                    let delta = sample.elapsed - last.elapsed
                    guard wall > 0, delta > 0, abs(wall - delta) <= 1 else {
                        throw ExportError.inconsistent
                    }
                    coverage.add(from: last, to: sample, span: elapsed)
                }
                coverage.record(sample, span: elapsed)
                last = sample
            }
            try Task.checkCancellation()
            try await send?(batch)
        }
        guard last?.id == Int64(count), last?.elapsed == elapsed else { throw ExportError.inconsistent }
        return coverage
    }

    func heartRateSample(_ receipt: HeartReceipt) -> HKQuantitySample {
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let value = HKQuantity(unit: bpm, doubleValue: Double(receipt.bpm))
        return HKQuantitySample(type: HKQuantityType(.heartRate), quantity: value,
                                start: receipt.received, end: receipt.received,
                                metadata: [HKMetadataKeySyncIdentifier: "local.research.Pulse.hr.\(id).\(receipt.id)",
                                           HKMetadataKeySyncVersion: NSNumber(value: 1)])
    }
}
