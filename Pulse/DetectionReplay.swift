#if DEBUG && targetEnvironment(simulator)
import Foundation

/// A small, dated set of synthetic five-second recordings, independent of the score and stage fixtures.
struct DetectionReplay {
    let epochs: [DetectionEpoch]
    let proposal: WorkoutDetection.Proposal?
    let sleep: SleepDetection?
    let timeline: CalibrationTimeline
    let workoutEvidence: CalibrationTimeline.Evidence
    let sportEvidence: CalibrationTimeline.Evidence
    let sleepEvidence: CalibrationTimeline.Evidence

    private struct Recording {
        let day: Date
        let observedThrough: Date
        let sleep: SleepDetection?
        let workout: [DetectionEpoch]
        let labeled: Bool

        // The annotated sample has a known overnight interval. A proposal alone earns no credit.
        var eligibleSleep: SleepDetection? {
            let reference = DateInterval(start: day.addingTimeInterval(-3600), duration: 28800)
            return labeled && sleep?.window == reference ? sleep : nil
        }
    }

    // Keep repeated SwiftUI reads from reprocessing tens of thousands of epochs.
    @MainActor private static var cache: (anchor: Date, calendar: Calendar, gaps: Bool, recordings: [Recording])?

    @MainActor
    init(anchor: Date, cutoff: Date, calendar: Calendar, gaps: Bool) {
        if Self.cache?.anchor != anchor || Self.cache?.calendar != calendar || Self.cache?.gaps != gaps {
            var recordings = [Recording]()
            for age in [7, 3, 1, 0] {
                let labeled = age != 3
                guard let day = calendar.date(byAdding: .day, value: -age, to: anchor) else { continue }
                var overnight = stride(from: -7200, to: 28800, by: 5).map { second in
                    let still = (-3600..<25200).contains(second)
                    let waking = !still || (7200..<8100).contains(second)
                    return DetectionEpoch(start: day.addingTimeInterval(Double(second)),
                                          bpm: waking ? 80 : 58, accelerationG: still ? 0.01 : 0.09,
                                          rotationDPS: nil, angleDegrees: second.isMultiple(of: 10) ? 0 : (still ? 0.2 : 15),
                                          cadenceHz: 0)
                }
                var workout = stride(from: -300, to: 780, by: 5).map { second in
                    let moving = (0..<720).contains(second)
                    return DetectionEpoch(start: day.addingTimeInterval(Double(33000 + second)),
                                          bpm: moving ? 130 : 65, accelerationG: moving ? 0.2 : 0.01,
                                          rotationDPS: moving ? 50 : 4, angleDegrees: 0, cadenceHz: moving && labeled ? 2.8 : 0)
                }
                if gaps {
                    overnight.remove(at: 1800)
                    workout.remove(at: 90)
                }
                let night = SleepDetection.main(overnight, calendar: calendar, history: recordings.compactMap(\.eligibleSleep))
                recordings.append(Recording(day: day, observedThrough: day.addingTimeInterval(28800),
                                            sleep: night, workout: workout, labeled: labeled))
            }
            Self.cache = (anchor, calendar, gaps, recordings)
        }
        let visible = (Self.cache?.recordings ?? []).filter { $0.observedThrough <= cutoff }
        let selected = visible.first { calendar.isDate($0.day, inSameDayAs: cutoff) }
        epochs = selected?.workout.filter { $0.end <= cutoff } ?? []
        proposal = WorkoutDetection().proposals(in: epochs).first
        sleep = selected?.sleep
        // Incomplete or absent samples provide no evidence of a signal failure.
        sleepEvidence = selected?.eligibleSleep != nil ? .available : (gaps && selected != nil ? .missingSignal : .unverified)
        if let selected, let end = selected.workout.last?.end, end <= cutoff {
            let reference = DateInterval(start: selected.day.addingTimeInterval(33000), duration: 720)
            let matched = selected.labeled && proposal?.interval == reference
            workoutEvidence = matched ? .available : (gaps ? .missingSignal : .unverified)
            sportEvidence = matched && proposal?.sport == .run ? .available : (gaps ? .missingSignal : .unverified)
        } else {
            workoutEvidence = .unverified
            sportEvidence = .unverified
        }
        let nights = visible.compactMap(\.eligibleSleep).enumerated().map { index, night in
            CalibrationTimeline.Night(id: "detection-\(index)", wake: night.window.end, kind: .sleep)
        }
        timeline = CalibrationTimeline(asOf: cutoff, calendar: calendar, nights: nights)
    }
}
#endif
