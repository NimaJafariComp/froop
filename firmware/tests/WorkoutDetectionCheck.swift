import Foundation

extension FeatureCheck {
    static func workoutDetection() throws {
        typealias Epoch = DetectionEpoch
        typealias Detector = WorkoutDetection
        // Synthetic 100 Hz fixture, including one complete path from XYZ samples to review.
        func frame(_ second: Int, frequency: Double = 2.8, worn: Bool = true,
                   count: Int = 100, gyro: Bool = true, id: Int = 1) -> Epoch.Second {
            let strength = frequency == 0 ? 0.0 : 0.3
            let samples = (0..<count).map { i -> SIMD3<Double> in
                let x = 2 * Double.pi * (Double(second) + Double(i) / 100)
                return SIMD3(0, 0, 1 + strength * sin(x * frequency))
            }
            let spin = SIMD3<Double>(0, frequency == 0 ? 0 : 50, 0)
            return .init(recordingID: id, start: at(second), worn: worn, bpm: frequency == 0 ? 65 : 130,
                         accelerationG: samples, rotationDPS: gyro ? Array(repeating: spin, count: 100) : nil)
        }
        let first = (0..<4).map { frame($0) }
        let measured = Epoch.summarize(first + [frame(4)])!
        precondition(measured.cadenceHz == 2.8 && abs(measured.accelerationG - 0.3 / sqrt(2)) < 1e-6)
        precondition(measured.angleDegrees == 90 && measured.rotationDPS == 50)
        for invalid in [frame(3), frame(5), frame(4, worn: false), frame(4, count: 99),
                        frame(4, gyro: false), frame(4, id: 2), frame(4, frequency: .nan)] {
            precondition(Epoch.summarize(first + [invalid]) == nil)
        }
        let raw = stride(from: 0, to: 960, by: 5).map { i in
            Epoch.summarize((i..<(i + 5)).map { frame($0, frequency: (300..<900).contains(i) ? 2.8 : 0) })!
        }
        let detector = Detector()
        let run = detector.proposals(in: raw)
        precondition(run.count == 1 && run[0].sport == .run && run[0].interval == span(300, 900))
        precondition(run[0].normalBPM == 65...65 && !run[0].personalized)
        precondition(detector.proposals(in: raw, saved: [span(899, 901)]).isEmpty)
        precondition(detector.proposals(in: raw, saved: [span(900, 901)]) == run)
        precondition(detector.proposals(in: Array(raw.dropLast())).isEmpty)

        func bout(offset: Int = 0, seconds: Int = 720, base: Double = 65, bpm: Double = 110,
                  acceleration: Double = 0.10, spin: Double? = 35, rhythm: Double = 1.8,
                  pause: Range<Int> = 0..<0) -> [Epoch] {
            stride(from: 0, to: seconds + 360, by: 5).map { i in
                let moving = (300..<(300 + seconds)).contains(i) && !pause.contains(i)
                return Epoch(start: at(i + offset), bpm: moving ? bpm : base,
                             accelerationG: moving ? acceleration : 0.01, rotationDPS: moving ? spin : 2,
                             angleDegrees: 30, cadenceHz: moving ? rhythm : 0)
            }
        }
        let walk = bout()
        let proposal = detector.proposals(in: walk)[0]
        precondition(proposal.interval == span(300, 1020) && proposal.sport == .walk)
        let shifted = [Epoch(start: at(-5), bpm: 65, accelerationG: 0.01, rotationDPS: 2,
                             angleDegrees: 30, cadenceHz: 0)] + walk
        precondition(detector.proposals(in: shifted) == [proposal])
        let twoBouts = Array(walk.dropLast(12)) + bout(offset: 1020)
        precondition(detector.proposals(in: twoBouts).map(\.interval) == [span(300, 1020), span(1320, 2040)])
        var cooldown = bout(seconds: 780)
        for i in 204..<216 {
            cooldown[i] = Epoch(start: at(i * 5), bpm: 80, accelerationG: 0.10,
                                rotationDPS: 35, angleDegrees: 30, cadenceHz: 1.8)
        }
        let settled = detector.proposals(in: cooldown)[0]
        precondition(settled.interval == proposal.interval && settled.detectedAt == at(1140))
        var early = Detector()
        precondition(!early.review(settled, decision: .confirm, at: at(1080), in: cooldown))
        precondition(early.review(settled, decision: .confirm, at: at(1140), in: cooldown))
        precondition(detector.proposals(in: bout(rhythm: 0))[0].sport == nil)
        precondition(detector.proposals(in: bout(pause: 480..<510))[0].interval == proposal.interval)
        var gap = bout()
        gap.removeSubrange(90..<96)
        var duplicate = bout()
        duplicate[90] = duplicate[89]
        var mixed = bout()
        mixed[90].recordingID = 2
        for rejected in [gap, duplicate, mixed, bout(seconds: 590), bout(base: 95),
                         bout(acceleration: 0.01), bout(spin: 0), bout(spin: nil), bout(bpm: 65),
                         bout(bpm: .nan), bout(pause: 480..<570)] {
            precondition(detector.proposals(in: rejected).isEmpty)
        }

        var feedback = Detector()
        precondition(!feedback.review(proposal, decision: .confirm, at: at(1020), in: walk))
        precondition(!feedback.review(proposal, decision: .confirm, at: at(1200), in: gap))
        precondition(!feedback.review(proposal, decision: .correct(span(280, 1040), .hike), at: at(1200),
                                      in: walk, saved: [span(260, 295)]))
        precondition(!feedback.review(proposal, decision: .correct(span(300, 1100), .hike), at: at(1200), in: walk))
        let corrected = span(310, 1010)
        precondition(feedback.review(proposal, decision: .correct(corrected, .hike), at: at(1200), in: walk))
        precondition(feedback.reviews.first?.accepted == corrected && feedback.proposals(in: walk).isEmpty)
        precondition(!feedback.review(proposal, decision: .confirm, at: at(1400), in: walk))
        let second = bout(offset: 2000)
        let next = feedback.proposals(in: second)[0]
        precondition(!next.personalized)
        precondition(feedback.review(next, decision: .correct(next.interval, .hike), at: at(5000), in: second))
        let data = try JSONEncoder().encode(feedback)
        var restored = try JSONDecoder().decode(Detector.self, from: data)
        precondition(!restored.proposals(in: bout(offset: 3500))[0].personalized)
        let third = bout(offset: 6000)
        let learned = restored.proposals(in: third)[0]
        precondition(learned.sport == .hike && learned.personalized)
        precondition(restored.review(learned, decision: .confirm, at: at(7400), in: third))
        precondition(restored.reviews.last?.sport == .hike)
        let fourth = bout(offset: 8000)
        let dismissed = restored.proposals(in: fourth)[0]
        precondition(restored.review(dismissed, decision: .dismiss, at: at(9200), in: fourth))
        precondition(restored.reviews.last?.accepted == nil && restored.proposals(in: fourth).isEmpty)
        let fifth = bout(offset: 10000)
        let conflicting = restored.proposals(in: fifth)[0]
        precondition(restored.review(conflicting, decision: .correct(conflicting.interval, .walk),
                                     at: at(11200), in: fifth))
        precondition(restored.proposals(in: bout(offset: 12000))[0].sport == nil)
    }
}
