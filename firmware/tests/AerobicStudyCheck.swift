import Foundation

enum AerobicStudyCheck {
    static func check() {
        typealias Study = AerobicStudy
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let refresh = calendar.date(from: DateComponents(year: 2024, month: 3, day: 12, hour: 12))!
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: refresh)! }
        let scope = UUID(), revision = UUID()
        func lab(_ offset: Int, _ source: Study.Lab.Source, _ value: Double) -> Study.Lab {
            Study.Lab(id: UUID(), scope: scope, measured: day(offset), recorded: day(offset),
                      source: source, mlPerKgMin: value)
        }
        let prior = lab(-35, .calibrationGasExchange, 40)
        let entered = lab(1, .entered, 55), heldOut = lab(2, .heldOutGasExchange, 41.5)
        let labs = [entered, heldOut, prior]
        // Synthetic protocol and thresholds for arithmetic only.
        let rule = Study.Calibration(revision: revision, scope: scope, calibrationLabID: prior.id,
                                     approved: true, frozenAt: day(-30), expires: day(25),
                                     massKg: 60, maximalBPM: 180, restingMLPerKgMin: 3.5, netMLPerMeter: 8,
                                     metersPerMinute: 120...200, reserveFraction: 0.4...0.7,
                                     restingRMSSDMS: 30...80, minimumSeconds: 300, maximumFixErrorMeters: 5,
                                     maximumAbsoluteError: 2, minimumEfforts: 1, refreshWeekday: 3)
        func night(_ offset: Int) -> CalibrationTimeline.Night {
            .init(id: String(offset), wake: day(offset).addingTimeInterval(-14400),
                  kind: offset == -1 || offset == 6 ? .recovery : .sleep)
        }
        let nights = ([-20] + Array(-12...0)).map(night)
        func pulse(_ bpm: Int, gap: Bool = false) -> RunEffort {
            var effort = RunEffort(zones: nil)
            for i in 0...300 { effort.receive(bpm: bpm, elapsed: Double(i), startsSegment: gap && i == 150) }
            return effort
        }
        func run(_ offset: Int, bpm: Int = 120) -> Study.Effort {
            let window = DateInterval(start: day(offset), duration: 300)
            return .init(id: UUID(), revision: revision, window: window, acceptedAt: window.end,
                         evidence: .available, night: night(offset), restingBPM: 60, rmssdMS: 45,
                         pulse: pulse(bpm), distance: .measuredCourse(meters: 750))
        }
        let original = run(-1)
        let first = Study.Week(asOf: refresh, nights: nights, efforts: [original])
        func evaluate(_ weeks: [Study.Week] = [first], records: [Study.Lab] = labs, through: Date = day(14),
                      calibration: Study.Calibration? = rule) -> Study? {
            Study(scope: scope, calendar: calendar, through: through, labs: records,
                  weeks: weeks, calibration: calibration)
        }
        func score(_ effort: Study.Effort, history: [CalibrationTimeline.Night] = nights) -> Double? {
            evaluate([.init(asOf: refresh, nights: history, efforts: [effort])])?.estimates.first?.mlPerKgMin
        }
        let result = evaluate()!
        precondition(result.labs == [prior, entered, heldOut] && result.estimates.count == 1)
        let estimate = result.estimates[0]
        precondition(estimate.progress.experimentalLabel == "Experimental — accuracy pending")
        precondition(estimate.progress.refresh == .usuallyTuesday && estimate.mlPerKgMin == 43.5)
        precondition(estimate.sessions.first?.reserve == 0.5 && estimate.sessions.first?.metersPerMinute == 150)
        precondition(result.comparisons.count == 1 && result.comparisons[0].reference == heldOut)
        precondition(result.comparisons[0].error == 2 && result.comparisons[0].withinLimit)
        precondition(evaluate(through: refresh)?.estimates.first?.mlPerKgMin == estimate.mlPerKgMin)
        precondition(evaluate(through: day(6))?.comparisons.isEmpty == true)
        precondition(evaluate(records: labs + [lab(4, .heldOutGasExchange, 43)])?.comparisons.isEmpty == true)
        precondition(evaluate(records: labs + [heldOut])?.comparisons.count == 1)
        var later = heldOut
        later.mlPerKgMin = 50
        let difference = evaluate(records: [prior, entered, later])!.comparisons[0]
        precondition(difference.error == -6.5 && !difference.withinLimit)
        precondition(evaluate(records: labs + [later]) == nil)
        var wrong = prior
        wrong.source = .heldOutGasExchange
        precondition(evaluate(records: [wrong])?.estimates.isEmpty == true)
        wrong.source = .entered
        precondition(evaluate(records: [wrong])?.estimates.isEmpty == true)
        precondition(evaluate(records: [entered], calibration: nil)?.labs == [entered])
        precondition(evaluate(records: [entered], calibration: nil)?.estimates.isEmpty == true)
        var frozen = rule
        frozen.approved = false
        precondition(evaluate(calibration: frozen)?.estimates.isEmpty == true)
        frozen = rule
        frozen.frozenAt = refresh
        precondition(evaluate(calibration: frozen)?.estimates.isEmpty == true)
        frozen = rule
        frozen.expires = refresh
        precondition(evaluate(calibration: frozen)?.estimates.isEmpty == true)

        let short = Array(nights.dropFirst())
        precondition(score(original, history: short) == nil && score(original, history: short + [night(-21)]) == nil)
        precondition(score(original, history: short + [night(-2)]) == nil)
        precondition(score(original, history: nights + [night(-14)]) == 43.5)
        let next = Study.Week(asOf: day(7), nights: nights + (1...7).map(night), efforts: [run(6, bpm: 135)])
        precondition(evaluate([first, next])?.estimates.map(\.mlPerKgMin) == [43.5, 35.5])
        precondition(evaluate([first, first]) == nil)
        precondition(evaluate([.init(asOf: day(1), nights: nights, efforts: [original])]) == nil)
        precondition(evaluate([.init(asOf: refresh, nights: nights, efforts: [original, original])]) == nil)
        precondition(score(run(-1, bpm: 150)) == nil && score(run(-1, bpm: 90)) == nil)
        var invalid = original
        invalid.evidence = .accuracyPending
        precondition(score(invalid) == nil)
        invalid = original
        invalid.rmssdMS = .nan
        precondition(score(invalid) == nil)
        invalid = original
        invalid.pulse = pulse(120, gap: true)
        precondition(score(invalid) == nil)
        invalid = original
        invalid.night = night(-2)
        precondition(score(invalid) == nil)
        invalid = original
        invalid.acceptedAt = day(1)
        precondition(score(invalid) == nil)
        invalid = original
        invalid.distance = .measuredCourse(meters: 0)
        precondition(score(invalid) == nil)

        func phone(accuracy: Double = 4, authorized: Bool = true, gap: Bool = false,
                   bridge: Bool = false) -> Study.Effort {
            var route = WorkoutRoute()
            for i in 0...30 {
                if gap && i == 12 { route.endSegment() }
                let seconds = Double(i * 10), longitude = Double(i * 25) / 6_371_008.8 * 180 / Double.pi
                if bridge && i == 1 {
                    precondition(!route.add(elapsed: 5, latitude: 0, longitude: longitude / 2,
                                            horizontalAccuracy: 15, receivedElapsed: 5))
                    continue
                }
                precondition(route.add(elapsed: seconds, latitude: 0, longitude: longitude,
                                       horizontalAccuracy: accuracy, receivedElapsed: seconds))
            }
            if bridge { precondition(route.coveredSeconds == 300 && route.points[1].via == [5]) }
            var effort = original
            effort.distance = .phone(route, preciseAuthorized: authorized)
            return effort
        }
        precondition(abs(score(phone())! - 43.5) < 1e-10)
        precondition(score(phone(accuracy: 6)) == nil && score(phone(authorized: false)) == nil)
        precondition(score(phone(gap: true)) == nil)
        precondition(score(phone(bridge: true)) == nil)
    }
}
