import Foundation

/// B228 · F39/F112. Recompute from the selected MG after every bed-window edit.
/// Diary estimates stay on RestWindow. A SleepDetection proposal is not a scored epoch.
struct SleepMetrics {
    struct Epoch {
        enum Score {
            case unscored // Includes poor contact, missing clock alignment and rejected predictions.
            case asleepWithoutStage // Qualified sleep/wake only.
            case qualified(SleepTimeline.Stage)
        }

        let recordingID: Int
        let interval: DateInterval
        let score: Score
    }

    let inBed: DateInterval
    let unscored: TimeInterval
    let observedAwake: [DateInterval]
    let restorative: TimeInterval?
    let efficiencyLabel: String?
    let restorativeLabel: String?

    var asleep: TimeInterval? {
        guard efficiencyLabel != nil else { return nil }
        return inBed.duration - observedAwake.reduce(0) { $0 + $1.duration }
    }

    var efficiency: Double? { asleep.map { $0 / inBed.duration } }

    var disturbances: [DateInterval]? {
        guard efficiencyLabel != nil else { return nil }
        return observedAwake.filter { $0.start > inBed.start && $0.end < inBed.end }
    }

    init?(inBed: DateInterval, selectedRecordingID: Int, epochs: [Epoch],
          nights: [CalibrationTimeline.Night], calendar: Calendar, setup: CalibrationTimeline.Setup) {
        guard selectedRecordingID > 0, inBed.duration.isFinite, inBed.duration > 0,
              inBed.start > .distantPast, inBed.end < .distantFuture else { return nil }
        var previousEnd = Date.distantPast
        var cursor = inBed.start
        var gaps: TimeInterval = 0
        var wakes = [DateInterval]()
        var stages = [SleepTimeline.Span]()
        for epoch in epochs {
            let interval = epoch.interval
            guard epoch.recordingID == selectedRecordingID, interval.duration.isFinite, interval.duration > 0,
                  interval.start >= previousEnd, interval.end < .distantFuture else { return nil }
            previousEnd = interval.end
            guard let part = interval.intersection(with: inBed), part.duration > 0 else { continue }
            // Leave the cursor in place across explicit and implicit unscored time.
            switch epoch.score {
            case .unscored: continue
            case .asleepWithoutStage: break
            case .qualified(let stage):
                stages.append(.init(stage: stage, interval: part))
                if stage == .awake {
                    if let last = wakes.last, last.end == part.start {
                        wakes[wakes.count - 1] = DateInterval(start: last.start, end: part.end)
                    } else {
                        wakes.append(part)
                    }
                }
            }
            gaps += part.start.timeIntervalSince(cursor)
            cursor = part.end
        }
        self.inBed = inBed
        unscored = gaps + inBed.end.timeIntervalSince(cursor)
        observedAwake = wakes
        // Reconcile the edited wake instant before granting credit for this bed window.
        let timeline = CalibrationTimeline(asOf: inBed.end, calendar: calendar, nights: nights)
        let matched = nights.contains { !$0.id.isEmpty && $0.wake == inBed.end &&
            ($0.kind == .sleep || $0.kind == .recovery) }
        efficiencyLabel = matched && unscored == 0
            ? timeline.progress(for: .sleepEfficiency, evidence: .accuracyPending).experimentalLabel : nil
        let stageCredit = timeline.credit(on: inBed.end, for: .sleepStages)
        let restorativeCredit = timeline.credit(on: inBed.end, for: .restorativeSleep)
        if matched, unscored == 0, stageCredit == .sleep || stageCredit == .recovery,
           restorativeCredit == .sleep || restorativeCredit == .recovery,
           let duration = SleepTimeline(window: inBed, spans: stages)?.restorative,
           let label = timeline.progress(for: .restorativeSleep, evidence: .accuracyPending,
                                         setup: setup).experimentalLabel {
            restorative = duration
            restorativeLabel = label
        } else {
            restorative = nil
            restorativeLabel = nil
        }
    }
}
