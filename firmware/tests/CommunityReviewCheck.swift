import Foundation

enum CommunityReviewCheck {
    static func check() {
        typealias Review = CommunityReview
        typealias Log = WorkoutReconciliation
        let me = UUID(), a = UUID(), b = UUID(), c = UUID(), teamID = UUID()
        func t(_ n: Double) -> Date { Date(timeIntervalSinceReferenceDate: n) }
        func range(_ x: Double, _ y: Double) -> DateInterval { DateInterval(start: t(x), end: t(y)) }
        let period = range(10, 20)
        func access(_ owner: UUID, revoked: Date? = nil, evidence: CalibrationTimeline.Evidence = .available,
                    scopes: Set<String> = ["F85", "F86", "F87"]) -> Review.Access {
            .init(owner: owner, grant: .init(provider: "WHOOP", access: .free, scopes: scopes,
                                            issued: t(0), expires: t(40), revoked: revoked), evidence: evidence)
        }
        func privacy(_ hidden: [DateInterval] = []) -> StatVisibility {
            .init(selected: ["sleep", "moments", "location"], hidden: hidden,
                  authorized: [.group("follower-" + a.uuidString): ["recovery", "sleep", "moments", "location"]])
        }
        var view = Review(owner: me, asOf: t(30), access: access(me), followers: [b: .accepted], privacy: privacy())
        for state in [Review.Relationship.pending, .removed, .blocked, .declined] {
            view.followers[a] = state
            precondition(view.visible(to: a, at: t(20)).isEmpty)
        }
        view.followers[a] = .accepted
        precondition(view.visible(to: a, at: t(20)) == ["sleep", "moments"])
        precondition(view.visible(to: b, at: t(20)).isEmpty && view.visible(to: a, at: t(31)).isEmpty)
        view.privacy = privacy([range(19, 21)])
        precondition(view.visible(to: a, at: t(20)).isEmpty)
        view.privacy = privacy()

        func member(_ value: Double?, _ metric: Review.Metric = .sleep, period: DateInterval? = nil,
                    id: UUID? = nil, owner: UUID? = nil, joined: Double = 0, left: Double = 31,
                    evidence: CalibrationTimeline.Evidence = .available, share: Bool = true) -> Review.Member {
            let score = value.map { Review.Score(team: id ?? teamID, owner: owner ?? a,
                                                 metric: metric, period: period ?? range(10, 20),
                                                 value: $0, evidence: evidence) }
            return .init(membership: range(joined, left), shared: share ? [metric] : [], score: score)
        }
        var team = Review.Team(id: teamID, members: [me: member(30, owner: me), a: member(90),
                                                   b: member(90, owner: b), c: member(nil)])
        func board() -> [Review.Standing]? { view.standings(.sleep, period: period, team: team) }
        precondition(board()?.map(\.rank) == [1, 1, 3] && board()?.last?.member == me)
        precondition(view.standings(.recovery, period: period, team: team) == [])
        precondition(view.standings(.strain, period: range(20, 31), team: team) == nil)
        for invalid in [member(100, id: UUID()), member(100, period: range(11, 20)), member(100, joined: 11),
                        member(100, left: 30), member(100, evidence: .accuracyPending), member(100, share: false),
                        member(101), member(.nan), member(nil), member(90, owner: b)] {
            team.members[a] = invalid
            precondition(board()?.map(\.member) == [b, me])
        }
        team.members[a] = member(21, .strain)
        precondition(view.standings(.strain, period: period, team: team)?.first?.value == 21)
        team.members[a] = member(100)
        view.followers[a] = .blocked
        precondition(board()?.map(\.member) == [b, me])
        view.followers[a] = .accepted
        team.members[me] = nil
        precondition(board() == nil)
        team.members[me] = member(nil, joined: 15)
        precondition(board() == nil)
        team.members[me] = member(nil)

        let run = Log.Revision(id: .init(source: .manual, key: "test"), number: 1, interval: period, sport: .run)
        let log = (me, Log([run], asOf: t(30), authorized: [])!)
        let photo = Review.Photo(width: 1, height: 1, rgba: Data([1, 2, 3, 255]))
        precondition(photo != nil && Review.Photo(width: 1, height: 1, rgba: Data(repeating: 0, count: 5)) == nil)
        var draft = Review.Moment(owner: me, workout: run, photo: photo, caption: "Morning run")
        precondition(view.preview(draft, log: log)?.recipients == [] && !view.accepts(draft, current: draft, log: log))
        draft.recipients = [a]
        let approval = view.preview(draft, log: log)!
        precondition(view.accepts(approval, current: draft, log: log))
        view.privacy = privacy([range(11, 12)])
        precondition(!view.accepts(approval, current: draft, log: log))
        view.privacy = privacy()
        precondition(!view.accepts(approval, current: nil, log: log))
        precondition(!view.accepts(approval, current: draft, log: (b, log.1)))
        let edited = Log.Revision(id: run.id, number: 2, interval: period, sport: .run)
        precondition(!view.accepts(approval, current: draft, log: (me, Log([edited], asOf: t(30), authorized: [])!)))
        draft.recipients.insert(b)
        precondition(view.preview(draft, log: log) == nil)
        draft = approval
        draft.caption = "Edit"
        precondition(!view.accepts(approval, current: draft, log: log))
        view.followers[a] = .removed
        precondition(!view.accepts(approval, current: approval, log: log))
        view.followers[a] = .accepted
        view.access = access(me, scopes: ["F85"])
        precondition(view.visible(to: a, at: t(20)) == ["sleep"])
        precondition(view.preview(approval, log: log) == nil)
        draft.recipients = []
        precondition(view.preview(draft, log: log) == draft)
        precondition(!view.accepts(approval, current: approval, log: log))
        for denied in [nil, access(b), access(me, revoked: t(30)), access(me, evidence: .expired)] {
            view.access = denied
            precondition(board() == nil && view.visible(to: a, at: t(20)).isEmpty)
            precondition(!view.accepts(approval, current: approval, log: log))
        }
    }
}
