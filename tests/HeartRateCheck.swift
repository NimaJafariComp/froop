import Foundation

@main
struct HeartRateCheck {
    static func main() {
        let simple = HeartRate(Data([0, 72]))!
        precondition(simple.bpm == 72 && simple.rrTicks.isEmpty && simple.contact == nil)
        let full = HeartRate(Data([0x1f, 0x01, 0x01, 1, 0, 0, 4, 0, 3]))!
        precondition(full.bpm == 257 && full.rrTicks == [1024, 768] && full.contact == true)
        precondition(HeartRate(Data([4, 88]))?.contact == false)
        precondition(HeartRate(Data([8, 90, 1, 0]))?.bpm == 90)
        let invalid: [[UInt8]] = [[], [0], [1, 44], [0, 0], [8, 44, 1], [16, 72],
                                 [16, 72, 1], [16, 72, 0, 0], [0, 72, 0], [32, 70]]
        for bytes in invalid { precondition(HeartRate(Data(bytes)) == nil) }
        print("HRS synthetic fixtures passed")
    }
}
