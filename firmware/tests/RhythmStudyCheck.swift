import Foundation

enum RhythmStudyCheck {
    static func check() {
        typealias Study = RhythmStudy
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func at(_ seconds: Int) -> Date { Date(timeIntervalSinceReferenceDate: Double(seconds)) }
        func study(_ authorized: Set<Study.Route> = [.ecg, .passive], age: Int = 22,
                   finished: Bool = true, setupDone: Bool = true, enabled: Bool = true,
                   notifications: Bool = true, noPriorDiagnosis: Bool = true,
                   frozen: Int = -1, asOf: Int = 200000) -> Study {
            var setup = CalibrationTimeline.Setup(ageInYears: age)
            if finished { setup.confirmed[.afib] = [.finishedECG] }
            setup.ecgOnboarded = setupDone
            setup.screeningEnabled = enabled
            return Study(authorized: authorized, reviewedProtocolFrozenAt: at(frozen),
                         monitoring: DateInterval(start: at(0), end: at(172800)), setup: setup,
                         noKnownDiagnosis: noPriorDiagnosis, notificationsEnabled: notifications,
                         calendar: calendar, asOf: at(asOf))
        }

        func row(_ t: Int, _ outcome: Study.Decision.Outcome, _ truth: Study.Adjudication.Label,
                 spot: Bool = false, duration: Int = 3600) -> Study.Window {
            let interval = DateInterval(start: at(t), duration: spot ? 30 : Double(duration))
            let id = spot ? t + 1 : 42
            let decision = Study.Decision(route: spot ? .ecg : .passive, recordingID: id, interval: interval,
                                          issued: interval.end, outcome: outcome)
            let ecg = Study.Adjudication(recordingID: id, interval: interval, reviewed: at(180000),
                                         independent: true, label: truth)
            return Study.Window(recordingID: id, interval: interval, context: spot ? .spot : .wornAtRest,
                                qualified: true, decision: decision, ecg: ecg)
        }

        let spots = [row(0, .flag, .episode(1), spot: true), row(30, .negative, .negative, spot: true),
                     row(60, .inconclusive, .episode(1), spot: true), row(90, .unreadable, .unresolved, spot: true),
                     row(120, .lowRate, .negative, spot: true), row(150, .highRate, .negative, spot: true)]
        let spot = study([.ecg], enabled: false).evaluate(.ecg, windows: spots)!
        precondition(spot.sensitivity == 0.5 && spot.trueNegatives == 1 && spot.abstentions == 4)
        precondition(spot.inconclusive == 1 && spot.poorQuality == 1 && spot.lowRate == 1 && spot.highRate == 1)
        precondition(spot.unadjudicatedSeconds == 30 && spot.comparableSeconds == 60)
        precondition(spot.notificationEligible == 0 && spot.falseAlertsPerMonitoredDay == nil)
        precondition(study([.passive]).evaluate(.ecg, windows: spots) == nil)
        precondition(study(age: 21).evaluate(.ecg, windows: spots) == nil)
        precondition(study(finished: false).evaluate(.ecg, windows: spots) == nil)
        precondition(study(setupDone: false).evaluate(.ecg, windows: spots) == nil)
        precondition(study().evaluate(.passive, windows: spots) == nil)

        var passive = [row(0, .flag, .negative), row(3600, .flag, .episode(1)),
                       row(7200, .flag, .episode(1)), row(10800, .flag, .episode(2)),
                       row(14400, .negative, .negative), row(18000, .flag, .negative),
                       row(86400, .flag, .episode(3)), row(90000, .flag, .negative)]
        passive[2].context = .wornAsleep
        passive[3].qualified = false
        passive[4].decision = nil
        passive[5].context = .ineligible
        let result = study([.passive], finished: false, setupDone: false).evaluate(.passive, windows: passive)!
        precondition(result.episodes == 3 && result.detected == 2 && result.sensitivity == 2.0 / 3)
        precondition(result.eligibleSeconds == 7 * 3600 && result.ineligibleSeconds == 3600)
        precondition(result.unobservedSeconds == 40 * 3600 && result.comparableSeconds == 5 * 3600)
        precondition(result.coverage == 5.0 / 7 && result.poorQuality == 1 && result.missing == 1)
        precondition(result.falseFlags == 2 && result.notificationEligible == 2 && result.falseAlerts == 1)
        precondition(result.falseAlertsPerMonitoredDay == 4.8)
        let muted = study(notifications: false).evaluate(.passive, windows: passive)!
        precondition(muted.notificationEligible == 0 && muted.falseAlertsPerMonitoredDay == nil)
        precondition(muted.detected == result.detected && muted.falseFlags == result.falseFlags)
        let capped = study().evaluate(.passive, windows: passive, priorNotification: at(0))!
        precondition(capped.notificationEligible == 1 && capped.falseAlerts == 0)
        precondition(study([.ecg]).evaluate(.passive, windows: passive) == nil)
        precondition(study(enabled: false).evaluate(.passive, windows: passive) == nil)
        precondition(study(noPriorDiagnosis: false).evaluate(.passive, windows: passive) == nil)
        precondition(study(age: 21).evaluate(.passive, windows: passive) == nil)
        precondition(study(frozen: 1).evaluate(.passive, windows: passive) == nil)
        precondition(study(asOf: 179999).evaluate(.passive, windows: passive) == nil)

        var late = passive
        late[0].decision?.issued = at(12000)
        precondition(study().evaluate(.passive, windows: late)?.falseAlerts == 0)
        late[0].decision?.issued = at(3599)
        precondition(study().evaluate(.passive, windows: late) == nil)
        var unknown = passive
        unknown[0].ecg = nil
        let unresolved = study().evaluate(.passive, windows: unknown)!
        precondition(unresolved.unadjudicatedSeconds == 3600 && unresolved.unresolvedAlerts == 1)
        precondition(unresolved.falseAlertsPerMonitoredDay == nil && unresolved.falseFlags == 1)
        var bad = spots[0]
        bad.qualified = false
        let rejected = study().evaluate(.ecg, windows: [bad])!
        precondition(rejected.scoredSeconds == 0 && rejected.detected == 0 && rejected.sensitivity == 0)
        bad = spots[0]
        bad.ecg?.interval = DateInterval(start: at(1), duration: 30)
        precondition(study().evaluate(.ecg, windows: [bad]) == nil)
        bad = spots[0]
        bad.ecg?.independent = false
        precondition(study().evaluate(.ecg, windows: [bad]) == nil)
        bad = spots[0]
        bad.ecg?.reviewed = at(29)
        precondition(study().evaluate(.ecg, windows: [bad]) == nil)
        bad.ecg?.reviewed = at(30)
        precondition(study().evaluate(.ecg, windows: [bad]) == nil)
        bad.ecg?.reviewed = at(31)
        precondition(study().evaluate(.ecg, windows: [bad]) != nil)
        bad = spots[0]
        bad.decision?.recordingID = 2
        precondition(study().evaluate(.ecg, windows: [bad]) == nil)
        precondition(study().evaluate(.passive, windows: [passive[0], passive[0]]) == nil)
        precondition(study().evaluate(.passive, windows: [passive[0], row(3599, .flag, .negative)]) == nil)
        precondition(study().evaluate(.passive, windows: [passive[5]])?.coverage == nil)
    }
}
