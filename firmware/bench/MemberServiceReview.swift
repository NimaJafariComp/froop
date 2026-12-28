import Foundation

// B315 · Verified, account-specific offers only. No contact details, records or service writes.
struct MemberServiceReview {
    enum Tier { case one, peak, life }
    enum Workflow {
        case video(licensedProvider: UUID, usEligible: Bool)
        case priorityPhone(Tier)
        case family(plan: UUID, admin: UUID, tier: Tier)
    }
    struct Offer {
        var account: UUID
        var workflow: Workflow
        var grant: ServiceGrant
        var availability: DateInterval
        var evidence: CalibrationTimeline.Evidence // Provider confirmation of eligibility and current route.
    }

    let account: UUID
    var offer: Offer?

    private func current(_ feature: CalibrationTimeline.Feature, at now: Date,
                         confirming inputs: Set<CalibrationTimeline.Prerequisite>) -> Bool {
        guard let offer, offer.account == account, offer.evidence == .available,
              now > .distantPast, now < .distantFuture,
              offer.availability.start <= now, now < offer.availability.end,
              offer.grant.access(for: "WHOOP", scope: feature.rawValue, at: now) == .paid else { return false }
        var setup = CalibrationTimeline.Setup()
        setup.confirmed[feature] = inputs
        return CalibrationTimeline(asOf: now, calendar: Calendar(identifier: .gregorian))
            .progress(for: feature, evidence: offer.evidence, setup: setup).canShowResult
    }

    // F91. A launch announcement cannot qualify an individual paid add-on or a licensed provider.
    struct Consultation: Equatable {
        let account, provider: UUID
        let issued: Date
        let availability: DateInterval
    }

    func consultation(at now: Date) -> Consultation? {
        guard let offer, case .video(let provider, true) = offer.workflow,
              current(.consultations, at: now, confirming: [.eligibleMember, .serviceAccess]) else { return nil }
        return Consultation(account: account, provider: provider, issued: offer.grant.issued,
                            availability: offer.availability)
    }

    func canHandOff(_ confirmed: Consultation, connected: Bool, at now: Date) -> Bool {
        connected && consultation(at: now) == confirmed
    }

    // F103. General support hours alone do not establish a priority route.
    enum Support { case priorityPhone, inAppHelp }

    func support(phoneAvailable: Bool, at now: Date) -> Support {
        guard phoneAvailable, case .priorityPhone(.life) = offer?.workflow,
              current(.phoneSupport, at: now, confirming: [.entitlement, .serviceAccess]),
              let eastern = TimeZone(identifier: "America/New_York") else { return .inAppHelp }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = eastern
        return (9..<19).contains(calendar.component(.hour, from: now)) ? .priorityPhone : .inAppHelp
    }

    // F121. One provider plan history, including accepted email invitations and withdrawals.
    struct Event: Equatable {
        enum Action: Equatable { case invited, accepted(Tier), revoked }
        var plan, invitation, recipient, actor: UUID
        var date: Date
        var action: Action
        var evidence: CalibrationTimeline.Evidence
    }
    struct Plan {
        var id, admin: UUID
        var tier: Tier
        var annual: Bool
        var events: [Event]
    }
    enum Seat: Equatable { case administrator(members: Int, pending: Int), invited, member }

    func seat(in plan: Plan, at now: Date) -> Seat? {
        guard case .family(plan.id, plan.admin, plan.tier) = offer?.workflow, plan.annual,
              current(.family, at: now, confirming: [.account, .entitlement]) else { return nil }
        guard plan.events.allSatisfy({ $0.plan == plan.id && $0.date > .distantPast && $0.date < .distantFuture })
        else { return nil }
        var latest = [UUID: Event]()
        var changed = Set<UUID>()
        var timestamp: Date?
        var pending = Set<UUID>()
        var members: Set<UUID> = [plan.admin]
        for event in plan.events.sorted(by: { $0.date < $1.date }) where event.date <= now {
            guard event.recipient != plan.admin, event.evidence == .available else { return nil }
            let prior = latest[event.invitation]
            if prior == event { continue }
            // Resolve simultaneous seat changes together, independent of provider replay order.
            if timestamp != event.date {
                guard members.count <= 6 else { return nil }
                timestamp = event.date
                changed.removeAll()
            }
            let member = event.recipient
            guard changed.insert(member).inserted, prior == nil || prior?.recipient == member else { return nil }
            switch (prior?.action, event.action) {
            case (nil, .invited):
                guard event.actor == plan.admin, !members.contains(member), pending.insert(member).inserted
                else { return nil }
            case (.invited, .accepted(plan.tier)):
                guard event.actor == member, pending.remove(member) != nil, members.insert(member).inserted
                else { return nil }
            case (.invited, .revoked):
                guard event.actor == plan.admin, pending.remove(member) != nil else { return nil }
            case (.accepted, .revoked):
                guard event.actor == plan.admin, members.remove(member) != nil else { return nil }
            default: return nil
            }
            latest[event.invitation] = event
        }

        guard (2...6).contains(members.count) else { return nil }
        if account == plan.admin { return .administrator(members: members.count, pending: pending.count) }
        if members.contains(account) { return .member }
        return pending.contains(account) && members.count < 6 ? .invited : nil
    }
}
