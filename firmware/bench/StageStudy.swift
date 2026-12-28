import Foundation

/// B263 · F38. Offline experimental comparator only. A candidate never grants
/// SleepMetrics qualification, processed sleep credit or a restorative duration.
struct StageStudy {
    typealias Stage = SleepTimeline.Stage

    enum PSG {
        case wake, n1, n2, n3, rem, unscored

        var stage: Stage? {
            switch self {
            case .wake: .awake
            case .n1, .n2: .light
            case .n3: .deep
            case .rem: .rem
            case .unscored: nil
            }
        }
    }

    // Freeze before the split. The scales and distance limits are study inputs,
    // not probabilities or published physiological cutoffs.
    struct Parameters {
        var reviewedVersion: String
        var motionScaleG, variationScaleMS: Double
        var minimumPerClass: Int
        var maximumDistance, minimumMargin: Double
    }

    struct Epoch {
        var recordingID: Int
        var start: Date
        var reference: PSG
        var motion: [DetectionEpoch]
        var cleanOptical: Bool
        // Verified beat boundaries in ms relative to start on this same worn MG.
        // Include only the single bracketing beat on either side if needed.
        var beatsMS: [Int]

        fileprivate func features() -> SIMD2<Double>? {
            guard cleanOptical, motion.count == 6, motion.first?.start == start,
                  DetectionEpoch.continuous(motion), beatsMS.count >= 3,
                  let first = beatsMS.first, (-2000...0).contains(first), beatsMS[1] > 0,
                  let last = beatsMS.last, (30000...32000).contains(last),
                  beatsMS[beatsMS.count - 2] < 30000 else { return nil }
            var previous: Double?
            var squares = 0.0, pairs = 0
            for (a, b) in zip(beatsMS, beatsMS.dropFirst()) {
                guard (-2000...32000).contains(b), (300...2000).contains(b - a) else { return nil }
                guard a >= 0, b <= 30000 else { continue }
                let ms = Double(b - a)
                if let previous {
                    squares += (ms - previous) * (ms - previous)
                    pairs += 1
                }
                previous = ms
            }
            guard pairs > 0 else { return nil }
            // Short-window variation is a model input only, never nightly HRV.
            return SIMD2(motion.reduce(0) { $0 + $1.accelerationG } / 6, sqrt(squares / Double(pairs)))
        }
    }

    struct Night {
        var participant, recordingID: Int
        var sleep: CalibrationTimeline.Night // Reconciled main sleep with globally unique night ID.
        var setup: CalibrationTimeline.Setup
        var start: Date
        var blindedPSGReviewed: Bool
        var epochs: [Epoch] // Ordered 30 s grid. Supply unscored references and empty signals explicitly.

        fileprivate var valid: Bool {
            guard participant > 0, recordingID > 0, !sleep.id.isEmpty,
                  sleep.kind == .sleep || sleep.kind == .recovery, !sleep.excluded.contains(.sleepStages),
                  start >= .distantPast, sleep.wake <= .distantFuture, !epochs.isEmpty,
                  sleep.timeInBed.map({ $0 == sleep.wake.timeIntervalSince(start) }) ?? true,
                  sleep.wake.timeIntervalSince(start) == Double(epochs.count) * 30 else { return false }
            return epochs.enumerated().allSatisfy { index, epoch in
                epoch.recordingID == recordingID && epoch.start == start.addingTimeInterval(Double(index) * 30) &&
                epoch.motion.allSatisfy { $0.recordingID == recordingID }
            }
        }

        fileprivate var label: String? {
            let timeline = CalibrationTimeline(asOf: sleep.wake, calendar: Calendar(identifier: .gregorian), nights: [sleep])
            return timeline.progress(for: .sleepStages, evidence: .accuracyPending, setup: setup).experimentalLabel
        }
    }

    struct Comparison {
        let nightID: String
        let label: String?
        let candidates: [Stage?]
        var unscoredSeconds: TimeInterval { Double(candidates.filter { $0 == nil }.count) * 30 }

        func fractionOfSleep(_ stage: Stage) -> Double? {
            guard stage != .awake, unscoredSeconds == 0 else { return nil }
            let asleep = candidates.filter { $0 != .awake }.count
            return asleep > 0 ? Double(candidates.filter { $0 == stage }.count) / Double(asleep) : nil
        }
    }

    struct Errors {
        var predictions = [Stage: Int]()
        var abstentions = 0
        var support: Int { predictions.values.reduce(abstentions, +) }
    }

    let parameters: Parameters
    let trainingCounts: [Stage: Int]
    private let centers: [Stage: SIMD2<Double>]
    private let participants, recordings: Set<Int>
    private let nightIDs: Set<String>
    private(set) var comparisons = [Comparison]()
    private(set) var byReference = [Stage: Errors]()
    private(set) var unscoredReferenceSeconds: TimeInterval = 0

    // Include abstentions in the reference denominator. A missing class has no recall.
    func recall(_ stage: Stage) -> Double? {
        guard let row = byReference[stage] else { return nil }
        return Double(row.predictions[stage, default: 0]) / Double(row.support)
    }

    var balancedAccuracy: Double? {
        let recalls = Stage.allCases.compactMap(recall)
        return recalls.count == Stage.allCases.count ? recalls.reduce(0, +) / Double(recalls.count) : nil
    }

    init?(training: [Night], heldOut: [Night], parameters rule: Parameters) {
        let nights = training + heldOut
        guard !rule.reviewedVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              rule.minimumPerClass > 0,
              [rule.motionScaleG, rule.variationScaleMS, rule.maximumDistance, rule.minimumMargin]
                .allSatisfy({ $0.isFinite && $0 > 0 }),
              nights.allSatisfy({ $0.valid && $0.blindedPSGReviewed && $0.label != nil }),
              Set(nights.map(\.sleep.id)).count == nights.count,
              Set(nights.map(\.recordingID)).count == nights.count,
              Set(training.map(\.participant)).isDisjoint(with: heldOut.map(\.participant)) else { return nil }

        var centers = [Stage: SIMD2<Double>]()
        var counts = [Stage: Int]()
        for night in training {
            for epoch in night.epochs {
                guard let stage = epoch.reference.stage, let point = epoch.features() else { continue }
                centers[stage, default: .zero] += point
                counts[stage, default: 0] += 1
            }
        }
        for stage in Stage.allCases {
            guard let count = counts[stage], count >= rule.minimumPerClass else { return nil }
            centers[stage]! /= Double(count)
        }

        parameters = rule
        trainingCounts = counts
        self.centers = centers
        participants = Set(nights.map(\.participant))
        recordings = Set(nights.map(\.recordingID))
        nightIDs = Set(nights.map(\.sleep.id))
        for night in heldOut {
            let result = predictNight(night)
            comparisons.append(result)
            for (epoch, prediction) in zip(night.epochs, result.candidates) {
                guard let stage = epoch.reference.stage else { unscoredReferenceSeconds += 30; continue }
                if let prediction {
                    byReference[stage, default: Errors()].predictions[prediction, default: 0] += 1
                } else {
                    byReference[stage, default: Errors()].abstentions += 1
                }
            }
        }
    }

    // Fresh unlabelled nights never enter the fit or its validation denominators.
    func candidate(for night: Night) -> Comparison? {
        guard night.valid, night.label != nil, !night.blindedPSGReviewed,
              night.epochs.allSatisfy({ $0.reference == .unscored }),
              !participants.contains(night.participant), !recordings.contains(night.recordingID),
              !nightIDs.contains(night.sleep.id) else { return nil }
        return predictNight(night)
    }

    private func predictNight(_ night: Night) -> Comparison {
        let rule = parameters
        func predict(_ point: SIMD2<Double>) -> Stage? {
            let distances = centers.map { stage, center in
                let delta = (point - center) / SIMD2(rule.motionScaleG, rule.variationScaleMS)
                return (stage, hypot(delta.x, delta.y))
            }.sorted { $0.1 < $1.1 }
            guard distances[0].1 <= rule.maximumDistance, distances[1].1.isFinite,
                  distances[1].1 - distances[0].1 >= rule.minimumMargin else { return nil }
            return distances[0].0
        }

        let candidates = night.epochs.map { $0.features().flatMap(predict) }
        let label = candidates.contains(where: { $0 != nil }) ? night.label : nil
        return Comparison(nightID: night.sleep.id, label: label, candidates: candidates)
    }
}
