import Foundation

/// B135. Five seconds on one calibrated source clock. The caller must already have
/// established the selected MG, alignment, units, unclipped axes and valid contact.
/// There is deliberately no conversion from raw counts or Bluetooth arrival time.
struct DetectionEpoch {
    struct Second {
        let recordingID: Int
        let start: Date
        let worn: Bool
        let bpm: Int?
        let accelerationG: [SIMD3<Double>]
        let rotationDPS: [SIMD3<Double>]?
    }

    let start: Date
    let bpm, accelerationG: Double
    let rotationDPS: Double?
    let angleDegrees, cadenceHz: Double
    var recordingID: Int = 1
    var end: Date { start.addingTimeInterval(5) }

    static func continuous(_ epochs: [Self]) -> Bool {
        guard let first = epochs.first, first.recordingID > 0 else { return false }
        var next = first.start
        for e in epochs {
            guard e.recordingID == first.recordingID, e.start == next,
                  e.start >= .distantPast, e.end <= .distantFuture,
                  (25...250).contains(e.bpm), (0...16).contains(e.accelerationG),
                  e.rotationDPS.map({ (0...4000).contains($0) }) ?? true,
                  (-90...90).contains(e.angleDegrees), (0...4).contains(e.cadenceHz) else { return false }
            next = e.end
        }
        return true
    }

    static func summarize(_ seconds: [Second]) -> Self? {
        guard seconds.count == 5, let first = seconds.first else { return nil }
        var pulse = 0
        for (index, second) in seconds.enumerated() {
            guard second.recordingID == first.recordingID, second.worn,
                  second.start == first.start.addingTimeInterval(Double(index)),
                  let bpm = second.bpm, (25...250).contains(bpm) else { return nil }
            pulse += bpm
        }
        guard let motion = summarizeMotion(seconds, sampleOrderKnown: true, samples: { ($0.accelerationG, $0.rotationDPS) }),
              let cadence = motion.cadenceHz else { return nil }
        let epoch = Self(start: first.start, bpm: Double(pulse) / 5, accelerationG: motion.accelerationG,
                         rotationDPS: motion.rotationDPS, angleDegrees: motion.angleDegrees,
                         cadenceHz: cadence, recordingID: first.recordingID)
        return continuous([epoch]) ? epoch : nil
    }

    static func summarizeMotion<Rows: Collection>(_ rows: Rows, sampleOrderKnown: Bool,
        samples: (Rows.Element) -> (accelerationG: [SIMD3<Double>], rotationDPS: [SIMD3<Double>]?))
        -> (accelerationG: Double, rotationDPS: Double?, angleDegrees: Double, cadenceHz: Double?)? {
        guard rows.count == 5, let first = rows.first else { return nil }
        let gyroscope = samples(first).rotationDPS != nil
        var spin = 0.0, gravity = SIMD3<Double>.zero
        var magnitudes = [Double]()
        magnitudes.reserveCapacity(500)
        for row in rows {
            let second = samples(row)
            guard second.accelerationG.count == 100, (second.rotationDPS != nil) == gyroscope else { return nil }
            for vector in second.accelerationG {
                let magnitude = (vector * vector).sum().squareRoot()
                guard magnitude > 0, magnitude <= 16 else { return nil }
                magnitudes.append(magnitude)
                gravity += vector
            }
            if let rotation = second.rotationDPS {
                guard rotation.count == 100 else { return nil }
                for vector in rotation {
                    let squared = (vector * vector).sum()
                    guard squared <= 4000 * 4000 else { return nil }
                    spin += squared
                }
            }
        }
        let mean = magnitudes.reduce(0, +) / 500
        guard (0.75...1.35).contains(mean), (gravity * gravity).sum() > 0 else { return nil }
        for i in magnitudes.indices { magnitudes[i] -= mean }
        let energy = magnitudes.reduce(0) { $0 + $1 * $1 }
        let angle = atan2(gravity.z, hypot(gravity.x, gravity.y)) * 180 / Double.pi
        return (sqrt(energy / 500), gyroscope ? sqrt(spin / 500) : nil, angle,
                sampleOrderKnown ? rhythm(magnitudes, energy: energy) : nil)
    }

    // Dominant wrist rhythm in 0.2 Hz bins. A wrist cycle alone cannot identify a step.
    private static func rhythm(_ signal: [Double], energy: Double) -> Double {
        guard energy >= 500 * 0.03 * 0.03 else { return 0 }
        var best = 0.0, rate = 0.0
        for cycles in 3...20 {
            let coefficient = 2 * cos(2 * .pi * Double(cycles) / 500)
            var a = 0.0, b = 0.0
            for value in signal { (a, b) = (value + coefficient * a - b, a) }
            let power = a * a + b * b - coefficient * a * b
            if power > best { best = power; rate = Double(cycles) / 5 }
        }
        return 2 * best / (500 * energy) >= 0.50 ? rate : 0
    }
}
