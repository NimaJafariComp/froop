import Foundation

enum StressStudyCheck {
    static func check() {
        typealias Window = StressStudy.Window
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let today = cal.date(from: DateComponents(year: 2025, month: 3, day: 15, hour: 11))!
        let scope = UUID()
        func study(_ scale: RestingStudy.BeatScale) -> StressStudy {
            .init(rule: .init(scope: scope, minimumDays: 3, maximumDelay: 30, quietG: 0.04,
                              quietDPS: 6, scale: scale), calendar: cal)
        }
        let evaluator = study(.validatedMilliseconds)
        func measure(_ days: Int, bpm: Int = 60, swing: Int = 20, rotation: Double? = 0,
                     context: StressStudy.Context? = .awakeRest, late: Double = 10, offset: Double = 0,
                     scale: RestingStudy.BeatScale = .validatedMilliseconds,
                     input: CalibrationTimeline.Evidence = .available, broken: Bool = false,
                     clean: Bool = true, id: Int = 4) -> Window? {
            let start = cal.date(byAdding: .day, value: -days, to: today)!.addingTimeInterval(offset)
            let epochs = (0..<60).map { i in
                DetectionEpoch(start: start.addingTimeInterval(Double(i * 5)), bpm: Double(bpm),
                               accelerationG: 0.01, rotationDPS: rotation, angleDegrees: 0,
                               cadenceHz: 0, recordingID: 4)
            }
            let words = (0..<(bpm * 5)).map { i in UInt16(60000/bpm + (i.isMultiple(of: 2) ? swing : -swing)) }
            let packet = RestingStudy.Packet(recordingID: id, ordinal: 0, startTick: 0,
                                            words: broken ? Array(words.dropLast()) : words, cleanNN: clean)
            return study(scale).measure(epochs: epochs, packets: [packet], context: context,
                                        received: start.addingTimeInterval(300 + late), inputs: input)
        }
        let history = [measure(1)!, measure(7)!, measure(14)!]
        let nights = (0..<4).map {
            CalibrationTimeline.Night(id: "n\($0)", wake: cal.date(byAdding: .day, value: -$0, to: today)!,
                                      kind: .sleep)
        }
        func result(_ current: Window, prior: [Window]? = nil, delay: Double = 10, live: Bool = true,
                    count: Int = 4) -> StressStudy.Candidate? {
            evaluator.compare(current, history: prior ?? history, nights: Array(nights.prefix(count)),
                              asOf: today.addingTimeInterval(300 + delay), live: live)
        }
        let high = measure(0, bpm: 80, swing: 5)!
        guard let example = result(high) else { preconditionFailure() }
        precondition(example.score == 3 && example.window.rmssdMS == 10 && example.window.intervals == 400)
        precondition(example.baseline.count == 3 && example.latency == 10 && example.progress.next == nil)
        precondition(example.progress.experimentalLabel != nil && !example.progress.canShowResult)
        precondition(result(high, count: 3)?.progress.next?.remaining == 1)
        precondition(result(measure(0, bpm: 50, swing: 40)!)?.score == 0)
        precondition(result(measure(0)!)?.score == 1.5)
        precondition(result(high, delay: 9) == nil && result(high, delay: 30) != nil)
        precondition(result(high, delay: 31) == nil && result(high, delay: 31, live: false) != nil)
        precondition(result(high, prior: history + history)?.baseline.count == 3)
        for extra in [measure(1, bpm: 80)!, measure(1, context: .sleep)!] {
            precondition(result(high, prior: history + [extra]) == nil)
        }
        for extra in [measure(15)!, measure(2, offset: 300)!, measure(1, late: 86400)!,
                      measure(3, context: .otherAwake)!, high] {
            precondition(result(high, prior: Array(history.prefix(2)) + [extra]) == nil)
        }
        precondition(measure(0, rotation: nil) == nil && measure(0, rotation: 7) == nil)
        precondition(measure(0, context: nil) == nil && measure(0, scale: .unresolved) == nil)
        precondition(measure(0, input: .accuracyPending) == nil && measure(0, input: .unverified) == nil)
        precondition(measure(0, broken: true) == nil && measure(0, clean: false) == nil && measure(0, id: 5) == nil)
        let training = (0...3).map { measure($0, rotation: 20, context: .workout)! }
        precondition(result(training[0]) == nil)
        precondition(result(training[0], prior: Array(training.dropFirst()))?.score == 1.5)
        precondition(result(training[0], prior: (1...3).map { measure($0, context: .workout)! }) == nil)
    }
}
