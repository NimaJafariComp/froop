import Foundation

// B246 · F27. The reviewer supplies the set, preceding rest and optional effort.
// The caller supplies calibrated MG seconds on the same clock as these labels.
struct SetMotion {
    struct Review {
        let set: StrengthSet
        let rest, work: DateInterval
        let effort0To10: Int?
    }

    struct Window {
        let meanBPM, accelerationDeviationG, rotationRMSDPS: Double
    }

    let review: Review
    let recordingID: Int
    let rest, work: Window
    let externalVolumeKgReps: Decimal
    let label: String

    init?(review: Review, links: ExerciseLinks, current: RunRecord, supportedExerciseKeys: Set<String>,
          seconds: [DetectionEpoch.Second], timeline: CalibrationTimeline, setup: CalibrationTimeline.Setup) {
        guard current == links.workout, current.valid, current.end <= timeline.asOf,
              let sets = current.strengthSets, sets.contains(review.set), links.bySet.count == sets.count,
              links.bySet[review.set.id] == review.work, supportedExerciseKeys.contains(review.set.key),
              review.set.kilograms != nil, review.effort0To10.map({ (0...10).contains($0) }) ?? true,
              review.rest.start >= current.start, review.rest.end == review.work.start,
              !links.bySet.values.contains(where: { $0.start < review.rest.end && review.rest.start < $0.end }),
              let split = Int(exactly: review.rest.duration), split > 0, split < seconds.count,
              Double(seconds.count - split) == review.work.duration,
              let first = seconds.first, first.recordingID > 0,
              current.timerArchive?.recording == Int64(first.recordingID) ||
                current.recordingIDs?.contains(Int64(first.recordingID)) == true,
              let label = timeline.progress(for: .muscularLoad, evidence: .accuracyPending,
                                            setup: setup).experimentalLabel else { return nil }

        func summarize(_ rows: ArraySlice<DetectionEpoch.Second>) -> Window? {
            var pulse = 0.0, deviation = 0.0, spin = 0.0
            for i in rows.indices {
                let row = rows[i]
                guard row.recordingID == first.recordingID, row.worn,
                      row.start == review.rest.start.addingTimeInterval(Double(i)),
                      let bpm = row.bpm, (25...250).contains(bpm), row.accelerationG.count == 100,
                      let gyro = row.rotationDPS, gyro.count == 100 else { return nil }
                pulse += Double(bpm)
                for (a, g) in zip(row.accelerationG, gyro) {
                    // B207 full-scale ranges. Exclude both signed Int16 rails.
                    guard (0..<3).allSatisfy({
                        a[$0] > -8 && a[$0] < 32767 / 4096.0 &&
                        g[$0] > -2000 && g[$0] < 32767 * 2000.0 / 32768
                    }) else { return nil }
                    let magnitude = (a * a).sum().squareRoot()
                    guard magnitude > 0 else { return nil }
                    let offset = magnitude - 1
                    deviation += offset * offset
                    spin += (g * g).sum()
                }
            }
            let count = Double(rows.count) * 100
            return Window(meanBPM: pulse / Double(rows.count), accelerationDeviationG: (deviation / count).squareRoot(),
                          rotationRMSDPS: (spin / count).squareRoot())
        }
        guard let rest = summarize(seconds[..<split]), let work = summarize(seconds[split...]) else { return nil }
        self.review = review
        recordingID = first.recordingID
        self.rest = rest
        self.work = work
        externalVolumeKgReps = StrengthTotals([review.set]).volume
        self.label = label
    }
}

// B408. Offline comparison at the 100 Hz source rate. Caller supplies aligned,
// calibrated right-handed axes and one independently labeled stationary second.
// No model, resampling, exercise classification or repetition count.
extension SetMotion {
    static func repetitionInputs(rest: DetectionEpoch.Second, work: [DetectionEpoch.Second]) -> [[Double]]? {
        typealias V = SIMD3<Double>
        func length(_ v: V) -> Double { (v * v).sum().squareRoot() }
        func cross(_ a: V, _ b: V) -> V {
            V(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
        }
        guard rest.recordingID > 0, rest.start >= .distantPast, rest.start < .distantFuture,
              rest.worn, rest.accelerationG.count == 100,
              let still = rest.rotationDPS, still.count == 100, !work.isEmpty else { return nil }
        let mean = rest.accelerationG.reduce(V.zero, +) / 100
        guard (0.95...1.05).contains(length(mean)),
              rest.accelerationG.allSatisfy({ length($0 - mean) <= 0.05 }),
              still.allSatisfy({ length($0) <= 5 }) else { return nil }
        var gravity = mean / length(mean)
        var features = [[Double]]()
        for (i, second) in work.enumerated() {
            guard second.recordingID == rest.recordingID, second.worn, second.start < .distantFuture,
                  second.start == rest.start.addingTimeInterval(Double(i + 1)),
                  second.accelerationG.count == 100, let gyro = second.rotationDPS,
                  gyro.count == 100 else { return nil }
            for (a, g) in zip(second.accelerationG, gyro) {
                guard (0..<3).allSatisfy({
                    a[$0] > -8 && a[$0] < 32767 / 4096.0 &&
                    g[$0] > -2000 && g[$0] < 32767 * 2000.0 / 32768
                }), length(a) > 0 else { return nil }
                let omega = g * (Double.pi / 180)
                let speed = length(omega)
                // Transport the fixed gravity direction into the rotating sensor frame.
                if speed > 0 {
                    let axis = omega / speed, angle = speed / 100
                    let turn = cross(axis, gravity)
                    gravity = gravity - turn * sin(angle) + cross(axis, turn) * (1 - cos(angle))
                }
                // Gentle correction only near 1 g. Dynamic acceleration can still bias it.
                if abs(length(a) - 1) <= 0.05 { gravity += (a / length(a) - gravity) * 0.01 }
                gravity /= length(gravity)
                let user = a - gravity
                features.append([user.x, user.y, user.z, omega.x, omega.y, omega.z,
                                 gravity.x, gravity.y, gravity.z, length(user), speed])
            }
        }
        return features
    }
}
