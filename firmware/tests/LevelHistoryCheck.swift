import Foundation

enum LevelHistoryCheck {
    static func check() {
        typealias Result = RecoveryStudy.Recovery
        typealias Provider = LevelHistory.Provider
        let scope = UUID()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = calendar.date(from: DateComponents(year: 2024, month: 3, day: 10, hour: 12))!
        func cycle(_ age: Int, revision: Int = 0, excluded: Set<CalibrationTimeline.Feature> = [],
                   kind: CalibrationTimeline.Night.Kind = .recovery) -> SleepNeed.Cycle {
            let wake = calendar.date(byAdding: .day, value: -age, to: now.addingTimeInterval(-14400))!
            let night = CalibrationTimeline.Night(id: String(age), wake: wake, kind: kind, excluded: excluded)
            return .init(night: night, revision: revision, bed: .init(start: wake.addingTimeInterval(-28800), end: wake),
                         zone: calendar.timeZone)
        }
        let cycles = [9, 8, 7, 1, 0].map { cycle($0) }
        func recovery(_ history: [SleepNeed.Cycle], wearer: UUID = scope) -> Result {
            .init(scope: wearer, cycles: history, issuedAt: history.last!.night.wake, evidence: .available, percent: 10)
        }
        let first = recovery(Array(cycles.prefix(3))), last = recovery(cycles)
        let prior = Array(cycles.dropLast())
        let rows = [first, recovery(prior), last]
        func history(_ results: [Result]? = rows, nights: [SleepNeed.Cycle] = cycles,
                     provider: Provider? = nil, grant: ServiceGrant? = nil) -> LevelHistory {
            let context = RecoveryStudy(scope: scope, cycles: nights, calendar: calendar, asOf: now)
            return LevelHistory(context: context, recoveries: results, provider: provider, grant: grant)
        }
        let today = calendar.startOfDay(for: now)
        let local = history([last, first] + rows.reversed())
        precondition(local.localDays?.count == 3 && local.localDays?[today]?.issuedAt == last.issuedAt)
        precondition(local.localDays?[calendar.startOfDay(for: first.issuedAt)] != nil)
        precondition(local.confirmed == nil && local.publishedProgress.phase == .unavailable)
        precondition(history(nil).localDays == nil && history([]).localDays?.count == 0)
        precondition(history([recovery(Array(cycles.prefix(2))), recovery(cycles, wearer: UUID())]).localDays?.isEmpty == true)

        var withdrawal = last
        withdrawal.issuedAt = now
        withdrawal.evidence = .accuracyPending
        precondition(history([withdrawal] + rows).localDays?.count == 2)
        withdrawal.issuedAt = now.addingTimeInterval(1)
        precondition(history(rows + [withdrawal]).localDays?.count == 3)
        var conflict = last
        conflict.percent = 80
        precondition(history(rows + [conflict]).localDays?.count == 2)
        let edited = prior + [cycle(0, revision: 1)]
        precondition(history(nights: edited).localDays?.count == 2)
        let restored = history(rows + [recovery(edited)], nights: edited)
        precondition(restored.localDays?[today]?.cycles.last?.revision == 1)
        for blocked in [cycle(0, excluded: [.levels]), cycle(0, excluded: [.recovery]),
                        cycle(0, kind: .nap), cycle(0, kind: .sleep)] {
            let changed = prior + [blocked]
            precondition(history(rows + [recovery(changed)], nights: changed).localDays?.count == 2)
        }

        func grant(_ scopes: Set<String> = ["F119"], revoked: Date? = nil) -> ServiceGrant {
            .init(provider: "WHOOP", access: .free, scopes: scopes, issued: today,
                  expires: now.addingTimeInterval(1), revoked: revoked)
        }
        func snapshot(_ count: Int, at date: Date = now, wearer: UUID = scope,
                      evidence: CalibrationTimeline.Evidence = .available, award: String? = nil) -> Provider {
            .init(scope: wearer, observedAt: date, evidence: evidence, lifetimeRecoveries: count, award: award)
        }
        let thresholds: [(Int, CalibrationTimeline.Level)] = [
            (0, .beginner), (30, .bronze), (100, .silver), (300, .gold), (1000, .platinum), (2000, .diamond)
        ]
        for (count, level) in thresholds {
            let at = history(nil, provider: snapshot(count), grant: grant())
            precondition(at.publishedProgress.level == level && at.confirmed?.award == nil)
            if count == 0 { continue }
            let before = history(provider: snapshot(count - 1, at: today), grant: grant())
            precondition(before.publishedProgress.next?.remaining == 1 && before.publishedProgress.level != level)
        }
        let badge = snapshot(30, award: "Fixture")
        let awarded = history(provider: badge, grant: grant())
        precondition(awarded.confirmed?.award == "Fixture" && awarded.localDays?.count == 3)
        precondition(history(provider: badge).confirmed == nil)
        precondition(history(provider: badge, grant: grant(["summary"])).confirmed == nil)
        precondition(history(provider: badge, grant: grant(revoked: now)).confirmed == nil)
        for invalid in [snapshot(-1), snapshot(30, at: today.addingTimeInterval(-1)),
                        snapshot(30, at: now.addingTimeInterval(1)), snapshot(30, wearer: UUID()),
                        snapshot(30, evidence: .expired), snapshot(30, evidence: .syncing), snapshot(30, award: " ")] {
            let result = history(provider: invalid, grant: grant())
            precondition(result.confirmed == nil && result.publishedProgress.level == nil && result.localDays?.count == 3)
        }
    }
}
