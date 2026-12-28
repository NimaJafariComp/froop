import Foundation

// B314 · F100/F101. Review only. Scope names are local choices, not provider API tokens.
struct SessionExchange {
    enum Partner: String {
        case hyperice = "Hyperice", cronometer = "Cronometer"
        var feature: CalibrationTimeline.Feature { self == .hyperice ? .hyperice : .cronometer }
    }
    struct Connection {
        let scope, account: UUID
        let partner: Partner
        var grant: ServiceGrant
        var health: ServiceGrant? // Hyperice requires both sides of the Apple Health bridge.
        var evidence: CalibrationTimeline.Evidence
    }
    struct Session {
        enum Equipment { case hypervolt, normatec }
        enum Origin { case hyperice, local, other }
        let scope, account: UUID
        var healthID: String
        var origin: Origin
        var equipment: Equipment
        var interval: DateInterval
    }

    let context: RecoveryStudy
    let account: UUID
    var link: Connection
    let workouts: (scope: UUID, log: WorkoutReconciliation)

    private func allowed(_ field: String, since start: Date) -> Bool {
        let now = context.asOf
        guard link.scope == context.scope, link.account == account, link.evidence == .available,
              now < .distantFuture, start > .distantPast, start >= link.grant.issued,
              link.grant.access(for: link.partner.rawValue, scope: field, at: now) != nil else { return false }
        if link.partner == .cronometer { return true }
        return link.health.map { start >= $0.issued && $0.access(for: "Apple Health", scope: field, at: now) != nil } == true
    }

    // Match the exact Health record. A generic sport or coincident interval cannot identify equipment.
    func assisted(_ sessions: [Session]) -> [WorkoutReconciliation.ID: Session]? {
        guard link.partner == .hyperice, workouts.scope == context.scope, !sessions.isEmpty else { return nil }
        var result = [WorkoutReconciliation.ID: Session]()
        let overlaps = workouts.log.overlaps
        for row in sessions {
            let id = WorkoutReconciliation.ID(source: .imported(.health), key: row.healthID)
            guard row.origin == .hyperice, row.scope == context.scope, row.account == account,
                  allowed("sessions.read", since: row.interval.start), row.interval.end <= context.asOf,
                  let match = workouts.log.sessions[id], match.members.count == 1, match.interval == row.interval,
                  overlaps[id] == nil, result.updateValue(row, forKey: id) == nil else { return nil }
        }
        var setup = CalibrationTimeline.Setup()
        setup.confirmed[.hyperice] = [.partnerApproval, .acceptedSample]
        let timeline = CalibrationTimeline(asOf: context.asOf, calendar: context.calendar)
        return timeline.progress(for: .hyperice, evidence: link.evidence, setup: setup).canShowResult ? result : nil
    }

    struct Exercise {
        let scope: UUID
        var workout: WorkoutReconciliation.Revision
        var evidence: CalibrationTimeline.Evidence
        var energy: EnergyStudy.Energy? // Evidence covers this exact workout and any supplied interval totals.
    }
    enum Field: String {
        case exercise, sleepSeconds, recoveryPercent, restingBPM, rmssdMS, oxygenPercent, skinCelsius, breathsPerMinute
    }
    struct ID: Hashable {
        enum Source: Hashable { case night(String), workout(WorkoutReconciliation.ID) }
        let scope, account: UUID
        let partner: Partner
        let source: Source
        let field: Field
        let interval: DateInterval
        let day: Date
    }
    enum Value: Equatable {
        case measurement(Double)
        case exercise(WorkoutSport, netKcal: Double?)
    }

    // Post-grant only. WHOOP and Cronometer disagree on historical sync and the sleep field.
    func preview(_ recovery: RecoveryStudy.Recovery, readings: RecoveryStudy.Observation,
                 sleep: (scope: UUID, cycle: SleepNeed.Cycle, seconds: HealthMonitor.Reading)? = nil,
                 exercises: [Exercise], sent: Set<ID>) -> [ID: Value] {
        let now = context.asOf, calendar = context.calendar, feature = link.partner.feature
        guard now > .distantPast, now < .distantFuture, recovery.cycles == context.cycles, recovery.qualified(in: context),
              let cycle = context.cycles.last, let day = calendar.dateInterval(of: .day, for: now),
              cycle.night.wake >= day.start, readings.scope == context.scope, readings.cycle == cycle,
              readings.evidence == .available, readings.acceptedAt >= cycle.night.wake,
              readings.acceptedAt <= recovery.issuedAt else { return [:] }
        let timeline = CalibrationTimeline(asOf: now, calendar: calendar, nights: context.cycles.map(\.night))
        var setup = CalibrationTimeline.Setup()
        setup.confirmed[feature] = [.partnerApproval, .acceptedSample, .processedSleep, .source(.recovery)]
        setup.confirmed[.sleepDetection] = [.sleepDetected]
        guard timeline.credit(on: now, for: feature) == .recovery,
              timeline.credit(on: now, for: .sleepDetection) == .recovery,
              timeline.progress(for: .sleepDetection, evidence: readings.evidence, setup: setup).canShowResult,
              timeline.progress(for: feature, evidence: link.evidence, setup: setup).canShowResult else { return [:] }
        var items = [ID: Value]()
        let night = DateInterval(start: cycle.onset, end: cycle.night.wake)
        func add(_ field: Field, _ value: Value, workout: WorkoutReconciliation.Revision? = nil) {
            let interval = workout?.interval ?? night
            let source = workout.map { ID.Source.workout($0.id) } ?? .night(cycle.night.id)
            guard allowed(field.rawValue, since: interval.start),
                  !sent.contains(where: { prior in
                      guard prior.scope == context.scope, prior.account == account,
                            prior.partner == link.partner, prior.field == field else { return false }
                      return prior.source == source || (workout == nil ? prior.day == day.start :
                          prior.interval.start < interval.end && interval.start < prior.interval.end)
                  }) else { return }
            let id = ID(scope: context.scope, account: account, partner: link.partner, source: source,
                        field: field, interval: interval, day: day.start)
            items[id] = value
        }
        func vital(_ field: Field, _ metric: RecoveryStudy.Metric, _ source: CalibrationTimeline.Feature) {
            guard let value = readings.values[metric], metric.valid(value),
                  timeline.credit(on: now, for: source) == .recovery,
                  timeline.progress(for: source, evidence: readings.evidence).canShowResult else { return }
            add(field, .measurement(value))
        }
        vital(.restingBPM, .restingBPM, .restingHeartRate)
        vital(.oxygenPercent, .oxygenPercent, .bloodOxygen)
        switch link.partner {
        case .hyperice:
            vital(.breathsPerMinute, .breathsPerMinute, .respiratoryRate)
            if let sleep, sleep.scope == context.scope, sleep.cycle == cycle, sleep.seconds.evidence == .available,
               sleep.seconds.value > 0, sleep.seconds.value <= cycle.inBed {
                add(.sleepSeconds, .measurement(sleep.seconds.value))
            }
        case .cronometer:
            add(.recoveryPercent, .measurement(Double(recovery.percent)))
            vital(.rmssdMS, .rmssdMS, .hrv)
            vital(.skinCelsius, .skinCelsius, .skinTemperature)
        }

        guard workouts.scope == context.scope else { return items }
        let overlaps = workouts.log.overlaps
        for (id, rows) in Dictionary(grouping: exercises, by: { $0.workout.id }) {
            guard rows.count == 1, let row = rows.first, row.scope == context.scope, row.evidence == .available,
                  id.source == .manual || id.source == .detected,
                  let match = workouts.log.sessions[id], match.members == [row.workout], overlaps[id] == nil,
                  match.interval.start >= day.start, match.interval.end <= now,
                  link.partner != .cronometer || row.workout.sport != .strength else { continue }
            var net: Double?
            // Cronometer already counts basal energy. Exclude general activity and keep energy opt-in.
            if link.partner == .cronometer, allowed("netKcal", since: match.interval.start), let energy = row.energy,
               energy.total.isFinite, energy.basal > 0, energy.resting >= energy.basal, energy.active >= 0,
               timeline.credit(on: now, for: .calories) == .recovery,
               timeline.progress(for: .calories, evidence: row.evidence).canShowResult {
                net = energy.total - energy.basal
            }
            add(.exercise, .exercise(row.workout.sport, netKcal: net), workout: row.workout)
        }
        return items
    }
}
