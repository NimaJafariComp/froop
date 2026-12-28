import Foundation

// B298 · F82/F83. Inbound partner context only. Never insert a second effort.
struct RideImport {
    enum Provider: String {
        case peloton = "Peloton", zwift = "Zwift"
        var feature: CalibrationTimeline.Feature { self == .peloton ? .peloton : .zwift }
    }
    struct ID: Hashable {
        let provider: Provider
        let account: UUID
        let workout: String // A class can be taken more than once.
    }
    enum Average: Equatable { case watts(Double), rpm(Double) }
    struct Activity: Equatable {
        let id: ID
        let scope: UUID // Selected wearer and MG.
        var revision: Int
        var interval: DateInterval
        var sport: WorkoutSport
        var originalType: String
        var name: String
        var classID: String?
        var instructor: String?
        var power: Average?
        var cadence: Average?

        var validCyclingMetrics: Bool {
            if let power {
                guard sport == .cycling, case .watts(let watts) = power, watts.isFinite, watts >= 0 else { return false }
            }
            if let cadence {
                guard sport == .cycling, case .rpm(let rpm) = cadence, rpm.isFinite, rpm >= 0 else { return false }
            }
            return true
        }
    }
    enum Match: Equatable {
        case contextOnly, review
        case preferZwift(WorkoutReconciliation.ID)
        case keepLocal(WorkoutReconciliation.Revision, RunEffort?)
    }

    let scope: UUID
    private(set) var activities = [ID: Activity]()

    // workouts.read is a local direction gate. Disconnecting leaves accepted context intact.
    mutating func receive(_ item: Activity, account: UUID, received: Date, asOf: Date,
                          grant: ServiceGrant?, evidence: CalibrationTimeline.Evidence) -> Bool {
        let provider = item.id.provider
        guard item.scope == scope, item.id.account == account, item.revision >= 0,
              let grant, grant.access(for: provider.rawValue, scope: "workouts.read", at: asOf) != nil,
              grant.issued <= received, received <= asOf, asOf < .distantFuture,
              item.interval.start > .distantPast, item.interval.duration > 0, item.interval.end <= received,
              provider != .peloton || item.interval.start >= grant.issued,
              provider != .zwift || ([.cycling, .run].contains(item.sport) && item.instructor == nil && item.classID == nil),
              [item.id.workout, item.originalType, item.name, item.classID, item.instructor].compactMap({ $0 })
                .allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              item.validCyclingMetrics else { return false }
        var setup = CalibrationTimeline.Setup()
        setup.confirmed[provider.feature] = [.partnerApproval, .acceptedSample]
        let timeline = CalibrationTimeline(asOf: asOf, calendar: Calendar(identifier: .gregorian))
        guard timeline.progress(for: provider.feature, evidence: evidence, setup: setup).canShowResult
        else { return false }
        if let old = activities[item.id], old.revision >= item.revision { return old == item }
        activities[item.id] = item
        return true
    }

    // Require exact boundaries for automatic association. Partial overlaps keep the original for review.
    func match(_ id: ID, in log: (scope: UUID, workouts: WorkoutReconciliation), selectedScope: UUID,
               mg: (scope: UUID, record: RunRecord)? = nil) -> Match? {
        guard selectedScope == scope, log.scope == scope, let item = activities[id] else { return nil }
        func overlaps(_ other: DateInterval) -> Bool {
            item.interval.start < other.end && other.start < item.interval.end
        }
        guard !activities.values.contains(where: { $0.id != id && overlaps($0.interval) }) else { return .review }
        let matches = log.workouts.sessions.values.filter { overlaps($0.interval) }
        guard let session = matches.first else { return .contextOnly }
        let local = session.primary
        guard matches.count == 1, session.members.count == 1,
              local.interval == item.interval, local.sport == item.sport else { return .review }
        switch local.id.source {
        case .imported(.health) where id.provider == .zwift:
            return .preferZwift(local.id)
        case .imported:
            return .review
        case .manual, .detected:
            guard let mg, mg.scope == scope, mg.record.valid, mg.record.sport == item.sport,
                  mg.record.start == item.interval.start, mg.record.end == item.interval.end,
                  mg.record.source == .recording || mg.record.timerArchive != nil
            else { return .keepLocal(local, nil) }
            return .keepLocal(local, mg.record.effort)
        }
    }
}
