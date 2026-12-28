import Foundation

enum SleepMetricsCheck {
    static func check() {
        typealias Epoch = SleepMetrics.Epoch
        let start = Date(timeIntervalSinceReferenceDate: 700_000_000)
        func span(_ lo: Int, _ hi: Int) -> DateInterval {
            DateInterval(start: start.addingTimeInterval(Double(lo)), duration: Double(hi - lo))
        }
        func row(_ lo: Int, _ hi: Int, _ score: Epoch.Score, id: Int = 7) -> Epoch {
            Epoch(recordingID: id, interval: span(lo, hi), score: score)
        }
        let bed = span(0, 600)
        typealias Night = CalibrationTimeline.Night
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        func score(_ epochs: [Epoch], _ window: DateInterval? = nil, id: Int = 7,
                   nights: [Night]? = nil, stages: Bool = true) -> SleepMetrics? {
            let interval = window ?? bed
            var setup = CalibrationTimeline.Setup()
            if stages { setup.confirmed[.restorativeSleep] = [.source(.sleepStages)] }
            return SleepMetrics(inBed: interval, selectedRecordingID: id, epochs: epochs,
                                nights: nights ?? [.init(id: "main", wake: interval.end, kind: .recovery)],
                                calendar: calendar, setup: setup)
        }

        let diary = RestWindow(kind: .main, start: start, onset: span(0, 60).end, end: bed.end,
                               zoneID: "UTC", awakeMinutes: 1)
        precondition(diary.estimatedSleep == 480 && diary.estimatedEfficiency == 0.8)
        let omitted = RestWindow(kind: .main, start: start, onset: diary.onset, end: bed.end, zoneID: "UTC")
        precondition(omitted.estimatedEfficiency == nil)
        let blank = score([], diary.interval)!
        precondition(blank.unscored == 600 && blank.efficiency == nil && blank.disturbances == nil)

        let full = [row(-60, 60, .qualified(.awake)), row(60, 180, .qualified(.deep)),
                    row(180, 210, .qualified(.awake)), row(210, 240, .qualified(.awake)),
                    row(240, 390, .qualified(.light)), row(390, 540, .qualified(.rem)),
                    row(540, 660, .qualified(.awake))]
        let night = score(full)!
        precondition(night.observedAwake == [span(0, 60), span(180, 240), span(540, 600)])
        precondition(night.disturbances == [span(180, 240)] && night.asleep == 420)
        precondition(night.unscored == 0 && night.efficiency == 0.7 && night.restorative == 270)
        precondition(night.efficiencyLabel != nil && night.restorativeLabel != nil)
        let missing = score(full, nights: [])!
        precondition(missing.efficiency == nil && missing.disturbances == nil && missing.restorative == nil)
        let asleepOnly = score(full, nights: [Night(id: "main", wake: bed.end, kind: .sleep)])!
        precondition(asleepOnly.efficiency == nil && asleepOnly.restorative == 270)
        let noStages = score(full, stages: false)!
        precondition(noStages.efficiency == 0.7 && noStages.restorative == nil && noStages.restorativeLabel == nil)
        var excluded = Night(id: "main", wake: bed.end, kind: .recovery)
        excluded.excluded = [.sleepStages]
        precondition(score(full, nights: [excluded])?.restorative == nil)
        precondition(score(full, span(90, 510), nights: [excluded])?.efficiency == nil)
        let trimmed = score(full, span(90, 510))!
        precondition(trimmed.asleep == 360 && trimmed.efficiency == 360.0 / 420 && trimmed.restorative == 210)
        precondition(score(full, span(180, 540))?.disturbances == [])
        precondition(score(full, span(60, 390))?.restorative == nil)
        precondition(score(full, span(-90, 690))?.unscored == 60)

        var unstaged = full
        unstaged[4] = row(240, 390, .asleepWithoutStage)
        precondition(score(unstaged)?.efficiency == 0.7 && score(unstaged)?.restorative == nil)
        var rejected = full
        rejected[4] = row(240, 390, .unscored)
        for input in [rejected, full.filter { $0.interval != span(240, 390) }] {
            let partial = score(input)!
            precondition(partial.unscored == 150 && partial.observedAwake == night.observedAwake)
            precondition(partial.disturbances == nil && partial.efficiency == nil && partial.restorative == nil)
        }
        let allAwake = score([row(0, 600, .qualified(.awake))])!
        precondition(allAwake.efficiency == 0 && allAwake.disturbances == [] && allAwake.restorative == nil)
        precondition(score(full, span(30, 30)) == nil && score(full.reversed()) == nil)
        precondition(score(full + [full.last!]) == nil)
        precondition(score([row(0, 330, .asleepWithoutStage), row(300, 600, .qualified(.awake))]) == nil)
        precondition(score([row(0, 600, .asleepWithoutStage, id: 8)]) == nil)
        precondition(score([], id: 0) == nil)
    }
}
