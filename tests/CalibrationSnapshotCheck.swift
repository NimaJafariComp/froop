import Foundation

@main
struct CalibrationSnapshotCheck {
    static func main() throws {
        typealias T = CalibrationTimeline
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 11))!
        let live = CalibrationSnapshot(day: now, now: now, calendar: calendar)
        precondition(live.timeline.asOf == now && !live.sample)
        precondition(live.timeline.sleeps == 0 && live.timeline.recoveries == 0)
        precondition(live.rows.count == 125 && Set(live.rows.map(\.feature.title)).count == 125)
        let explanations = T.Feature.allCases.map(\.meaning)
        precondition(Set(explanations).count == 125 && explanations.allSatisfy { !$0.isEmpty })
        precondition(live.rows.allSatisfy { $0.ringRequirement == nil })
        precondition(T.Feature(number: 0) == nil && T.Feature(number: 126) == nil)
        precondition(live.rows.filter(\.canShowResult).map(\.feature) == [.breathing])
        let vitalRoutes: [T.Feature] = [.restingHeartRate, .hrv, .respiratoryRate, .skinTemperature, .bloodOxygen]
        precondition(vitalRoutes.allSatisfy { $0.measurementRoute?.timing == .overnight })
        precondition(T.Feature.skinTemperature.measurementRoute?.input == .wristTemperature)
        precondition(T.Feature.bloodOxygen.measurementRoute?.input == .redAndInfrared)
        precondition(T.Feature.ecg.measurementRoute?.timing == .onDemand)
        precondition(T.Feature.afib.measurementRoute?.timing == .afterRecording)
        precondition(T.Feature.rhythm.measurementRoute?.timing == .periodic)
        precondition(T.Feature.bloodPressure.measurementRoute?.timing == .afterCalibration)
        precondition(T.Feature.disconnectedRecording.measurementRoute?.timing == .retrieval)
        precondition(T.Feature.journal.measurementRoute == nil)
        precondition(T.Feature.recoveryCalendar.receiptWindow == .overnight)
        let timed: Set<T.Feature> = [.hrv, .respiratoryRate, .recovery, .recoveryCalendar, .healthMonitor, .sleepStress, .stress,
                                     .stressSummary, .rhythm, .bloodPressure]
        precondition(Set(T.Feature.allCases.filter(\.usesBeatIntervals)) == timed)
        precondition(timed.allSatisfy { $0.receiptWindow != nil })
        precondition(T.Feature.disconnectedRecording.receiptWindow == .day && T.Feature.hrv.receiptWindow == .overnight)
        for feature: T.Feature in [.ecg, .steps, .autoDetection, .wear, .battery, .charging, .disconnectedRecording] {
            precondition(feature.packetWindow == .day)
        }
        for feature: T.Feature in [.skinTemperature, .bloodOxygen, .restingHeartRate, .hrv, .respiratoryRate, .bloodPressure, .sleepDetection] {
            precondition(feature.packetWindow == .overnight)
        }
        precondition(T.Feature.afib.packetWindow == nil && T.Feature.journal.packetWindow == nil)
        for feature: T.Feature in [.ecg, .afib, .skinTemperature, .bloodOxygen, .strava, .journal] {
            precondition(feature.receiptWindow == nil)
        }
        for row in live.rows where row.feature.measurementRoute != nil {
            precondition(!row.canShowResult && row.referenceOnly)
        }
        for row in live.rows where row.feature != .breathing {
            precondition(row.referenceOnly && row.phase == .unavailable)
            precondition(!row.subtitle.hasPrefix("0 of") && !row.feature.icon.isEmpty)
        }
        precondition(live.progress(.strava).group == .services)
        precondition(live.progress(.autoDetection).group == .setup)
        precondition(live.progress(.autoDetection).requirements.isEmpty)
        precondition(live.progress(.sleepDetection).requirements.map(\.target) == [1, 30])
        precondition(live.progress(.sleepDetection).subtitle.contains("Up to 30 days"))
        precondition(live.progress(.yearInReview2025).group == .unavailable)
        precondition(live.progress(.recovery).subtitle == "3 recoveries  ·  4 sleeps")
        precondition(live.progress(.vo2Max).subtitle == "14 sleeps in 21 days")
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25), (12, 18, 24)] {
            let start = calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
            let past = CalibrationSnapshot(day: start, now: now, calendar: calendar)
            let next = calendar.date(byAdding: .day, value: 1, to: start)!
            precondition(past.reportingDay == start && past.timeline.asOf < next)
            precondition(next.timeIntervalSince(past.timeline.asOf) < 0.001)
            precondition(next.timeIntervalSince(start) == Double(hours * 3600))
            precondition(!past.progress(.breathing).canShowResult)
        }
        #if DEBUG && targetEnvironment(simulator)
        func sample(_ daysAgo: Int, gaps: Bool = true) -> CalibrationSnapshot {
            CalibrationSnapshot(exampleDay: calendar.date(byAdding: .day, value: -daysAgo, to: now)!,
                                now: now, gaps: gaps, calendar: calendar)
        }
        let gaps = sample(0)
        precondition(gaps.sample && gaps.progress(.recovery).action == .checkSignal)
        let target = gaps.progress(.vo2Max).next!
        precondition(target.current == 13 && target.remaining == 1 && target.earliestNights == 2)
        precondition(target.forecast?.contains("2 more nights") == true)
        precondition(gaps.progress(.sleepConsistency).next?.current == 2)
        precondition(gaps.progress(.bloodPressure).phase == .recalibrationDue && !gaps.progress(.bloodPressure).canShowResult)
        precondition(sample(1).progress(.recovery).phase == .syncing)
        precondition(sample(3).progress(.recovery).phase == .pending)
        precondition(sample(4).progress(.recovery).canShowResult)
        precondition(sample(363, gaps: false).progress(.recovery).phase == .collecting)
        let first = sample(362, gaps: false).progress(.recovery)
        precondition(first.ringRequirement?.current == 3 && first.ringRequirement?.target == 4)
        precondition(gaps.progress(.bloodPressure).ringRequirement == nil)
        for day in [0, 1, 3] { precondition(sample(day).progress(.recovery).ringRequirement == nil) }
        precondition(first.phase == .personalizing && first.canShowResult && first.next?.remaining == 1)
        precondition(sample(361, gaps: false).progress(.recovery).phase == .ready)
        let full = sample(0, gaps: false)
        precondition(full.progress(.bloodPressure).phase == .recalibrationDue && full.progress(.bloodPressure).canShowResult)
        precondition(full.progress(.behaviorInsights, impact: true).canShowResult)
        precondition(!gaps.progress(.behaviorInsights, impact: true).canShowResult)
        precondition(full.progress(.strainTarget).canShowResult && !gaps.progress(.strainTarget).canShowResult)
        precondition(!full.progress(.strava).canShowResult)
        for feature: T.Feature in [.autoDetection, .classification, .sleepDetection] {
            precondition(full.progress(feature).canShowResult)
            precondition(gaps.progress(feature).action == .checkSignal && !gaps.progress(feature).canShowResult)
            precondition(!sample(2, gaps: false).progress(feature).canShowResult)
        }
        let replay = full.replay!
        let night = replay.sleep!
        precondition(night.asleepSeconds == 27900 && night.awake.count == 1 && night.partialDay)
        precondition(night.priorNights == 2 && night.referenceDays == 7)
        precondition(full.progress(.sleepDetection).requirements.map(\.current) == [3, 7])
        let firstNight = sample(7, gaps: false).progress(.sleepDetection)
        precondition(firstNight.requirements.map(\.current) == [1, 0])
        precondition(firstNight.ringRequirement == nil)
        precondition(firstNight.canShowResult && firstNight.phase == .personalizing)
        precondition(gaps.timeline(for: .sleepDetection).sleeps == 0)
        let early = CalibrationSnapshot(exampleDay: now, now: now.addingTimeInterval(-12000), gaps: false, calendar: calendar)
        precondition(early.replay?.sleep == nil && early.replay?.proposal == nil)
        precondition(early.timeline(for: .sleepDetection).sleeps == 2)
        let uncredited = sample(3, gaps: false)
        precondition(uncredited.replay?.sleep != nil && uncredited.replay?.proposal != nil)
        precondition(uncredited.replay?.proposal?.sport == nil)
        precondition(uncredited.timeline(for: .sleepDetection).sleeps == 1)
        let event = replay.proposal!
        let settling = CalibrationSnapshot(exampleDay: now, now: event.detectedAt.addingTimeInterval(-1), gaps: false, calendar: calendar)
        let ready = CalibrationSnapshot(exampleDay: now, now: event.detectedAt, gaps: false, calendar: calendar)
        precondition(ready.replay?.proposal == event && ready.progress(.classification).canShowResult)
        precondition(settling.replay?.proposal == nil && settling.progress(.autoDetection).referenceOnly)
        for feature: T.Feature in [.autoDetection, .classification, .sleepDetection] {
            precondition(early.progress(feature).referenceOnly && uncredited.progress(feature).referenceOnly)
        }
        precondition(event.sport == .run && event.interval.duration == 720)
        precondition(event.detectedAt.timeIntervalSince(event.interval.end) == 60)
        var detector = WorkoutDetection()
        let trim = DateInterval(start: event.interval.start.addingTimeInterval(60), end: event.interval.end)
        precondition(detector.review(event, decision: .correct(trim, .walk), at: now, in: replay.epochs))
        precondition(detector.reviews.last?.sport == .walk && detector.reviews.last?.accepted == trim)
        precondition(!detector.review(event, decision: .confirm, at: now, in: replay.epochs))
        detector = WorkoutDetection()
        precondition(detector.review(event, decision: .confirm, at: now, in: replay.epochs))
        precondition(detector.reviews.last?.accepted == event.interval)
        detector = WorkoutDetection()
        precondition(detector.review(event, decision: .dismiss, at: now, in: replay.epochs))
        precondition(detector.reviews.count == 1 && detector.reviews.last?.accepted == nil)
        print("Calibration and detector replay transitions passed")
        #endif
        print("Calibration catalog, withheld results and reporting days passed")
    }
}
