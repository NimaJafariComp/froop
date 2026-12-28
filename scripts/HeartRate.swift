import Foundation

// Bluetooth SIG HRS 1.0 §3.1 and GATT Specification Supplement, Heart Rate Measurement.
struct HeartRate {
    let bpm: UInt16
    let contact: Bool?
    let rrTicks: [UInt16]

    init?(_ bytes: Data) {
        var fields = bytes[...]
        func word() -> UInt16? {
            guard let lo = fields.popFirst(), let hi = fields.popFirst() else { return nil }
            return UInt16(lo) | UInt16(hi) << 8
        }
        guard let flags = fields.popFirst(), flags & 0xe0 == 0,
              let rate = flags & 1 == 0 ? fields.popFirst().map(UInt16.init) : word(),
              rate > 0 else { return nil }
        bpm = rate
        contact = flags & 4 == 0 ? nil : flags & 2 != 0
        if flags & 8 != 0 && word() == nil { return nil }
        var intervals: [UInt16] = []
        if flags & 16 != 0 {
            repeat {
                guard let value = word(), value > 0 else { return nil }
                intervals.append(value)
            } while !fields.isEmpty
        }
        guard fields.isEmpty else { return nil }
        rrTicks = intervals
    }
}
