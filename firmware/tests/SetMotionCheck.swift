import Foundation

enum SetMotionCheck {
    static func check() {
        typealias Review = SetMotion.Review
        typealias Second = DetectionEpoch.Second
        func at(_ t: Double) -> Date { Date(timeIntervalSinceReferenceDate: t) }
        func span(_ a: Double, _ b: Double) -> DateInterval { .init(start: at(a), end: at(b)) }
        func bin(_ i: Int, id: Int = 9, worn: Bool = true, pulse: Int? = 100,
                 count: Int = 100, spin: Double = 3) -> Second {
            let active = i >= 5
            return Second(recordingID: id, start: at(Double(i)), worn: worn, bpm: active ? pulse : 70,
                          accelerationG: .init(repeating: .init(0, 0, active ? 1.25 : 1), count: count),
                          rotationDPS: .init(repeating: .init(active ? spin : 0, active ? 4 : 0, 0), count: 100))
        }
        let rest = bin(0)
        let turn = Second(recordingID: 9, start: at(1), worn: true, bpm: nil,
                          accelerationG: (1...100).map { i in
                              let angle = Double(i) * Double.pi / 200
                              return SIMD3(0, sin(angle), cos(angle))
                          }, rotationDPS: .init(repeating: .init(90, 0, 0), count: 100))
        let inputs = SetMotion.repetitionInputs(rest: rest, work: [turn])!
        precondition(inputs.count == 100 && inputs.allSatisfy { $0.count == 11 && $0[9] < 1e-10 })
        precondition(abs(inputs[99][7] - 1) < 1e-10 && inputs[99][3] == Double.pi / 2)
        precondition(inputs[99][10] == Double.pi / 2)
        let stationary = SetMotion.repetitionInputs(rest: rest, work: [bin(1)])!
        precondition(stationary[0] == [0,0,0,0,0,0,0,0,1,0,0])
        precondition(SetMotion.repetitionInputs(rest: bin(5), work: [bin(6)]) == nil)
        for bad in [bin(2), bin(1, id: 10), bin(1, worn: false), bin(1, count: 99)] {
            precondition(SetMotion.repetitionInputs(rest: rest, work: [bad]) == nil)
        }
        let invalidTime = Second(recordingID: 9, start: at(.infinity), worn: true, bpm: nil,
                                 accelerationG: rest.accelerationG, rotationDPS: rest.rotationDPS)
        precondition(SetMotion.repetitionInputs(rest: invalidTime, work: [invalidTime]) == nil)
        let linear = SetMotion.repetitionInputs(rest: bin(4), work: [bin(5, spin: 0)])!
        precondition(abs(linear[0][9] - 0.25) < 0.00001)
        precondition(SetMotion.repetitionInputs(rest: bin(4), work: [bin(5, spin: .nan)]) == nil)
        let bins = (2..<9).map { bin($0) }
        let set = StrengthSet(exercise: "Row", reps: "3", unit: .kg, weight: "20")!
        let other = set.repeated()
        let review = Review(set: set, rest: span(2, 5), work: span(5, 9), effort0To10: 7)
        var effort = RunEffort(zones: nil)
        for i in 0..<10 { effort.receive(bpm: i < 5 ? 70 : 100, elapsed: Double(i), startsSegment: false) }
        var workout = RunRecord(start: at(0), end: at(10), seconds: 10, source: .recording,
                                effort: effort, recordingIDs: [9]).labeled(.strength)
        workout.strengthSets = [other, set]
        var links = ExerciseLinks(workout: workout)
        precondition(links.set(set.id, to: review.work, current: workout, confirmed: true))
        let time = CalibrationTimeline(asOf: at(10), calendar: .init(identifier: .gregorian))
        var setup = CalibrationTimeline.Setup()
        setup.confirmed[.muscularLoad] = [.activity, .movement]
        func result(_ samples: [Second] = bins, _ rating: Review = review,
                    current: RunRecord = workout, keys: Set<String> = ["row"]) -> SetMotion? {
            SetMotion(review: rating, links: links, current: current, supportedExerciseKeys: keys,
                      seconds: samples, timeline: time, setup: setup)
        }
        precondition(result() == nil) // Unlinked set could overlap the rest.
        precondition(links.set(other.id, to: span(0, 3), current: workout, confirmed: true))
        precondition(result() == nil)
        precondition(links.set(other.id, to: span(0, 2), current: workout, confirmed: true))
        guard let summary = result() else { preconditionFailure() }
        precondition(summary.externalVolumeKgReps == 60 && summary.review.effort0To10 == 7)
        precondition(summary.rest.meanBPM == 70 && summary.rest.rotationRMSDPS == 0)
        precondition(summary.work.meanBPM == 100 && summary.work.accelerationDeviationG == 0.25)
        precondition(summary.work.rotationRMSDPS == 5 && summary.label == "Experimental — accuracy pending")
        precondition(result(keys: ["squat"]) == nil && result(Array(bins.dropLast())) == nil)
        for bad in [bin(5, id: 8), bin(5, worn: false), bin(5, pulse: nil), bin(5, count: 99),
                    bin(4), bin(5, spin: .nan), bin(5, spin: -2000), bin(5, spin: 32767 * 2000.0 / 32768)] {
            var samples = bins
            samples[3] = bad
            precondition(result(samples) == nil)
        }
        precondition(result(bins, .init(set: set, rest: span(2, 4), work: review.work, effort0To10: nil)) == nil)
        precondition(result(bins, .init(set: set, rest: review.rest, work: review.work, effort0To10: 11)) == nil)
        var edited = workout
        edited.strengthSets = [other, StrengthSet(id: set.id, exercise: "Row", reps: "3", unit: .kg, weight: "25")!]
        precondition(result(current: edited) == nil)
        var revised = ExerciseLinks(workout: edited)
        precondition(revised.set(other.id, to: span(0, 2), current: edited, confirmed: true))
        precondition(revised.set(set.id, to: review.work, current: edited, confirmed: true))
        let heavier = SetMotion(review: .init(set: edited.strengthSets![1], rest: review.rest,
                                              work: review.work, effort0To10: nil),
                                links: revised, current: edited, supportedExerciseKeys: ["row"],
                                seconds: bins, timeline: time, setup: setup)
        precondition(heavier?.externalVolumeKgReps == 75 && heavier?.review.effort0To10 == nil)
        precondition(heavier?.work.rotationRMSDPS == summary.work.rotationRMSDPS)
        precondition(links.set(set.id, to: span(5, 10), current: workout, confirmed: true))
        precondition(result() == nil)
        precondition(links.set(set.id, to: review.work, current: workout, confirmed: true))
        setup.confirmed[.muscularLoad] = [.activity]
        precondition(result() == nil)
    }
}
