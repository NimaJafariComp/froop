import Foundation

enum HealthMonitorCheck {
    static func check() {
        typealias M = HealthMonitor
        typealias F = CalibrationTimeline.Feature
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = calendar.date(from: DateComponents(year: 2024, month: 3, day: 11, hour: 8))!
        func wake(_ age: Int) -> Date { calendar.date(byAdding: .day, value: -age, to: now)! }
        let scope = UUID(), revision = UUID()
        let rule = M.Policy(revision: revision, days: 6, minimum: 6, typicalTail: 0.2, outerTail: 0, approved: true)
        let bases: [F: Double] = [.restingHeartRate: 55, .hrv: 40, .respiratoryRate: 11,
                                  .skinTemperature: 30, .bloodOxygen: 92]
        let policies = bases.mapValues { _ in rule }
        func cycle(_ age: Int, source: UUID? = nil, delay: Double = 0,
                   exclude: Set<F> = [], evidence: CalibrationTimeline.Evidence = .available) -> M.Cycle {
            let night = CalibrationTimeline.Night(id: String(age), wake: wake(age), kind: .recovery,
                                                   excluded: exclude, timeInBed: 18000)
            let values = bases.mapValues { M.Reading(value: $0 + Double(age), evidence: evidence) }
            return M.Cycle(scope: source ?? scope, night: night, received: wake(age).addingTimeInterval(delay),
                           readings: values)
        }
        let pulse = M.Pulse(scope: scope, connectedSince: wake(1), at: now, bpm: 77, evidence: .available)
        func monitor(_ rows: [M.Cycle], at: Date? = nil, rules: [F: M.Policy]? = nil,
                     setup: CalibrationTimeline.Setup = .init()) -> M {
            M(scope: scope, asOf: at ?? now, calendar: calendar, cycles: rows, policies: rules ?? policies,
              setup: setup, pulse: pulse)
        }
        func alerts(_ board: M, issued: Set<M.Alert> = []) -> Set<M.Alert> {
            board.eligibleAlerts(enabled: Set(bases.keys), permitted: true, issued: issued)
        }

        let cold = monitor([])
        precondition(cold.liveBPM == 77 && cold.progress.phase == .personalizing)
        precondition(cold.tiles.count == 5 && cold.tiles.values.allSatisfy { $0.value == nil })
        precondition(monitor([], at: now.addingTimeInterval(3)).liveBPM == nil)
        precondition(monitor([], at: now.addingTimeInterval(-1)).liveBPM == nil)
        let rows = (0...6).map { cycle($0) }
        let short = monitor(Array(rows.dropLast()))
        precondition(short.tiles[.restingHeartRate]?.value == 55 && short.tiles[.skinTemperature]?.value == nil)
        precondition(short.progress.next?.remaining == 1 && alerts(short).isEmpty)
        let ready = monitor(rows.reversed() + rows + [cycle(7)])
        precondition(ready.progress.phase == .ready && ready.pressure == nil && alerts(ready).count == 5)
        for (feature, base) in bases {
            let tile = ready.tiles[feature]!
            precondition(tile.value == base && tile.prior.count == 6 && tile.policy?.revision == revision)
            precondition(tile.comparison?.typical == (base + 2)...(base + 5))
            precondition(tile.comparison?.outer == (base + 1)...(base + 6) && tile.comparison?.change == .farLower)
        }
        precondition(ready.eligibleAlerts(enabled: Set(bases.keys), permitted: false, issued: []).isEmpty)
        let once = ready.eligibleAlerts(enabled: [.hrv], permitted: true, issued: [])
        precondition(once.count == 1 && alerts(ready, issued: once).count == 4)
        precondition(alerts(ready, issued: alerts(ready)).isEmpty)

        let prior = Array(rows.dropFirst())
        let old = monitor(prior)
        precondition(old.tiles.values.allSatisfy { $0.value == nil } && alerts(old).isEmpty)
        let nextDay = monitor(rows + [cycle(-1)], at: wake(-1))
        precondition(nextDay.tiles[.hrv]?.comparison?.typical == 41...44)
        precondition(alerts(nextDay, issued: alerts(ready)).count == 5)
        precondition(monitor(rows + [cycle(-1)]).tiles[.hrv]?.value == 40)
        let current = rows[0]
        func changed(_ value: Double, evidence: CalibrationTimeline.Evidence = .available) -> M.Cycle {
            M.Cycle(scope: scope, night: current.night, received: now, readings: [.hrv: .init(value: value, evidence: evidence)])
        }
        for (value, change): (Double, M.Change) in [(41, .lower), (42, .within), (45, .within),
                                                    (46, .higher), (47, .farHigher)] {
            let board = monitor(prior + [changed(value)])
            precondition(board.tiles[.hrv]?.comparison?.change == change)
            precondition(alerts(board).count == (change == .within ? 0 : 1))
            precondition(alerts(board, issued: once).isEmpty)
        }
        for invalid in [changed(.nan), changed(-1), changed(41, evidence: .accuracyPending),
                        cycle(0, source: UUID()), cycle(0, delay: 1), cycle(0, exclude: [.hrv])] {
            precondition(monitor(prior + [invalid]).tiles[.hrv]?.value == nil)
        }
        let conflict = monitor(rows + [changed(47)])
        precondition(conflict.tiles[.hrv]?.value == nil && alerts(conflict).count == 4)
        let excluded = monitor(Array(rows.dropLast()) + [cycle(6, exclude: [.hrv])])
        precondition(excluded.tiles[.hrv]?.prior.count == 5 && alerts(excluded).count == 4)
        let pending = monitor(Array(rows.dropLast()) + [cycle(6, evidence: .accuracyPending)])
        precondition(pending.progress.phase == .ready && alerts(pending).isEmpty)
        let late = Array(rows.dropLast()) + [cycle(6, delay: now.timeIntervalSince(wake(6)) + 1)]
        precondition(alerts(monitor(late)).isEmpty && alerts(monitor(late, at: now.addingTimeInterval(1))).count == 5)
        let unapproved = M.Policy(revision: revision, days: 6, minimum: 6, typicalTail: 0.2, outerTail: 0, approved: false)
        let raw = monitor(rows, rules: [.hrv: unapproved])
        precondition(raw.tiles[.hrv]?.value == 40 && alerts(raw).isEmpty)
        let flat = rows.map {
            M.Cycle(scope: scope, night: $0.night, received: $0.received, readings: current.readings)
        }
        precondition(alerts(monitor(flat)).isEmpty)

        var setup = CalibrationTimeline.Setup()
        setup.ageInYears = 30
        setup.questionnaireCompleted = true
        setup.cuffReadings = [wake(3), wake(2), wake(1)]
        var bp = current
        bp.pressure = .init(systolicMMHg: 118, diastolicMMHg: 74, evidence: .available)
        precondition(monitor([bp], setup: setup).pressure == bp.pressure)
        let noSetup = monitor(prior + [bp])
        precondition(noSetup.pressure == nil && alerts(noSetup).count == 5)
        setup.pressureUseExcluded = true
        precondition(monitor([bp], setup: setup).pressure == nil)
        setup.pressureUseExcluded = false
        bp.pressure = .init(systolicMMHg: 118, diastolicMMHg: 74, evidence: .accuracyPending)
        precondition(monitor([bp], setup: setup).pressure == nil)
        bp.pressure = .init(systolicMMHg: 118, diastolicMMHg: 74, evidence: .expired)
        let expired = monitor(prior + [bp], setup: setup)
        precondition(expired.pressure == nil && expired.pressureProgress.phase == .recalibrationDue)
        precondition(alerts(expired).count == 5)
    }
}
