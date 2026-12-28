import Foundation

extension FeatureCheck {
    static func calibration() {
        typealias T = CalibrationTimeline
        let date = calendar.date(from: DateComponents(year: 2024, month: 3, day: 12, hour: 12))!
        func civilDay(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: offset, to: date)!
        }
        func night(_ offset: Int, recovery: Bool = true) -> T.Night {
            .init(id: "night-\(offset)", wake: civilDay(offset), kind: recovery ? .recovery : .sleep)
        }
        func timeline(_ nights: [T.Night], at offset: Int = 0, started: Date? = nil) -> T {
            T(asOf: civilDay(offset), calendar: calendar, nights: nights, started: started)
        }

        let empty = timeline([])
        precondition(empty.progress(for: .steps).phase == .unavailable)
        precondition(!empty.progress(for: .steps).canShowResult)
        precondition(empty.progress(for: .steps, evidence: .available).phase == .ready)
        let steps = empty.progress(for: .steps, evidence: .accuracyPending)
        precondition(steps.experimentalLabel == "Experimental — accuracy pending" && !steps.canShowResult)
        precondition(empty.progress(for: .steps, evidence: .available).experimentalLabel == nil)
        precondition(empty.progress(for: .hrv, evidence: .accuracyPending).experimentalLabel == nil)
        precondition(empty.progress(for: .stress, evidence: .available).phase == .personalizing)
        precondition(empty.progress(for: .stress, evidence: .available).canShowResult)
        precondition(empty.progress(for: .sleepInsights, evidence: .available).phase == .collecting)
        precondition(timeline([night(0)]).progress(for: .sleepInsights, evidence: .available).phase == .ready)

        let mixed = timeline([
            .init(id: "rejected", wake: civilDay(-5), kind: .rejected),
            .init(id: "nap", wake: civilDay(-4), kind: .nap),
            night(-3, recovery: false),
            night(-2), night(-2),
            .init(id: "excluded-hrv", wake: civilDay(-1), kind: .recovery, excluded: [.hrv]),
            .init(id: "later-today", wake: civilDay(0).addingTimeInterval(3_600), kind: .recovery),
            night(1),
        ])
        precondition(mixed.sleeps == 3 && mixed.recoveries == 2)
        let sharedID = timeline([
            .init(id: "corrected", wake: civilDay(-1), kind: .recovery),
            .init(id: "corrected", wake: civilDay(0), kind: .recovery),
        ])
        precondition(sharedID.sleeps == 0 && sharedID.recoveries == 0)
        let correction = T.Night(id: night(0).id, wake: date, kind: .nap)
        let reclassified = timeline([night(0), correction])
        precondition(reclassified.sleeps == 0 && reclassified.recoveries == 0)
        precondition(!reclassified.progress(for: .hrv, evidence: .available).canShowResult)
        precondition(reclassified.credit(on: date, for: .hrv) == .conflicting)
        precondition(mixed.credit(on: civilDay(-5), for: .hrv) == .rejected)
        precondition(mixed.credit(on: civilDay(-4), for: .hrv) == .noMainSleep)
        precondition(mixed.credit(on: civilDay(-3), for: .hrv) == .sleep)
        precondition(mixed.credit(on: civilDay(-1), for: .hrv) == .excluded)
        precondition(mixed.credit(on: civilDay(-1), for: .restingHeartRate) == .recovery)
        let sharedDay = timeline([
            night(-2),
            .init(id: "same-civil-day", wake: civilDay(-2).addingTimeInterval(-3_600), kind: .recovery),
        ])
        precondition(sharedDay.sleeps == 0 && sharedDay.recoveries == 0)
        precondition(mixed.progress(for: .hrv, evidence: .available).requirements.first?.current == 1)
        let preRecovery = mixed.progress(for: .recovery, evidence: .available)
        precondition(preRecovery.phase == .collecting && !preRecovery.canShowResult)
        precondition(preRecovery.requirements.first?.remaining == 1)
        let three = timeline((-2...0).map { night($0) })
        let candidate = T.Night(id: "candidate", wake: date, kind: .accuracyPending)
        var detection = T.Setup()
        detection.confirmed[.sleepDetection] = [.sleepDetected]
        let firstCandidate = timeline([candidate, candidate])
        let pendingSleep = firstCandidate.progress(for: .sleepDetection, evidence: .accuracyPending, setup: detection)
        precondition(pendingSleep.experimentalLabel == "Experimental — accuracy pending" && !pendingSleep.canShowResult)
        precondition(pendingSleep.requirements.map(\.current) == [0, 0])
        precondition(firstCandidate.sleeps == 0 && firstCandidate.recoveries == 0)
        precondition(firstCandidate.credit(on: date, for: .sleepDetection) == .noMainSleep)
        precondition(!firstCandidate.progress(for: .sleepDetection, evidence: .available, setup: detection).canShowResult)
        precondition(firstCandidate.progress(for: .sleepDetection, evidence: .accuracyPending).experimentalLabel == nil)
        precondition(firstCandidate.progress(for: .sleepConsistency, evidence: .accuracyPending).experimentalLabel == nil)
        var excludedCandidate = candidate
        excludedCandidate.excluded = [.sleepDetection]
        for invalid in [
            timeline([candidate], at: 1), timeline([candidate], at: -1),
            timeline([candidate], started: date.addingTimeInterval(1)), timeline([excludedCandidate]),
            timeline([candidate, .init(id: "another", wake: date, kind: .accuracyPending)]),
            timeline([candidate, .init(id: "rejected", wake: date, kind: .rejected)]),
            timeline([candidate, .init(id: candidate.id, wake: date, kind: .sleep)]),
            timeline([candidate, .init(id: "excluded", wake: date, kind: .sleep, excluded: [.sleepDetection])])
        ] {
            precondition(invalid.progress(for: .sleepDetection, evidence: .accuracyPending, setup: detection).experimentalLabel == nil)
        }
        let corrected = timeline([night(-2), night(-1), night(0),
                                  .init(id: night(0).id, wake: date, kind: .accuracyPending)])
        precondition(corrected.credit(on: date, for: .recovery) == .conflicting)
        precondition(!corrected.progress(for: .recovery, evidence: .available).canShowResult)
        precondition(timeline([night(0), candidate]).recoveries == 1)
        let uncredited = timeline([night(-2), night(-1), candidate])
        precondition(uncredited.sleeps == 2 && uncredited.recoveries == 2)
        precondition(uncredited.credit(on: date, for: .recovery) == .noMainSleep)
        precondition(!uncredited.progress(for: .recovery, evidence: .available).canShowResult)
        precondition(uncredited.progress(for: .recovery, evidence: .accuracyPending).experimentalLabel == nil)
        precondition(uncredited.progress(for: .hrv, evidence: .accuracyPending).experimentalLabel == nil)
        let experimental = three.progress(for: .recovery, evidence: .accuracyPending)
        precondition(experimental.experimentalLabel != nil && !experimental.canShowResult)
        precondition(three.progress(for: .recovery, evidence: .available).phase == .personalizing)
        precondition(three.progress(for: .recovery, evidence: .available).canShowResult)
        let four = timeline([night(-3, recovery: false)] + (-2...0).map { night($0) })
        precondition(four.progress(for: .strainTarget, evidence: .accuracyPending).experimentalLabel == nil)
        let recovery = four.progress(for: .recovery, evidence: .available)
        precondition(recovery.phase == .ready && recovery.canShowResult)
        precondition(recovery.requirements.map(\.unit) == [.recoveries, .sleeps])
        precondition(recovery.requirements.map(\.current) == [3, 4])
        precondition(!four.progress(for: .recovery).canShowResult)

        let thresholds: [(feature: T.Feature, target: Int, earlyResult: Bool)] = [
            (.healthMonitor, 7, true),
            (.skinTemperature, 7, false),
            (.calories, 14, true),
        ]
        for (feature, target, earlyResult) in thresholds {
            let nights = (1 - target...0).map { night($0) }
            let early = timeline(Array(nights.dropFirst())).progress(for: feature, evidence: .available)
            precondition(early.phase == (earlyResult ? .personalizing : .collecting))
            precondition(early.canShowResult == earlyResult && early.requirements.last?.remaining == 1)
            precondition(timeline(nights).progress(for: feature, evidence: .available).phase == .ready)
        }

        let five = timeline((-4...0).map { night($0, recovery: false) })
        precondition(five.progress(for: .sleepConsistency, evidence: .available).phase == .ready)
        let interrupted = timeline([-5, -4, -3, -1, 0].map { night($0, recovery: false) })
        let streak = interrupted.progress(for: .sleepConsistency, evidence: .available)
        precondition(streak.phase == .collecting && streak.requirements.first?.current == 2)

        let window = [-20] + Array(-12...0)
        let vo2Nights = window.map { night($0, recovery: false) }
        let vo2 = timeline(vo2Nights).progress(for: .vo2Max, evidence: .available)
        precondition(vo2.phase == .ready)
        precondition(vo2.requirements.first?.windowDays == 21 && vo2.requirements.first?.target == 14)
        let expired = timeline(vo2Nights, at: 1).progress(for: .vo2Max, evidence: .available)
        precondition(expired.phase == .collecting && expired.requirements.first?.current == 13)
        precondition(timeline(vo2Nights + [night(1, recovery: false)], at: 1)
            .progress(for: .vo2Max, evidence: .available).phase == .ready)

        let healthspanNights = (-20...1).map { night($0) }
        let eligibleAdult = T.Setup(ageInYears: 18)
        precondition(!timeline(healthspanNights).progress(for: .healthspan, evidence: .available).canShowResult)
        let healthspan = timeline(healthspanNights, started: civilDay(-89))
            .progress(for: .healthspan, evidence: .available, setup: eligibleAdult)
        precondition(healthspan.phase == .personalizing && healthspan.canShowResult)
        precondition(healthspan.requirements.first { $0.unit == .days }?.remaining == 1)
        precondition(timeline(healthspanNights, at: 1, started: civilDay(-89))
            .progress(for: .healthspan, evidence: .available, setup: eligibleAdult).phase == .ready)
        let rollingRecoveries = ([-30] + Array(-19...0)).map { night($0) }
        precondition(timeline(rollingRecoveries, started: civilDay(-90))
            .progress(for: .healthspan, evidence: .available, setup: eligibleAdult).phase == .ready)
        precondition(!timeline(rollingRecoveries, at: 1, started: civilDay(-90))
            .progress(for: .healthspan, evidence: .available, setup: eligibleAdult).canShowResult)
    }

    static func checklistCalibration() {
        typealias T = CalibrationTimeline
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 12))!
        func civilDay(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: offset, to: date)!
        }
        let timeline = T(asOf: date, calendar: calendar)
        let checklist = (1...125).map { String(format: "F%02d", $0) }
        precondition(T.Feature.allCases.map(\.rawValue) == checklist)
        precondition(T.Feature.levels.rawValue == "F119" && T.Feature.collectionStreak.rawValue == "F14")

        let withheld: [T.Evidence] = [.unverified, .expired, .ineligible, .missingSignal, .syncing, .pending]
        let nights = (0...30).map { offset in
            T.Night(id: "checklist-\(offset)", wake: civilDay(-offset), kind: .recovery, timeInBed: 18_000)
        }
        let qualified = T(asOf: date, calendar: calendar, nights: nights, started: civilDay(-90))
        var setup = T.Setup()
        setup.lifetimeRecoveries = 1_000
        setup.collectionDays = [date]
        for feature in T.Feature.allCases {
            precondition(!qualified.progress(for: feature, setup: setup).canShowResult)
            for evidence in withheld {
                let status = qualified.progress(for: feature, evidence: evidence, setup: setup)
                precondition(!status.canShowResult && status.experimentalLabel == nil &&
                             status.level == nil && status.streak == nil,
                             "Withheld evidence must hide output for \(feature.rawValue)")
            }
        }
        for id in ["F30", "F99", "F125"] {
            let status = timeline.progress(for: T.Feature(rawValue: id)!, evidence: .available)
            precondition(status.phase == .unavailable && !status.canShowResult,
                         "\(id) must remain unavailable in the December 2026 comparison")
        }

        func levels(_ recoveries: Int?) -> T.Progress {
            var setup = T.Setup()
            setup.lifetimeRecoveries = recoveries
            return timeline.progress(for: .levels, evidence: .available, setup: setup)
        }
        precondition(levels(nil).level == nil && !levels(nil).canShowResult)
        precondition(levels(-1).level == nil && !levels(-1).canShowResult)
        let boundaries = [0, 29, 30, 99, 100, 299, 300, 999, 1_000, 1_999, 2_000, 2_001]
        let statuses = boundaries.map { levels($0) }
        precondition(statuses.allSatisfy(\.canShowResult))
        precondition(statuses.map(\.level) == [
            .beginner, .beginner, .bronze, .bronze, .silver, .silver,
            .gold, .gold, .platinum, .platinum, .diamond, .diamond,
        ])
        precondition(statuses.map { $0.next?.target } == [
            30, 30, 100, 100, 300, 300, 1_000, 1_000, 2_000, 2_000, nil, nil,
        ])

        func streak(_ days: Set<Date>?) -> T.Progress {
            var setup = T.Setup()
            setup.collectionDays = days
            return timeline.progress(for: .collectionStreak, evidence: .available, setup: setup)
        }
        precondition(streak(nil).streak == nil && !streak(nil).canShowResult)
        precondition(streak([]).streak == 0 && streak([]).canShowResult)
        precondition(streak([civilDay(-2), civilDay(-1), civilDay(1)]).streak == 0)
        precondition(streak([civilDay(-4), civilDay(-2), civilDay(-1), date,
                             calendar.startOfDay(for: date), civilDay(1)]).streak == 3)

        setup.ecgOnboarded = true
        setup.screeningEnabled = true
        setup.cycleConfigured = true
        setup.lastCycleLog = date
        setup.regularCycleLogged = true
        setup.recentSymptomsLogged = true
        setup.deliveryDate = civilDay(-83)
        setup.questionnaireCompleted = true
        setup.cuffReadings = [civilDay(-2), civilDay(-1), date]
        for i in 0..<10 { setup.answers[civilDay(-i)] = i < 5 }
        func evaluate(_ feature: T.Feature) -> T.Progress {
            qualified.progress(for: feature, evidence: .available, setup: setup)
        }
        setup.confirmed[.strava] = [.partnerApproval, .acceptedSample]
        precondition(evaluate(.strava).canShowResult && !evaluate(.peloton).canShowResult)
        precondition(evaluate(.dailyOutlook).basis == .unpublished && !evaluate(.dailyOutlook).canShowResult)
        setup.confirmed[.sleepDetection] = [.sleepDetected]
        setup.confirmed[.autoDetection] = [.detectionEnabled, .detectedActivity]
        let firstNight = T(asOf: date, calendar: calendar, nights: [nights[0]])
        let sleep = firstNight.progress(for: .sleepDetection, evidence: .available, setup: setup)
        precondition(sleep.canShowResult && sleep.phase == .personalizing)
        precondition(sleep.next?.unit == .days && sleep.next?.remaining == 30)
        precondition(sleep.requirements.first?.current == 1 && sleep.requirements.first?.target == 1)
        precondition(evaluate(.sleepDetection).phase == .ready)
        let oldOnly = T(asOf: date, calendar: calendar, nights: [nights[1], nights[30]])
        precondition(!oldOnly.progress(for: .sleepDetection, evidence: .available, setup: setup).canShowResult)
        precondition(!timeline.progress(for: .sleepDetection, evidence: .available, setup: setup).canShowResult)
        precondition(timeline.progress(for: .autoDetection, evidence: .available, setup: setup).canShowResult)
        precondition(evaluate(.monthInReview).requirements.isEmpty && !evaluate(.monthInReview).canShowResult)
        precondition(evaluate(.manualSleep).canShowResult && !evaluate(.sleepStages).canShowResult)
        precondition(!evaluate(.strainTarget).canShowResult && evaluate(.strainTarget).missing == [.source(.recovery)])
        precondition(evaluate(.everydayStats).missing.contains(.audience))
        precondition(evaluate(.trainingPeaks).missing.contains(.source(.recovery)))
        precondition(evaluate(.pliability).missing.contains(.source(.recovery)))
        precondition(qualified.progress(for: .strava, evidence: .expired, setup: setup).phase == .unavailable)
        precondition(qualified.progress(for: .levels, evidence: .ineligible, setup: setup).next == nil)
        precondition(T.Feature.ecg.minimumAge == 22 && T.Feature.bloodPressure.minimumAge == 18)
        precondition(T.Feature.vo2Max.minimumAge == nil)
        setup.ageInYears = 17
        precondition(!evaluate(.healthspan).canShowResult && !evaluate(.bloodPressure).canShowResult)
        precondition(qualified.progress(for: .bloodPressure, evidence: .accuracyPending, setup: setup).experimentalLabel == nil)
        precondition(evaluate(.vo2Max).canShowResult)
        setup.ageInYears = 21
        precondition(!evaluate(.ecg).canShowResult && !evaluate(.rhythm).canShowResult)
        setup.ageInYears = 22
        precondition(evaluate(.ecg).canShowResult && evaluate(.rhythm).canShowResult)
        var incompleteCuff = setup
        incompleteCuff.cuffReadings.removeLast()
        let needsCuff = qualified.progress(for: .bloodPressure, evidence: .accuracyPending, setup: incompleteCuff)
        precondition(needsCuff.action == .cuffReading && needsCuff.experimentalLabel == nil)
        precondition(!evaluate(.afib).canShowResult && evaluate(.ecg).canShowResult)
        precondition(!evaluate(.healthspanLabs).canShowResult && evaluate(.healthspan).canShowResult)
        setup.confirmed = [:]
        // Exercise both sides of every soft dependency, including multiple gates on one row.
        for feature in T.Feature.allCases {
            let item = evaluate(feature)
            func candidate() -> T.Progress {
                qualified.progress(for: feature, evidence: .accuracyPending, setup: setup)
            }
            precondition(!candidate().canShowResult && item.experimentalLabel == nil)
            let disabled: Set<T.Feature> = [.exerciseRecognition, .healthConnect, .yearInReview2025]
            if disabled.contains(feature) {
                precondition(candidate().experimentalLabel == nil)
                continue
            }
            let required = Set(item.missing)
            setup.confirmed[feature] = required
            precondition(evaluate(feature).canShowResult, "Eligible synthetic case blocked for \(feature)")
            let pending = candidate()
            precondition((pending.experimentalLabel != nil) == feature.supportsExperimentalResult)
            precondition(!pending.canShowResult && pending.level == nil && pending.streak == nil)
            if [.afib, .rhythm, .notifications, .healthReport, .strava].contains(feature) {
                precondition(pending.phase == .unavailable && pending.experimentalLabel == nil)
            }
            for input in required {
                setup.confirmed[feature] = required.subtracting([input])
                let incomplete = evaluate(feature)
                precondition(!incomplete.canShowResult && incomplete.missing == [input])
                precondition(candidate().experimentalLabel == nil)
            }
            setup.confirmed[feature] = required
        }
        setup.deliveryDate = civilDay(-84)
        precondition(!evaluate(.pregnancy).canShowResult)
        setup.pregnancyActive = true
        setup.pregnancyDueDate = civilDay(120)
        precondition(evaluate(.pregnancy).canShowResult && !evaluate(.bloodPressure).canShowResult)
        precondition(!evaluate(.healthspan).canShowResult && !evaluate(.symptomPredictions).canShowResult)
        setup.healthspanReenabled = true
        precondition(evaluate(.healthspan).canShowResult)
        setup.pregnancyActive = false
        setup.cycleDatesUncertain = true
        precondition(evaluate(.cycleInsights).next?.unit == .cycles && !evaluate(.cycleInsights).canShowResult)
        setup.fullCycleLogged = true
        precondition(evaluate(.cycleInsights).canShowResult)
        setup.phasePredictionsSupported = false
        precondition(!evaluate(.cycleInsights).canShowResult && evaluate(.symptomPredictions).canShowResult)

        let last = calendar.date(from: DateComponents(year: 2025, month: 11, day: 30))!
        let archive = (-59...1).map { i in
            T.Night(id: "recap-\(i)", wake: calendar.date(byAdding: .day, value: i, to: last)!, kind: .recovery)
        }
        setup.confirmed[.yearInReview2025] = [.eligibleMember, .featureEnabled, .completedReport]
        func recap(_ days: Int, dropping: Int = 0) -> Bool {
            let cutoff = calendar.date(byAdding: .day, value: days, to: last)!
            return T(asOf: cutoff, calendar: calendar, nights: Array(archive.dropFirst(dropping)))
                .progress(for: .yearInReview2025, evidence: .available, setup: setup).canShowResult
        }
        precondition(!recap(8) && recap(9) && !recap(9, dropping: 1) && recap(43) && !recap(44))
        let groups = Dictionary(grouping: T.Feature.allCases) { timeline.progress(for: $0).basis }
        print("Calibration policies", groups.map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", "))
    }
}
