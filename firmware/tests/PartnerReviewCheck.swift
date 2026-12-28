import Foundation

enum PartnerReviewCheck {
    static func check() {
        typealias Review = PartnerReview
        let scope = UUID(), account = UUID()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = calendar.date(from: DateComponents(year: 2024, month: 3, day: 10, hour: 10))!
        func at(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }
        func cycle(_ age: Int, revision: Int = 0, excluded: Set<CalibrationTimeline.Feature> = []) -> SleepNeed.Cycle {
            let wake = calendar.date(byAdding: .day, value: -age, to: at(-7200))!
            let night = CalibrationTimeline.Night(id: String(age), wake: wake, kind: .recovery, excluded: excluded)
            return .init(night: night, revision: revision, bed: .init(start: wake.addingTimeInterval(-28800), end: wake),
                         zone: calendar.timeZone)
        }
        let cycles = [cycle(2), cycle(1), cycle(0)]
        let swim = Review.Workflow.headCoach(swim: UUID(), start: at(3600))
        let mobility = Review.Workflow.mobility(session: UUID(), start: at(1800))
        let all: Set<String> = ["sleep", "recovery", "restingBPM", "rmssdMS"]
        func review(_ workflow: Review.Workflow, nights: [SleepNeed.Cycle] = cycles, asOf: Date = now,
                    wearer: UUID = scope, partner: UUID = account, provider: String? = nil,
                    key: String? = nil, issued: Date = at(-36000), revoked: Date? = nil,
                    access: ServiceGrant.Access = .paid, evidence: CalibrationTimeline.Evidence = .available,
                    fields: Set<String> = all, hidden: [DateInterval] = []) -> Review {
            let context = RecoveryStudy(scope: scope, cycles: nights, calendar: calendar, asOf: asOf)
            let (name, feature) = workflow.partner
            let grant = ServiceGrant(provider: provider ?? name, access: access, scopes: [key ?? feature.rawValue],
                                     issued: issued, expires: at(7200), revoked: revoked)
            let audience = StatVisibility.Surface.group(feature.rawValue + "-" + account.uuidString)
            let privacy = StatVisibility(selected: all, hidden: hidden, authorized: [audience: fields])
            let recovery = RecoveryStudy.Recovery(scope: scope, cycles: nights, issuedAt: at(-6000),
                                                  evidence: .available, percent: 78)
            let row = Review.Revision(recovery: recovery, asleepSeconds: .init(value: 27000, evidence: .available),
                                      restingBPM: .init(value: 62, evidence: .available),
                                      rmssdMS: .init(value: 40, evidence: .available))
            return Review(context: context, account: account,
                          connection: .init(scope: wearer, account: partner, workflow: workflow, grant: grant, evidence: evidence),
                          privacy: privacy, revisions: [row])
        }

        for workflow in [swim, mobility, .athlete] {
            let base = review(workflow)
            for blocked in [review(workflow, wearer: UUID()), review(workflow, partner: UUID()),
                            review(workflow, provider: "Other"), review(workflow, key: "summary"),
                            review(workflow, revoked: now), review(workflow, asOf: at(7200)),
                            review(workflow, evidence: .pending), review(workflow, fields: []),
                            review(workflow, hidden: [.init(start: at(-25000), duration: 60)]),
                            review(workflow, nights: Array(cycles.suffix(2))),
                            review(workflow, nights: [cycle(2), cycle(1), cycle(0, excluded: [workflow.partner.feature])])] {
                precondition(blocked.preview(workflow) == nil)
            }
            var copy = base
            copy.connection = nil
            precondition(copy.preview(workflow) == nil)
            copy = base
            var change = base.revisions[0]
            copy.revisions += [change]
            precondition(copy.preview(workflow) == base.preview(workflow))
            change.recovery.percent = 50
            copy.revisions.append(change)
            precondition(copy.preview(workflow) == nil)
            change.recovery.issuedAt = at(-1)
            change.recovery.evidence = .accuracyPending
            copy.revisions = [change] + base.revisions
            precondition(copy.preview(workflow) == nil)
            change.recovery.issuedAt = at(1)
            copy.revisions = [change] + base.revisions
            precondition(copy.preview(workflow) == base.preview(workflow))
            copy = review(workflow, nights: [cycle(2), cycle(1), cycle(0, revision: 1)])
            copy.revisions = base.revisions
            precondition(copy.preview(workflow) == nil)
        }

        precondition(review(swim, access: .free).preview(swim) == nil)
        let started = Review.Workflow.headCoach(swim: UUID(), start: now)
        let tomorrow = Review.Workflow.mobility(session: UUID(), start: at(86400))
        precondition(review(started).preview(started) == nil && review(tomorrow).preview(tomorrow) == nil)
        precondition(review(.athlete, issued: at(-35999)).preview(.athlete) == nil)
        precondition(review(.athlete, fields: ["sleep"]).preview(.athlete)?.summary ==
                     .sleep(hours: 7.5, restingBPM: nil, rmssdMS: nil))
        var partial = review(.athlete)
        partial.revisions[0].rmssdMS = .init(value: 40, evidence: .pending)
        partial.revisions[0].restingBPM = .init(value: .nan, evidence: .available)
        partial.revisions.append(partial.revisions[0])
        precondition(partial.preview(.athlete)?.summary == .sleep(hours: 7.5, restingBPM: nil, rmssdMS: nil))
        partial.revisions[1].restingBPM = .init(value: 62, evidence: .available)
        precondition(partial.preview(.athlete) == nil)
        partial.revisions.removeLast()
        partial.revisions[0].asleepSeconds = .init(value: 28801, evidence: .available)
        precondition(partial.preview(.athlete) == nil)
        partial.revisions[0].asleepSeconds = nil
        precondition(partial.preview(.athlete) == nil)

        let outcomes: [(Review.Workflow, Review.Outcome)] = [
            (swim, .swimAdjustment(UUID())), (mobility, .routine(UUID())), (.athlete, .delivered)
        ]
        for (workflow, outcome) in outcomes {
            let base = review(workflow)
            let preview = base.preview(workflow)!
            precondition(preview.summary == (workflow == .athlete ?
                .sleep(hours: 7.5, restingBPM: 62, rmssdMS: 40) : .recoveryPercent(78)))
            let reply = Review.Reply(reviewed: preview, received: at(-10), evidence: .available, outcome: outcome)
            precondition(base.confirmed(workflow, replies: []) == nil)
            precondition(base.confirmed(workflow, replies: [reply, reply]) == outcome)
            var edit = reply
            edit.outcome = nil
            precondition(base.confirmed(workflow, replies: [edit, reply]) == nil)
            edit.received = now
            precondition(base.confirmed(workflow, replies: [edit, reply]) == nil)
            edit.outcome = workflow == .athlete ? .routine(UUID()) : .delivered
            precondition(base.confirmed(workflow, replies: [edit]) == nil)
            edit = reply
            edit.received = at(-6001)
            precondition(base.confirmed(workflow, replies: [edit]) == nil)
            let revised = review(workflow, nights: [cycle(2), cycle(1), cycle(0, revision: 1)])
            precondition(revised.confirmed(workflow, replies: [reply]) == nil)
            precondition(review(workflow, revoked: now).confirmed(workflow, replies: [reply]) == nil)
        }
    }
}
