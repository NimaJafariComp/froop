import Foundation

/// Feed every receipt from one recording, in ordinal order, including empty RR fields.
/// Packet categories are exclusive. Invalid time takes precedence over field content.
struct IntervalQuality: Sendable {
    private(set) var packets = 0
    private(set) var withRR = 0
    private(set) var missingRR = 0
    private(set) var malformed = 0
    private(set) var invalidTime = 0
    private(set) var noContact = 0
    private(set) var intervals = 0
    private(set) var ticks: UInt64 = 0

    // T03 and C12 in the source register. Neither scale has been qualified on this MG.
    // These are alternate sums of observed fields, never a measure of session coverage.
    var secondsAt1024: Double? { intervals > 0 ? Double(ticks) / 1024 : nil }
    var secondsAt1000: Double? { intervals > 0 ? Double(ticks) / 1000 : nil }

    // Coverage counts only time between adjacent receipts carrying usable fields.
    // Multiple words in one notification give no extra receipt timestamps.
    private(set) var coveredSeconds: TimeInterval = 0
    private(set) var longestStretch: TimeInterval = 0
    private(set) var segments = 0
    var breaks: Int { max(0, segments - 1) }
    private var latestTime: TimeInterval?
    private var stretchStart: TimeInterval?

    mutating func receive(_ rate: HeartRate, elapsed: TimeInterval, startsSegment: Bool) {
        let sum = rate.rrTicks.reduce(UInt64(0)) { $0 + UInt64($1) }
        record(words: rate.rrTicks.count, sum: sum, contact: rate.contact,
               elapsed: elapsed, startsSegment: startsSegment)
    }

    /// The archive contains only the little-endian RR words from accepted HeartRate packets.
    mutating func receive(rrBytes: Data, elapsed: TimeInterval, startsSegment: Bool) {
        record(words: rrBytes.count / 2, sum: Self.tickSum(rrBytes), contact: nil,
               elapsed: elapsed, startsSegment: startsSegment)
    }

    static func tickSum(_ rrBytes: Data) -> UInt64? {
        var bytes = rrBytes[...]
        var sum: UInt64 = 0
        while let low = bytes.popFirst() {
            guard let high = bytes.popFirst(), low != 0 || high != 0 else { return nil }
            sum += UInt64(low) | (UInt64(high) << 8)
        }
        return sum
    }

    private mutating func record(words: Int, sum: UInt64?, contact: Bool?,
                                 elapsed: TimeInterval, startsSegment: Bool) {
        packets += 1
        let previous = latestTime
        let start = startsSegment ? nil : stretchStart
        stretchStart = nil
        guard elapsed.isFinite, elapsed >= 0, previous.map({ elapsed > $0 }) ?? true else {
            invalidTime += 1
            return
        }
        latestTime = elapsed
        guard contact != false else { noContact += 1; return }
        guard let sum else { malformed += 1; return }
        guard words > 0 else { missingRR += 1; return }

        withRR += 1
        intervals += words
        ticks += sum
        if let start, let previous, elapsed - previous <= LiveSession.maximumCoverageGap {
            coveredSeconds += elapsed - previous
            longestStretch = max(longestStretch, elapsed - start)
            stretchStart = start
        } else {
            segments += 1
            stretchStart = elapsed
        }
    }
}

// B188. Count fields in one closed optical receipt span without assigning tick units.
struct QuietIntervals: Sendable {
    private(set) var longest = 0
    private(set) var eligible = 0
    private(set) var heldOutPairs = 0
    private var count = 0
    private var previous: (id: Int64, elapsed: Double)?

    mutating func receive(id: Int64, elapsed: Double, interrupted: Bool, bytes: Data) {
        if let previous, interrupted || id <= previous.id || id - previous.id != 1 ||
            elapsed <= previous.elapsed || elapsed - previous.elapsed > LiveSession.maximumCoverageGap {
            endSpan()
        }
        guard id > 0, elapsed.isFinite, elapsed >= 0, !bytes.isEmpty, bytes.count <= 512,
              IntervalQuality.tickSum(bytes) != nil else { endSpan(); return }
        previous = (id, elapsed)
        count += bytes.count / 2
    }

    mutating func endSpan() {
        longest = max(longest, count)
        if count >= 16 {
            eligible += 1
            heldOutPairs += (count - 1) / 2
        }
        count = 0
        previous = nil
    }
}
