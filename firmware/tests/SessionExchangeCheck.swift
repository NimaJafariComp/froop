import Foundation

enum SessionExchangeCheck {
    static func check() {
        typealias Exchange = SessionExchange
        typealias Log = WorkoutReconciliation
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = calendar.date(from: DateComponents(year: 2024, month: 3, day: 10, hour: 12))!
        func at(_ offset: Double) -> Date { now.addingTimeInterval(offset) }
        let scope = UUID(), account = UUID()
        let cycles = (0...6).reversed().map { age -> SleepNeed.Cycle in
            let wake = calendar.date(byAdding: .day, value: -age, to: at(-14400))!
            return .init(night: .init(id: String(age), wake: wake, kind: .recovery), revision: 0,
                         bed: .init(start: wake.addingTimeInterval(-28800), end: wake), zone: calendar.timeZone)
        }
        let context = RecoveryStudy(scope: scope, cycles: cycles, calendar: calendar, asOf: now)
        let health = Log.Revision(id: .init(source: .imported(.health), key: "H"), number: 0,
                                  interval: .init(start: at(-1800), duration: 900), sport: .yoga)
        let run = Log.Revision(id: .init(source: .manual, key: "R"), number: 0,
                               interval: .init(start: at(-3600), end: health.interval.start), sport: .run)
        let all: Set<String> = ["sessions.read", "exercise", "netKcal", "sleepSeconds", "recoveryPercent",
                                "restingBPM", "rmssdMS", "oxygenPercent", "skinCelsius", "breathsPerMinute"]
        func grant(_ name: String, _ fields: Set<String> = all, issued: Date = at(-43200), revoked: Date? = nil) -> ServiceGrant {
            .init(provider: name, access: .free, scopes: fields, issued: issued, expires: at(90), revoked: revoked)
        }
        func exchange(_ partner: Exchange.Partner, wearer: UUID = scope, recipient: UUID = account,
                      rows: [Log.Revision] = [health, run]) -> Exchange {
            let log = Log(rows, asOf: now, authorized: [.health])!
            let connection = Exchange.Connection(scope: wearer, account: recipient, partner: partner,
                                                 grant: grant(partner.rawValue), health: grant("Apple Health"), evidence: .available)
            return Exchange(context: context, account: account, link: connection, workouts: (scope, log))
        }

        let bridge = exchange(.hyperice), diary = exchange(.cronometer)
        var item = Exchange.Session(scope: scope, account: account, healthID: "H", origin: .hyperice,
                                    equipment: .hypervolt, interval: health.interval)
        precondition(bridge.assisted([item])?[health.id]?.equipment == .hypervolt)
        item.equipment = .normatec
        precondition(bridge.assisted([item])?[health.id]?.equipment == .normatec)
        for blocked in [diary, exchange(.hyperice, wearer: UUID()), exchange(.hyperice, recipient: UUID())] {
            precondition(blocked.assisted([item]) == nil)
        }
        var disconnected = bridge
        disconnected.link.health = nil
        precondition(disconnected.assisted([item]) == nil && bridge.assisted([item, item]) == nil)
        let overlap = Log.Revision(id: run.id, number: 1, interval: health.interval, sport: .run)
        precondition(exchange(.hyperice, rows: [health, overlap]).assisted([item]) == nil)
        item.origin = .local
        precondition(bridge.assisted([item]) == nil)
        item.origin = .hyperice
        item.interval.start = at(-1799)
        precondition(bridge.assisted([item]) == nil)

        var recovery = RecoveryStudy.Recovery(scope: scope, cycles: cycles, issuedAt: at(-13000),
                                              evidence: .available, percent: 75)
        var readings = RecoveryStudy.Observation(scope: scope, cycle: cycles.last!, acceptedAt: at(-13500),
                                                evidence: .available, values: [.sleepFraction: 0.75, .restingBPM: 62,
                                                    .rmssdMS: 45, .oxygenPercent: 98, .skinCelsius: 32, .breathsPerMinute: 15])
        let effort = Exchange.Exercise(scope: scope, workout: run, evidence: .available,
                                       energy: .init(basal: 25, resting: 25, active: 100))
        func preview(_ exchange: Exchange, _ exercises: [Exchange.Exercise] = [effort],
                     sent: Set<Exchange.ID> = []) -> [Exchange.ID: Exchange.Value] {
            exchange.preview(recovery, readings: readings,
                             sleep: (scope, cycles.last!, .init(value: 26000, evidence: .available)),
                             exercises: exercises, sent: sent)
        }
        let entries = preview(diary)
        precondition(entries.count == 6 && entries.keys.allSatisfy { $0.day == calendar.startOfDay(for: now) })
        let fields = Dictionary(uniqueKeysWithValues: entries.map { ($0.key.field, $0.value) })
        precondition(fields == [.exercise: .exercise(.run, netKcal: 100), .recoveryPercent: .measurement(75),
                                .restingBPM: .measurement(62), .rmssdMS: .measurement(45), .oxygenPercent: .measurement(98),
                                .skinCelsius: .measurement(32)])
        let outbound = preview(bridge, sent: Set(entries.keys))
        precondition(Dictionary(uniqueKeysWithValues: outbound.map { ($0.key.field, $0.value) }) ==
                     [.exercise: .exercise(.run, netKcal: nil), .sleepSeconds: .measurement(26000), .restingBPM: .measurement(62),
                      .oxygenPercent: .measurement(98), .breathsPerMinute: .measurement(15)])
        precondition(preview(diary, sent: Set(entries.keys)).isEmpty && preview(disconnected).isEmpty)
        var restricted = diary
        restricted.link.grant = grant("Cronometer", ["exercise", "recoveryPercent"], issued: at(-43199))
        precondition(Array(preview(restricted).values) == [.exercise(.run, netKcal: nil)])
        restricted.link.grant = grant("Cronometer", revoked: now)
        precondition(preview(restricted).isEmpty && preview(exchange(.cronometer, recipient: UUID())).isEmpty)
        var imported = effort
        imported.workout = health
        let other = Exchange.Exercise(scope: UUID(), workout: run, evidence: .available, energy: nil)
        for rows in [[effort, effort], [imported], [other]] {
            precondition(preview(diary, rows).count == 5)
        }
        let latest = cycles.last!
        let old = SleepNeed.Cycle(night: latest.night, revision: 1, bed: latest.bed, zone: latest.zone)
        for (wearer, cycle) in [(UUID(), latest), (scope, old)] {
            let withheld = bridge.preview(recovery, readings: readings,
                sleep: (wearer, cycle, .init(value: 26000, evidence: .available)), exercises: [effort], sent: [])
            precondition(withheld == outbound.filter { $0.key.field != .sleepSeconds })
        }
        var night = latest.night
        night.excluded = [.calories]
        let excluded = SleepNeed.Cycle(night: night, revision: 1, bed: latest.bed, zone: latest.zone)
        let history = Array(cycles.dropLast()) + [excluded]
        let study = RecoveryStudy(scope: scope, cycles: history, calendar: calendar, asOf: now)
        let filtered = Exchange(context: study, account: account, link: diary.link, workouts: diary.workouts)
        let score = RecoveryStudy.Recovery(scope: scope, cycles: history, issuedAt: recovery.issuedAt,
                                           evidence: .available, percent: 75)
        let values = RecoveryStudy.Observation(scope: scope, cycle: excluded, acceptedAt: readings.acceptedAt,
                                               evidence: .available, values: readings.values)
        let result = filtered.preview(score, readings: values, exercises: [effort], sent: [])
        precondition(result.first { $0.key.field == .exercise }?.value == .exercise(.run, netKcal: nil))
        let revised = Log.Revision(id: .init(source: .detected, key: "new"), number: 1, interval: run.interval, sport: .run)
        var retry = effort
        retry.workout = revised
        precondition(preview(exchange(.cronometer, rows: [revised]), [retry], sent: Set(entries.keys)).isEmpty)
        readings.values[.rmssdMS] = .nan
        precondition(preview(diary).count == 5)
        recovery.evidence = .accuracyPending
        precondition(preview(diary).isEmpty)
    }
}
