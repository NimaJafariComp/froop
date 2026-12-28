import Foundation

extension FeatureCheck {
    static func stageStudy() {
        typealias Study = StageStudy
        let rule = Study.Parameters(reviewedVersion: "synthetic", motionScaleG: 0.01, variationScaleMS: 100,
                                    minimumPerClass: 1, maximumDistance: 2, minimumMargin: 0.5)

        // Deliberately identical BPM. Only motion and optical interval variation separate these fixtures.
        func night(_ id: Int, _ labels: [Study.PSG]) -> Study.Night {
            let start = Date(timeIntervalSinceReferenceDate: Double(id * 86400))
            let epochs = labels.enumerated().map { index, label in
                let time = start.addingTimeInterval(Double(index * 30))
                let motion = (0..<6).map { i in
                    DetectionEpoch(start: time.addingTimeInterval(Double(i * 5)), bpm: 60,
                                   accelerationG: label == .wake ? 0.05 : 0.01, rotationDPS: nil,
                                   angleDegrees: 0, cadenceHz: 0, recordingID: id)
                }
                let offset = label == .rem ? 200 : label == .n3 ? 100 : 0
                let beats = (0...30).map { $0 * 1000 + ($0.isMultiple(of: 2) ? 0 : offset) }
                return Study.Epoch(recordingID: id, start: time, reference: label, motion: motion, cleanOptical: true, beatsMS: beats)
            }
            let wake = start.addingTimeInterval(Double(labels.count * 30))
            var setup = CalibrationTimeline.Setup()
            setup.confirmed[.sleepStages] = [.processedSleep]
            return Study.Night(participant: id, recordingID: id, sleep: .init(id: "n\(id)", wake: wake, kind: .sleep),
                               setup: setup, start: start, blindedPSGReviewed: true, epochs: epochs)
        }

        let train = night(1, [.wake, .n1, .n2, .n3, .rem, .unscored])
        let test = night(2, [.wake, .n1, .n2, .n3, .rem])
        func run(_ validation: Study.Night, training: Study.Night = train,
                 parameters: Study.Parameters = rule) -> Study? {
            Study(training: [training], heldOut: [validation], parameters: parameters)
        }
        let complete = run(test)!
        let result = complete.comparisons[0]
        precondition(complete.trainingCounts == [.awake: 1, .light: 2, .deep: 1, .rem: 1])
        precondition(complete.balancedAccuracy == 1 && result.unscoredSeconds == 0)
        precondition(result.candidates == [.awake, .light, .light, .deep, .rem])
        precondition(result.fractionOfSleep(.awake) == nil && result.fractionOfSleep(.light) == 0.5)
        precondition(result.fractionOfSleep(.rem) == 0.25 && result.fractionOfSleep(.deep) == 0.25)

        // Changing held-out labels changes the comparison only. A missing reference
        // neither vetoes a candidate nor adds a correct or incorrect classification.
        var relabeled = test
        relabeled.epochs[1].reference = .n3
        relabeled.epochs[2].reference = .unscored
        let errors = run(relabeled)!
        precondition(errors.comparisons[0].candidates == result.candidates)
        precondition(errors.unscoredReferenceSeconds == 30 && errors.recall(.deep) == 0.5)
        precondition(errors.byReference[.deep]?.predictions[.light] == 1)
        precondition(errors.recall(.light) == nil && errors.balancedAccuracy == nil)

        var gaps = test
        gaps.epochs[1].cleanOptical = false
        gaps.epochs[3].motion.removeFirst()
        let partial = run(gaps)!
        precondition(partial.byReference[.light]?.abstentions == 1 && partial.recall(.light) == 0.5)
        precondition(partial.recall(.deep) == 0 && partial.balancedAccuracy == 0.625)
        precondition(partial.comparisons[0].unscoredSeconds == 60)
        precondition(partial.comparisons[0].fractionOfSleep(.rem) == nil)

        var invalid = test
        invalid.epochs[0].beatsMS[3] = .max
        invalid.epochs[1].beatsMS.removeLast()
        invalid.epochs[2].beatsMS = []
        invalid.epochs[3].beatsMS[5] = invalid.epochs[3].beatsMS[4]
        invalid.epochs[4].motion[0] = invalid.epochs[3].motion[0]
        precondition(run(invalid)?.comparisons[0].unscoredSeconds == 150)
        precondition(run(invalid)?.balancedAccuracy == 0)
        var uncertain = test
        for i in 0..<2 {
            let epoch = uncertain.epochs[i]
            uncertain.epochs[i].motion = epoch.motion.map {
                DetectionEpoch(start: $0.start, bpm: 60, accelerationG: i == 0 ? 0.03 : 0.3,
                               rotationDPS: nil, angleDegrees: 0, cadenceHz: 0, recordingID: 2)
            }
        }
        precondition(run(uncertain)?.comparisons[0].candidates == [nil, nil, .light, .deep, .rem])

        let fitted = Study(training: [train], heldOut: [], parameters: rule)!
        precondition(fitted.balancedAccuracy == nil && fitted.comparisons.isEmpty)
        var fresh = night(3, [.wake, .n1, .n2, .n3, .rem])
        fresh.blindedPSGReviewed = false
        precondition(fitted.candidate(for: fresh) == nil)
        for i in fresh.epochs.indices { fresh.epochs[i].reference = .unscored }
        precondition(fitted.candidate(for: fresh)?.candidates == result.candidates)
        precondition(complete.candidate(for: fresh)?.label == "Experimental — accuracy pending")
        precondition(complete.unscoredReferenceSeconds == 0 && complete.comparisons.count == 1)
        fresh.participant = test.participant
        precondition(complete.candidate(for: fresh) == nil)
        fresh.participant = train.participant
        precondition(complete.candidate(for: fresh) == nil)
        fresh.participant = 3
        for i in fresh.epochs.indices { fresh.epochs[i].cleanOptical = false }
        precondition(complete.candidate(for: fresh)?.unscoredSeconds == 150)
        precondition(complete.candidate(for: fresh)?.label == nil)
        fresh.setup = .init()
        precondition(complete.candidate(for: fresh) == nil)

        var bad = test
        bad.sleep.timeInBed = 8 * 3600
        precondition(run(bad) == nil)
        bad = test
        bad.sleep.timeInBed = test.sleep.wake.timeIntervalSince(test.start)
        precondition(run(bad) != nil)
        bad = test
        bad.participant = train.participant
        precondition(run(bad) == nil)
        bad = test
        bad.sleep = .init(id: train.sleep.id, wake: test.sleep.wake, kind: .sleep)
        precondition(run(bad) == nil)
        bad = test
        bad.blindedPSGReviewed = false
        precondition(run(bad) == nil)
        bad = test
        bad.sleep.excluded = [.sleepStages]
        precondition(run(bad) == nil)
        bad = test
        bad.epochs[0].motion[0].recordingID = train.recordingID
        precondition(run(bad) == nil)
        bad = test
        bad.epochs.remove(at: 1)
        precondition(run(bad) == nil)
        bad = test
        bad.epochs[0].start.addTimeInterval(1)
        precondition(run(bad) == nil)
        var deficient = train
        deficient.epochs[4].cleanOptical = false
        precondition(run(test, training: deficient) == nil)
        var invalidRule = rule
        invalidRule.minimumPerClass = 2
        precondition(run(test, parameters: invalidRule) == nil)
        invalidRule = rule
        invalidRule.motionScaleG = .nan
        precondition(run(test, parameters: invalidRule) == nil)
        invalidRule = rule
        invalidRule.minimumMargin = 0
        precondition(run(test, parameters: invalidRule) == nil)
        invalidRule = rule
        invalidRule.reviewedVersion = " "
        precondition(run(test, parameters: invalidRule) == nil)
    }
}
