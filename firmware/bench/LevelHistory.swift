import Foundation

// B291 · F119. Rebuild from the reconciled F51 history and one current service snapshot.
struct LevelHistory {
    struct Provider {
        let scope: UUID
        let observedAt: Date
        let evidence: CalibrationTimeline.Evidence
        let lifetimeRecoveries: Int
        let award: String? // Exact provider label if confirmed. Never derive a badge from the count.
    }

    // Nil means local history unavailable. A supplied history can have zero eligible days.
    let localDays: [Date: RecoveryStudy.Recovery]?
    let confirmed: Provider?
    let publishedProgress: CalibrationTimeline.Progress

    init(context: RecoveryStudy, recoveries: [RecoveryStudy.Recovery]?, provider: Provider?, grant: ServiceGrant?) {
        let now = context.asOf, calendar = context.calendar
        let timeline = CalibrationTimeline(asOf: now, calendar: calendar, nights: context.cycles.map(\.night))
        localDays = recoveries.map { rows in
            var days = [Date: RecoveryStudy.Recovery]()
            let current = rows.filter {
                $0.scope == context.scope && $0.issuedAt <= now && !$0.cycles.isEmpty &&
                    context.cycles.starts(with: $0.cycles)
            }
            // Resolve withdrawals before qualification. A replay cannot resurrect an older result.
            for revisions in Dictionary(grouping: current, by: { $0.cycles.count }).values {
                guard let latest = revisions.max(by: { $0.issuedAt < $1.issuedAt }),
                      latest.qualified(in: context), let cycle = latest.cycles.last,
                      revisions.allSatisfy({ $0.issuedAt != latest.issuedAt ||
                          ($0.evidence == latest.evidence && $0.percent == latest.percent) }),
                      timeline.credit(on: cycle.night.wake, for: .levels) == .recovery else { continue }
                days[calendar.startOfDay(for: cycle.night.wake)] = latest
            }
            return days
        }

        // F119 is a local grant key. Published US thresholds describe progress, not award decisions.
        guard let provider, provider.scope == context.scope, let grant,
              grant.access(for: "WHOOP", scope: "F119", at: now) != nil,
              provider.observedAt >= grant.issued, provider.observedAt <= now,
              provider.lifetimeRecoveries >= 0, provider.evidence == .available,
              provider.award?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != true else {
            confirmed = nil
            publishedProgress = timeline.progress(for: .levels)
            return
        }
        confirmed = provider
        var setup = CalibrationTimeline.Setup()
        setup.lifetimeRecoveries = provider.lifetimeRecoveries
        publishedProgress = timeline.progress(for: .levels, evidence: .available, setup: setup)
    }
}
