import Foundation

// B309 · F84/F96/F106. Local review only. A preview never implies delivery or a plan change.
struct PartnerReview {
    enum Workflow: Equatable {
        case headCoach(swim: UUID, start: Date)
        case athlete
        case mobility(session: UUID, start: Date)

        var partner: (name: String, feature: CalibrationTimeline.Feature) {
            switch self {
            case .headCoach: ("FORM", .form)
            case .athlete: ("TrainingPeaks", .trainingPeaks)
            case .mobility: ("Pliability", .pliability)
            }
        }
    }
    struct Connection {
        let scope, account: UUID
        let workflow: Workflow
        let grant: ServiceGrant
        let evidence: CalibrationTimeline.Evidence // Confirmed support for this workflow and account.
    }
    struct Revision {
        var recovery: RecoveryStudy.Recovery
        var asleepSeconds, restingBPM, rmssdMS: HealthMonitor.Reading?
    }
    enum Summary: Equatable {
        case recoveryPercent(Int)
        case sleep(hours: Double, restingBPM: Double?, rmssdMS: Double?)
    }
    struct Preview: Equatable {
        let scope, account: UUID
        let workflow: Workflow
        let grantIssued, wake, issuedAt: Date
        let nightID: String
        let revision: Int
        let summary: Summary
    }

    let context: RecoveryStudy
    let account: UUID
    var connection: Connection?
    var privacy: StatVisibility
    var revisions: [Revision]

    func preview(_ workflow: Workflow) -> Preview? {
        let now = context.asOf, calendar = context.calendar
        let (provider, feature) = workflow.partner
        guard now > .distantPast, now < .distantFuture, let cycle = context.cycles.last,
              calendar.isDate(cycle.night.wake, inSameDayAs: now),
              let connection, connection.scope == context.scope, connection.account == account, connection.workflow == workflow,
              let access = connection.grant.access(for: provider, scope: feature.rawValue, at: now)
        else { return nil }

        // Resolve the latest result before qualification so a withdrawal supersedes prior approvals.
        let rows = revisions.filter {
            $0.recovery.scope == context.scope && $0.recovery.cycles == context.cycles && $0.recovery.issuedAt <= now
        }
        guard let issued = rows.map({ $0.recovery.issuedAt }).max() else { return nil }
        let latest = rows.filter { $0.recovery.issuedAt == issued }
        guard let row = latest.first, row.recovery.qualified(in: context),
              latest.dropFirst().allSatisfy({
                  $0.recovery.evidence == row.recovery.evidence && $0.recovery.percent == row.recovery.percent
              }),
              !privacy.hidden.contains(where: { $0.start < cycle.night.wake && cycle.onset < $0.end })
        else { return nil }
        let audience = StatVisibility.Surface.group(feature.rawValue + "-" + account.uuidString)
        let fields = privacy.visible(on: audience, at: now).intersection(privacy.visible(on: audience, at: cycle.night.wake))
            .intersection(privacy.visible(on: audience, at: row.recovery.issuedAt))
        let timeline = CalibrationTimeline(asOf: now, calendar: calendar, nights: context.cycles.map(\.night))
        var setup = CalibrationTimeline.Setup()
        setup.confirmed[feature] = [.partnerApproval, .source(.recovery)]
        let summary: Summary
        switch workflow {
        case .headCoach(_, let start), .mobility(_, let start):
            guard feature != .form || access != .free, now < start, calendar.isDate(start, inSameDayAs: now),
                  fields.contains("recovery") else { return nil }
            summary = .recoveryPercent(row.recovery.percent)
        case .athlete:
            // WHOOP and TrainingPeaks disagree on Recovery Score. Only review common, post-grant fields.
            guard cycle.onset >= connection.grant.issued, fields.contains("sleep"),
                  let sleep = row.asleepSeconds, sleep.evidence == .available,
                  sleep.value > 0, sleep.value <= cycle.inBed else { return nil }
            setup.confirmed[feature]?.formUnion([.acceptedSample, .processedSleep])
            setup.confirmed[.sleepDetection] = [.sleepDetected]
            guard timeline.progress(for: .sleepDetection, evidence: sleep.evidence, setup: setup).canShowResult
            else { return nil }
            func vital(_ reading: HealthMonitor.Reading?, _ metric: RecoveryStudy.Metric,
                       _ source: CalibrationTimeline.Feature, _ field: String) -> Double? {
                guard fields.contains(field), let reading, reading.evidence == .available,
                      metric.valid(reading.value), timeline.progress(for: source, evidence: reading.evidence).canShowResult
                else { return nil }
                return reading.value
            }
            func eligibleSummary(_ revision: Revision) -> Summary {
                .sleep(hours: sleep.value / 3600,
                       restingBPM: vital(revision.restingBPM, .restingBPM, .restingHeartRate, "restingBPM"),
                       rmssdMS: vital(revision.rmssdMS, .rmssdMS, .hrv, "rmssdMS"))
            }
            summary = eligibleSummary(row)
            guard latest.dropFirst().allSatisfy({ $0.asleepSeconds == sleep && eligibleSummary($0) == summary })
            else { return nil }
        }
        guard timeline.credit(on: now, for: feature) == .recovery,
              timeline.progress(for: feature, evidence: connection.evidence, setup: setup).canShowResult else { return nil }
        return Preview(scope: context.scope, account: account, workflow: workflow, grantIssued: connection.grant.issued,
                       wake: cycle.night.wake, issuedAt: row.recovery.issuedAt, nightID: cycle.night.id,
                       revision: cycle.revision, summary: summary)
    }

    enum Outcome: Equatable { case swimAdjustment(UUID), delivered, routine(UUID) }
    struct Reply {
        let reviewed: Preview
        var received: Date
        var evidence: CalibrationTimeline.Evidence
        var outcome: Outcome? // Nil retracts a prior reply.
    }

    // Revalidate on every review. A retry of the same receipt is idempotent.
    func confirmed(_ workflow: Workflow, replies: [Reply]) -> Outcome? {
        guard let current = preview(workflow) else { return nil }
        let matching = replies.filter { $0.reviewed == current && $0.received <= context.asOf }
        guard let reply = matching.max(by: { $0.received < $1.received }), reply.evidence == .available,
              reply.received >= max(current.grantIssued, current.issuedAt),
              matching.allSatisfy({ $0.received != reply.received ||
                  ($0.evidence == reply.evidence && $0.outcome == reply.outcome) }) else { return nil }
        switch (workflow, reply.outcome) {
        case (.headCoach, .swimAdjustment), (.athlete, .delivered), (.mobility, .routine): return reply.outcome
        default: return nil
        }
    }
}
