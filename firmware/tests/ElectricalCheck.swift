// Synthetic post-integrity frames. No captured values or hardware access.
@main
struct ElectricalCheck {
    static func main() {
        var raw = [UInt8](repeating: 0, count: 1584)
        raw[8] = 47
        raw[9] = 16
        raw[22] = 0x0b
        raw[32] = 3
        raw[34..<43] = [0x42, 0, 0, 0x81, 255, 255, 0xff, 255, 255]
        raw[1534] = 1
        raw[1535] = 255
        raw[1536] = 255
        raw[1557] = 1
        guard let status = ElectricalStatus(raw[...]),
              case .rawECG(let values) = CandidateRecord.decode(raw[...]) else { preconditionFailure() }
        precondition(values == [-131072, 131071, -1])
        precondition(status.enteredRunning && !status.transitionedToResult && status.presenceReported)
        precondition(status.sampleFlagCounts == (2, 2, 1))
        precondition(status.maverickLeadIQ == [SIMD2<Int16>(-1, 1)])
        precondition(ElectricalTrace.Source.storedRaw.nominalSamplesPerSecond == 500)
        precondition(ElectricalTrace.Source.liveFiltered.nominalSamplesPerSecond == 100)

        func report(_ index: UInt8, _ progress: UInt8, flags: UInt8 = 0,
                    value: Int16 = -123, presence: Bool = true) -> [UInt8] {
            var frame = [UInt8](repeating: 0, count: 240)
            frame[8] = 43
            frame[9] = 17
            frame[11] = index
            frame[15] = index
            frame[22] = (presence ? 8 : 0) | (progress == 100 ? 4 : 2)
            frame[24] = progress == 100 ? 2 : 1
            frame[25] = progress
            frame[26] = flags
            frame[32] = 100
            frame[34] = UInt8(truncatingIfNeeded: value)
            frame[35] = UInt8(truncatingIfNeeded: value >> 8)
            return frame
        }
        func replay(_ frames: [[UInt8]]) -> [Int32]? {
            var trace = ElectricalTrace(.liveFiltered)
            for frame in frames { trace.receive(frame[...]) }
            return ElectricalGuide(trace).reviewSamples
        }
        let first = report(1, 10), terminal = report(2, 100, value: 456)
        precondition(ElectricalStatus(terminal[...])?.transitionedToResult == true)
        let samples = replay([first, terminal, report(3, 0)])
        precondition(samples?.count == 200 && samples?[0] == -123 && samples?[100] == 456)
        precondition(replay([first]) == nil)
        precondition(replay([first, report(3, 100)]) == nil)
        precondition(replay([first, report(2, 100, presence: false)]) == nil)
        precondition(replay([report(1, 10, flags: 128), terminal]) == nil)
        precondition(replay([first, report(2, 100, value: .max)]) == nil)
        precondition(replay([report(1, 10, value: 0), report(2, 100, value: 0)]) == nil)
        let restarted = replay([first, report(2, 20, presence: false),
                                report(3, 10, value: 17), report(4, 100)])
        precondition(restarted?.count == 200 && restarted?.first == 17)
        print("ECG flags, nominal rates and contiguous filtered review passed")
    }
}
