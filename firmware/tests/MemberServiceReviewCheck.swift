import Foundation

enum MemberServiceReviewCheck {
    static func check() {
        typealias Review = MemberServiceReview
        let now = Date(timeIntervalSince1970: 1_797_775_200) // Sunday, 09:00 EST
        func at(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }
        let admin = UUID(), member = UUID(), guest = UUID(), planID = UUID(), clinician = UUID()
        let video = Review.Workflow.video(licensedProvider: clinician, usEligible: true)
        let family = Review.Workflow.family(plan: planID, admin: admin, tier: .life)
        func review(_ workflow: Review.Workflow, account: UUID = admin, provider: String = "WHOOP",
                    scope: String? = nil, access: ServiceGrant.Access = .paid, revoked: Date? = nil,
                    evidence: CalibrationTimeline.Evidence = .available) -> Review {
            let feature: CalibrationTimeline.Feature = switch workflow {
            case .video: .consultations
            case .priorityPhone: .phoneSupport
            case .family: .family
            }
            let grant = ServiceGrant(provider: provider, access: access, scopes: [scope ?? feature.rawValue],
                                     issued: at(-100), expires: at(40000), revoked: revoked)
            let availability = DateInterval(start: at(-60), end: at(37000))
            return Review(account: account, offer: .init(account: account, workflow: workflow, grant: grant,
                                                         availability: availability, evidence: evidence))
        }

        let consultation = review(video)
        let choice = consultation.consultation(at: now)!
        precondition(choice.provider == clinician && consultation.canHandOff(choice, connected: true, at: now))
        precondition(!consultation.canHandOff(choice, connected: false, at: now))
        precondition(!consultation.canHandOff(choice, connected: true, at: at(37000)))
        precondition(consultation.consultation(at: at(-61)) == nil)
        precondition(review(.video(licensedProvider: clinician, usEligible: false)).consultation(at: now) == nil)
        precondition(!review(.video(licensedProvider: UUID(), usEligible: true)).canHandOff(choice, connected: true, at: now))
        precondition(!review(video, account: guest).canHandOff(choice, connected: true, at: now))
        precondition(!review(video, revoked: now).canHandOff(choice, connected: true, at: now))

        let phone = review(.priorityPhone(.life))
        precondition(phone.support(phoneAvailable: true, at: at(-1)) == .inAppHelp)
        precondition(phone.support(phoneAvailable: true, at: now) == .priorityPhone)
        precondition(phone.support(phoneAvailable: true, at: at(35999)) == .priorityPhone)
        precondition(phone.support(phoneAvailable: true, at: at(36000)) == .inAppHelp)
        precondition(phone.support(phoneAvailable: false, at: now) == .inAppHelp)
        precondition(review(.priorityPhone(.peak)).support(phoneAvailable: true, at: now) == .inAppHelp)

        func event(_ id: UUID, _ recipient: UUID, _ actor: UUID, _ time: Double,
                   _ action: Review.Event.Action) -> Review.Event {
            .init(plan: planID, invitation: id, recipient: recipient, actor: actor, date: at(time), action: action, evidence: .available)
        }
        let first = UUID(), second = UUID()
        let join = event(first, member, member, -30, .accepted(.life))
        let invite = event(second, guest, admin, -20, .invited)
        let accept = event(second, guest, guest, -10, .accepted(.life))
        let revoke = event(second, guest, admin, 0, .revoked)
        var plan = Review.Plan(id: planID, admin: admin, tier: .life, annual: true,
                               events: [join, event(first, member, admin, -40, .invited), join, invite])
        let manager = review(family), recipient = review(family, account: guest)
        precondition(manager.seat(in: plan, at: now) == .administrator(members: 2, pending: 1))
        precondition(review(family, account: member).seat(in: plan, at: now) == .member)
        precondition(recipient.seat(in: plan, at: now) == .invited)
        precondition(review(family, account: UUID()).seat(in: plan, at: now) == nil)
        precondition(manager.seat(in: plan, at: at(-31)) == nil)
        for workflow in [video, .priorityPhone(.life), family] {
            var wrong = review(workflow)
            wrong.offer?.account = guest
            for invalid in [wrong, Review(account: admin, offer: nil), review(workflow, provider: "Other"),
                            review(workflow, scope: "F01"), review(workflow, access: .free),
                            review(workflow, revoked: now), review(workflow, evidence: .accuracyPending),
                            review(workflow, evidence: .unverified)] {
                precondition(invalid.consultation(at: now) == nil)
                precondition(invalid.support(phoneAvailable: true, at: now) == .inAppHelp)
                precondition(invalid.seat(in: plan, at: now) == nil)
            }
        }

        var bad = plan
        bad.admin = guest
        precondition(recipient.seat(in: bad, at: now) == nil)
        bad = plan
        bad.id = UUID()
        precondition(manager.seat(in: bad, at: now) == nil)
        bad = plan
        bad.annual = false
        precondition(manager.seat(in: bad, at: now) == nil)
        var unrelated = accept
        unrelated.plan = UUID()
        var pending = revoke
        pending.evidence = .pending
        for conflict in [event(second, member, member, -10, .accepted(.life)),
                         event(second, guest, admin, -10, .accepted(.life)),
                         event(second, guest, guest, -10, .accepted(.peak)),
                         event(second, guest, guest, -20, .accepted(.life)),
                         event(second, guest, member, -10, .revoked),
                         event(UUID(), guest, admin, -1, .invited), pending, unrelated] {
            bad = plan
            bad.events.append(conflict)
            precondition(manager.seat(in: bad, at: now) == nil)
        }
        let reinvite = event(UUID(), guest, admin, 0, .invited)
        for tied in [[revoke, reinvite], [reinvite, revoke]] {
            bad = plan
            bad.events += tied
            precondition(recipient.seat(in: bad, at: now) == nil)
        }
        plan.events.append(revoke)
        precondition(recipient.seat(in: plan, at: now) == nil)
        plan.events.append(accept)
        precondition(recipient.seat(in: plan, at: at(-1)) == .member)
        precondition(recipient.seat(in: plan, at: now) == nil)
        precondition(manager.seat(in: plan, at: now) == .administrator(members: 2, pending: 0))
        bad = plan
        bad.events.append(event(second, guest, guest, 1, .accepted(.life)))
        precondition(recipient.seat(in: bad, at: at(1)) == nil)
        for seats in 3...7 {
            let id = UUID(), person = UUID()
            plan.events += [event(id, person, admin, 1, .invited), event(id, person, person, 2, .accepted(.life))]
            let expected: Review.Seat? = seats > 6 ? nil : .administrator(members: seats, pending: 0)
            precondition(manager.seat(in: plan, at: at(2)) == expected)
        }
    }
}
