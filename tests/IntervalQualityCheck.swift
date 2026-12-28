import Foundation

@main
struct IntervalQualityCheck {
    static func main() {
        let one = Data([0, 4])
        let multiple = Data([0, 4, 0, 3, 0, 3])
        var audit = IntervalQuality()
        precondition(audit.packets == 0 && audit.segments == 0 && audit.breaks == 0)
        audit.receive(rrBytes: Data(), elapsed: 0, startsSegment: false)
        audit.receive(HeartRate(Data([0, 72]))!, elapsed: 1, startsSegment: false)
        precondition(audit.missingRR == 2 && audit.intervals == 0 && audit.ticks == 0)
        precondition(audit.secondsAt1024 == nil && audit.secondsAt1000 == nil)

        // Same fields from a stored blob with a nonzero index and a full 16-bit HRS packet with energy.
        let packet = HeartRate(Data([0x1f, 1, 1, 7, 0]) + multiple)!
        var direct = IntervalQuality()
        direct.receive(packet, elapsed: 2, startsSegment: true)
        audit.receive(rrBytes: (Data([1]) + multiple).dropFirst(), elapsed: 2, startsSegment: true)
        precondition(audit.intervals == 3 && direct.intervals == audit.intervals)
        precondition(audit.ticks == 2560 && direct.ticks == audit.ticks)
        precondition(audit.secondsAt1024 == 2.5 && audit.secondsAt1000 == 2.56)
        precondition(audit.coveredSeconds == 0 && audit.segments == 1 && audit.breaks == 0)
        audit.receive(rrBytes: one, elapsed: 4, startsSegment: false)
        audit.receive(rrBytes: one, elapsed: 6.001, startsSegment: false)
        audit.receive(rrBytes: one, elapsed: 7, startsSegment: true)
        audit.receive(rrBytes: Data(), elapsed: 7.5, startsSegment: false)
        audit.receive(rrBytes: one, elapsed: 8, startsSegment: false)
        audit.receive(rrBytes: one, elapsed: 8.25, startsSegment: false)
        precondition(audit.packets == 9 && audit.missingRR == 3 && audit.withRR == 6)
        precondition(audit.coveredSeconds == 2.25 && audit.segments == 4 && audit.breaks == 3)
        precondition(audit.longestStretch == 2)
        precondition(audit.intervals == 8 && audit.ticks == 7680)

        // Reject a whole malformed packet, including any well-formed prefix.
        for bad in [Data([1]), one + Data([3]), one + Data([0, 0]), Data([0, 0]) + one] {
            var session = IntervalQuality()
            session.receive(rrBytes: one, elapsed: 0, startsSegment: false)
            session.receive(rrBytes: bad, elapsed: 0.5, startsSegment: false)
            session.receive(rrBytes: one, elapsed: 1, startsSegment: false)
            precondition(session.malformed == 1 && session.withRR == 2 && session.missingRR == 0)
            precondition(session.ticks == 2048 && session.breaks == 1 && session.coveredSeconds == 0)
            precondition(session.longestStretch == 0)
        }

        var clocks = IntervalQuality()
        clocks.receive(rrBytes: one, elapsed: 1, startsSegment: true)
        for time in [Double.nan, .infinity, -.infinity, -1, 1, 0.5, 0.75] {
            clocks.receive(rrBytes: one, elapsed: time, startsSegment: false)
        }
        clocks.receive(rrBytes: one, elapsed: 1.5, startsSegment: false)
        clocks.receive(HeartRate(Data([0x14, 70, 0, 4]))!, elapsed: 2, startsSegment: false)
        clocks.receive(rrBytes: Data([255, 255]), elapsed: 2.5, startsSegment: false)
        precondition(clocks.packets == 11 && clocks.invalidTime == 7 && clocks.noContact == 1)
        precondition(clocks.withRR == 3 && clocks.ticks == 67583 && clocks.intervals == 3)
        precondition(clocks.coveredSeconds == 0 && clocks.segments == 3)
        precondition(clocks.longestStretch == 0)
        var stretches = IntervalQuality()
        for i in 0...605 {
            stretches.receive(rrBytes: i == 302 ? Data() : one, elapsed: Double(i), startsSegment: i == 604)
        }
        precondition(stretches.longestStretch == 301 && stretches.coveredSeconds == 602)
        print("Interval field counts, alternate scales, continuity and malformed input checks passed")
    }
}
