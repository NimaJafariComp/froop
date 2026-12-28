import Foundation

// B306. One current, reconciled service snapshot. Re-evaluate on any access or audience change.
struct CommunityReview {
    enum Relationship { case pending, accepted, declined, removed, blocked }
    enum Metric: String { case sleep, recovery, strain }
    struct Access {
        let owner: UUID
        let grant: ServiceGrant
        let evidence: CalibrationTimeline.Evidence
    }

    let owner: UUID
    let asOf: Date
    var access: Access?
    var followers: [UUID: Relationship]
    var privacy: StatVisibility

    private func allowed(_ feature: CalibrationTimeline.Feature) -> Bool {
        guard let access, access.owner == owner, access.evidence == .available,
              access.grant.access(for: "WHOOP", scope: feature.rawValue, at: asOf) != nil else { return false }
        var setup = CalibrationTimeline.Setup()
        setup.confirmed[feature] = [.account, .serviceAccess]
        // Call only after confirming membership or reviewing a specific workout and audience.
        if feature == .teams { setup.confirmed[feature]?.insert(.audience) }
        if feature == .moments { setup.confirmed[feature] = [.activity, .sharingConsent] }
        return CalibrationTimeline(asOf: asOf, calendar: Calendar(identifier: .gregorian))
            .progress(for: feature, evidence: access.evidence, setup: setup).canShowResult
    }

    // Follow acceptance alone never authorizes an individual field.
    func visible(to follower: UUID, at date: Date) -> Set<String> {
        guard follower != owner, followers[follower] == .accepted, date <= asOf,
              allowed(.connections) else { return [] }
        let audience = StatVisibility.Surface.group("follower-" + follower.uuidString)
        var fields = privacy.visible(on: audience, at: date)
            .intersection(privacy.visible(on: audience, at: asOf))
            .intersection(["sleep", "recovery", "strain", "moments", "age", "activities", "achievements"])
        if !allowed(.moments) { fields.remove("moments") }
        return fields
    }

    struct Score {
        let team, owner: UUID
        let metric: Metric
        let period: DateInterval
        let value: Double
        let evidence: CalibrationTimeline.Evidence
    }
    struct Member {
        let membership: DateInterval
        let shared: Set<Metric>
        let score: Score? // Current team-specific opt-in summary only. Withdrawal removes this value.
    }
    struct Team {
        let id: UUID
        var members: [UUID: Member]
    }
    struct Standing: Equatable {
        let member: UUID
        let value: Double
        let rank: Int
    }

    // Independent competition ranking. An inaccessible board differs from an empty eligible one.
    func standings(_ metric: Metric, period: DateInterval, team: Team) -> [Standing]? {
        guard period.duration > 0, period.start > .distantPast, period.end <= asOf,
              let viewer = team.members[owner], viewer.membership.start <= period.start, asOf < viewer.membership.end,
              allowed(.teams) else { return nil }
        let scores = team.members.compactMap { id, member -> (UUID, Double)? in
            guard followers[id] != .blocked, member.membership.start <= period.start,
                  asOf < member.membership.end, member.shared.contains(metric),
                  let score = member.score, score.owner == id, score.team == team.id,
                  score.metric == metric, score.period == period,
                  score.evidence == .available, score.value.isFinite,
                  (0...(metric == .strain ? 21.0 : 100.0)).contains(score.value) else { return nil }
            return (id, score.value)
        }.sorted { $0.1 == $1.1 ? $0.0.uuidString < $1.0.uuidString : $0.1 > $1.1 }
        var rank = 0
        return scores.enumerated().map { index, score in
            if index == 0 || scores[index - 1].1 != score.1 { rank = index + 1 }
            return Standing(member: score.0, value: score.1, rank: rank)
        }
    }

    // Only selected, decoded pixels enter a preview. No asset URL, EXIF, route or location field.
    struct Photo: Equatable {
        let width, height: Int
        let rgba: Data
        init?(width: Int, height: Int, rgba: Data) {
            guard (1...1200).contains(width), (1...1200).contains(height),
                  rgba.count == width * height * 4 else { return nil }
            self.width = width
            self.height = height
            self.rgba = rgba
        }
    }
    struct Moment: Equatable {
        let owner: UUID
        let workout: WorkoutReconciliation.Revision
        var photo: Photo?
        var caption: String
        var recipients = Set<UUID>()
    }

    func preview(_ draft: Moment?, log: (owner: UUID, workouts: WorkoutReconciliation)) -> Moment? {
        guard let draft, draft.owner == owner, log.owner == owner,
              let session = log.workouts.sessions[draft.workout.id], session.primary == draft.workout,
              session.members.count == 1, draft.workout.interval.end <= asOf,
              draft.photo != nil || !draft.caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              draft.recipients.isEmpty || !privacy.hidden.contains(where: {
                  $0.start < draft.workout.interval.end && draft.workout.interval.start < $0.end
              }),
              draft.recipients.allSatisfy({ visible(to: $0, at: draft.workout.interval.end).contains("moments") })
        else { return nil }
        return draft
    }

    // Validate a reviewed audience locally. No service calls or publication.
    func accepts(_ approval: Moment, current: Moment?, log: (owner: UUID, workouts: WorkoutReconciliation)) -> Bool {
        !approval.recipients.isEmpty && preview(current, log: log) == approval && allowed(.moments)
    }
}
