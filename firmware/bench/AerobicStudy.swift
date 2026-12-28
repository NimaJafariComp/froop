import Foundation

// B265 · F33. Independent level-running comparison. Scope binds one wearer,
// selected MG, firmware, clocks and profile. All oxygen rates are mL/kg/min.
struct AerobicStudy {
    struct Lab: Equatable {
        enum Source { case entered, calibrationGasExchange, heldOutGasExchange }
        let id, scope: UUID
        var measured, recorded: Date
        var source: Source
        var mlPerKgMin: Double
    }

    // Reviewed personal running economy and protocol limits, frozen before exercise.
    // Eligibility includes the applicable population, profile and compatible test conditions.
    struct Calibration {
        let revision, scope, calibrationLabID: UUID
        var approved: Bool
        var frozenAt, expires: Date
        let massKg, maximalBPM, restingMLPerKgMin, netMLPerMeter: Double
        let metersPerMinute, reserveFraction, restingRMSSDMS: ClosedRange<Double>
        let minimumSeconds, maximumFixErrorMeters, maximumAbsoluteError: Double
        let minimumEfforts, refreshWeekday: Int
    }

    struct Effort {
        enum Distance {
            case measuredCourse(meters: Double)
            case phone(WorkoutRoute, preciseAuthorized: Bool)
        }
        let id, revision: UUID
        let window: DateInterval
        var acceptedAt: Date
        // Independently qualified MG signals and steady, uninterrupted level running.
        var evidence: CalibrationTimeline.Evidence
        var night: CalibrationTimeline.Night
        var restingBPM, rmssdMS: Double // Verified F46 and ordered clean NN intervals for that night.
        var pulse: RunEffort
        var distance: Distance
    }

    struct Week {
        let asOf: Date
        let nights: [CalibrationTimeline.Night] // Reconciled snapshot at refresh.
        let efforts: [Effort]
    }

    struct Estimate {
        let progress: CalibrationTimeline.Progress
        let date: Date
        let revision: UUID
        let sessions: [(id: UUID, metersPerMinute: Double, reserve: Double, mlPerKgMin: Double)]
        let mlPerKgMin: Double
    }

    struct Comparison {
        let estimate: Estimate
        let reference: Lab
        let maximumAbsoluteError: Double
        var error: Double { estimate.mlPerKgMin - reference.mlPerKgMin }
        var withinLimit: Bool { abs(error) <= maximumAbsoluteError }
    }

    let labs: [Lab]
    private(set) var estimates = [Estimate]()
    private(set) var comparisons = [Comparison]()

    // Replay each weekly snapshot from its own inputs. An entered value can stand
    // alone in lab history. No result, including a held-out one, fits the model.
    init?(scope: UUID, calendar: Calendar, through: Date, labs: [Lab], weeks: [Week], calibration: Calibration?) {
        guard through > .distantPast, through < .distantFuture else { return nil }
        var byID = [UUID: Lab](), byDate = [Date: Lab]()
        for lab in labs where lab.scope == scope && lab.recorded <= through {
            guard lab.measured > .distantPast, lab.measured <= lab.recorded,
                  lab.mlPerKgMin.isFinite, lab.mlPerKgMin > 0,
                  byID[lab.id] == nil || byID[lab.id] == lab,
                  byDate[lab.measured] == nil || byDate[lab.measured] == lab else { return nil }
            byID[lab.id] = lab
            byDate[lab.measured] = lab
        }
        self.labs = byID.values.sorted { $0.measured < $1.measured }
        guard let c = calibration, c.scope == scope, c.approved,
              let reference = byID[c.calibrationLabID], reference.source == .calibrationGasExchange,
              reference.recorded <= c.frozenAt, c.frozenAt < c.expires, c.expires <= .distantFuture,
              c.reserveFraction.lowerBound > 0, c.reserveFraction.upperBound < 1,
              c.metersPerMinute.lowerBound > 0, c.metersPerMinute.upperBound.isFinite,
              (30...220).contains(c.maximalBPM), c.minimumEfforts > 0,
              [c.massKg, c.restingMLPerKgMin, c.netMLPerMeter, c.minimumSeconds,
               c.maximumFixErrorMeters, c.maximumAbsoluteError].allSatisfy({ $0.isFinite && $0 > 0 })
        else { return }

        var last = Date.distantPast, seen = Set<UUID>()
        for week in weeks where week.asOf <= through {
            guard week.asOf > .distantPast, calendar.component(.weekday, from: week.asOf) == c.refreshWeekday,
                  let start = calendar.date(byAdding: .day, value: -7, to: week.asOf), last <= start,
                  let next = calendar.date(byAdding: .day, value: 7, to: week.asOf) else { return nil }
            last = week.asOf
            let timeline = CalibrationTimeline(asOf: week.asOf, calendar: calendar, nights: week.nights)
            let progress = timeline.progress(for: .vo2Max, evidence: .accuracyPending)
            guard progress.experimentalLabel != nil, week.asOf < c.expires, week.asOf > c.frozenAt else { continue }
            var end = start
            var sessions = [(UUID, Double, Double, Double)]()
            for effort in week.efforts.sorted(by: { $0.window.start < $1.window.start }) {
                guard effort.window.start >= start, effort.window.end <= week.asOf,
                      effort.acceptedAt <= week.asOf, effort.acceptedAt >= effort.window.end,
                      effort.revision == c.revision, effort.evidence == .available,
                      effort.window.start >= c.frozenAt, week.nights.contains(effort.night),
                      let session = Self.calculate(effort, c, timeline) else { continue }
                guard effort.window.start >= end, seen.insert(effort.id).inserted else { return nil }
                end = effort.window.end
                sessions.append((effort.id, session.speed, session.reserve, session.value))
            }
            guard sessions.count >= c.minimumEfforts else { continue }
            let mean = sessions.reduce(0.0) { $0 + $1.3 } / Double(sessions.count)
            guard mean.isFinite else { continue }
            let estimate = Estimate(progress: progress, date: week.asOf, revision: c.revision,
                                    sessions: sessions, mlPerKgMin: mean)
            estimates.append(estimate)
            // Wait for the entire prespecified window. Never choose between competing references.
            guard next <= through, next <= c.expires else { continue }
            let heldOut = self.labs.filter {
                $0.source == .heldOutGasExchange && $0.measured > week.asOf && $0.measured < next
            }
            if heldOut.count == 1 {
                comparisons.append(Comparison(estimate: estimate, reference: heldOut[0],
                                              maximumAbsoluteError: c.maximumAbsoluteError))
            }
        }
    }

    private static func calculate(_ run: Effort, _ c: Calibration, _ timeline: CalibrationTimeline)
        -> (speed: Double, reserve: Double, value: Double)? {
        let duration = run.window.duration, wake = run.night.wake
        guard run.night.kind == .recovery, !run.night.id.isEmpty, wake <= run.window.start,
              timeline.calendar.isDate(wake, inSameDayAs: run.window.start),
              timeline.credit(on: wake, for: .restingHeartRate) == .recovery,
              timeline.credit(on: wake, for: .hrv) == .recovery,
              timeline.credit(on: wake, for: .vo2Max) == .recovery,
              RecoveryStudy.Metric.restingBPM.valid(run.restingBPM),
              RecoveryStudy.Metric.rmssdMS.valid(run.rmssdMS), c.restingRMSSDMS.contains(run.rmssdMS),
              duration >= c.minimumSeconds, run.pulse.valid(active: duration), run.pulse.tracked == duration,
              let low = run.pulse.low, let high = run.pulse.high, let average = run.pulse.average,
              c.maximalBPM > run.restingBPM else { return nil }
        func fraction(_ bpm: Double) -> Double { (bpm - run.restingBPM) / (c.maximalBPM - run.restingBPM) }
        guard c.reserveFraction.contains(fraction(Double(low))), c.reserveFraction.contains(fraction(Double(high)))
        else { return nil }
        let meters: Double
        switch run.distance {
        case .measuredCourse(let length): meters = length
        case .phone(let route, let authorized):
            // Intermediate fixes retain only timestamps, so their accuracy cannot be checked.
            guard authorized, route.valid(elapsed: duration), route.coveredSeconds == duration,
                  route.points.allSatisfy({ $0.via == nil && $0.horizontalAccuracy <= c.maximumFixErrorMeters })
            else { return nil }
            meters = route.distanceMeters
        }
        let speed = meters / duration * 60, reserve = fraction(average)
        guard c.metersPerMinute.contains(speed) else { return nil }
        // Research hypothesis: fractional oxygen reserve equals fractional HR reserve.
        let value = c.restingMLPerKgMin + speed * c.netMLPerMeter / c.massKg / reserve
        guard value.isFinite, value > c.restingMLPerKgMin else { return nil }
        return (speed, reserve, value)
    }
}
