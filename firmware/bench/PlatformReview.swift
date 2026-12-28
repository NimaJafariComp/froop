import Foundation

// B316 · F95. Review one provider offer and two local observations. No installer or device writes.
struct FirmwareUpdateReview {
    struct Observation {
        var band: UUID
        var version: String
        var battery: Int
        var read: Date
    }
    enum Status: Equatable {
        case charge, updateApp, officialWorkflow, unchanged, unexpectedVersion
        case checkRecordings, requalifySensors, reconciled
    }
    let band: UUID
    let installed, offered: String
    let eligibility: ServiceGrant
    let appCurrent: Bool

    private func components(_ version: String) -> [UInt16]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let fields = parts.compactMap { UInt16($0) }
        guard fields.count == 4, fields.first == 50,
              fields.map(String.init).joined(separator: ".") == version else { return nil }
        return fields
    }

    func review(_ before: Observation, asOf now: Date, after: Observation? = nil,
                recordingsIntact: Bool = false, sensorsRequalified: Bool = false) -> Status? {
        let timeline = CalibrationTimeline(asOf: now, calendar: Calendar(identifier: .gregorian))
        guard before.band == band, before.version == installed,
              let current = components(installed), let target = components(offered),
              current.lexicographicallyPrecedes(target), (0...100).contains(before.battery),
              before.read <= now, eligibility.issued <= before.read,
              eligibility.access(for: "WHOOP", scope: CalibrationTimeline.Feature.firmwareUpdate.rawValue, at: now) != nil
        else { return nil }
        var setup = CalibrationTimeline.Setup()
        setup.confirmed[.firmwareUpdate] = [.selectedBand, .serviceAccess]
        guard timeline.progress(for: .firmwareUpdate, evidence: .available, setup: setup).canShowResult else { return nil }
        guard let after else {
            // Only advertise readiness on the current read. Historical battery evidence is insufficient.
            guard before.read == now else { return nil }
            if !appCurrent { return .updateApp }
            return before.battery < 20 ? .charge : .officialWorkflow
        }
        guard after.band == band, before.read < after.read, after.read <= now,
              components(after.version) != nil, (0...100).contains(after.battery) else { return nil }
        if after.version == installed { return .unchanged }
        if after.version != offered { return .unexpectedVersion }
        if !recordingsIntact { return .checkRecordings }
        return sensorsRequalified ? .reconciled : .requalifySensors
    }
}

// B317 · F93. A separately authorized account summary. Never return workouts or journal contents.
struct WebComparison {
    struct Period {
        let profile: UUID
        let activity: ActivityPeriod
        let evidence: CalibrationTimeline.Evidence
    }
    let profile, session: UUID
    let access: ServiceGrant
    let privacy: StatVisibility

    func sessionsPerDay(from prior: Period, to current: Period, asOf now: Date)
        -> (prior: Double?, current: Double?, change: Double?)? {
        let a = prior.activity, b = current.activity
        let audience = StatVisibility.Surface.group("web-" + session.uuidString)
        guard prior.profile == profile, current.profile == profile,
              prior.evidence == .available, current.evidence == .available,
              a.calendar == b.calendar, a.unit == b.unit, a.interval.end == b.interval.start,
              b.interval.end <= now, access.access(for: "WHOOP", scope: "F93", at: now) != nil,
              privacy.visible(on: audience, at: now).contains("activityFrequency"),
              !privacy.hidden.contains(where: { $0.start < b.interval.end && a.interval.start < $0.end })
        else { return nil }
        var setup = CalibrationTimeline.Setup()
        setup.confirmed[.web] = [.account]
        setup.confirmed[.trends] = [.priorData, .selectedPeriod]
        let timeline = CalibrationTimeline(asOf: now, calendar: b.calendar)
        guard [.web, CalibrationTimeline.Feature.trends].allSatisfy({
            timeline.progress(for: $0, evidence: .available, setup: setup).canShowResult
        }) else { return nil }
        return (a.sessionsPerDay, b.sessionsPerDay, b.change(from: a)?.sessionsPerDay)
    }
}

// B318 · F99. Offline Android permission and revision reconciliation for MG LIFE.
// Returns only eligible record references. No Android collector is available on iPhone.
struct HealthConnectReview {
    enum Platform { case android, iPhone }
    enum Direction { case read, write }
    enum Kind {
        case exercise, calories, distance, weight, height, bodyFat, leanMass
        case steps, sleep, restingHeartRate, respiratoryRate, oxygen

        func supports(_ direction: Direction) -> Bool {
            switch self {
            case .exercise, .calories: return true
            case .distance, .weight, .height, .bodyFat, .leanMass: return direction == .read
            case .steps, .sleep, .restingHeartRate, .respiratoryRate, .oxygen: return direction == .write
            }
        }
    }
    struct Key: Hashable {
        let source, record: UUID
        let kind: Kind
    }
    struct Revision: Equatable {
        let key: Key
        var profile: UUID
        var version: Int
        var revised: Date
        var origin: UUID
        var evidence: CalibrationTimeline.Evidence
        var removed: Bool
    }
    let platform: Platform
    let profile, local: UUID
    let permissions: [Direction: Set<Kind>] // Current Android grants for this profile.

    func eligible(_ rows: [Revision], direction: Direction, at now: Date) -> [Key: Int]? {
        guard platform == .android, let types = permissions[direction] else { return nil }
        let scoped = rows.filter { $0.profile == profile && $0.revised <= now &&
            types.contains($0.key.kind) && $0.key.kind.supports(direction) }
        var accepted = [Key: Int]()
        for (key, history) in Dictionary(grouping: scoped, by: \.key) {
            guard let latest = history.max(by: { $0.version < $1.version }), latest.version > 0,
                  history.allSatisfy({ $0.version == latest.version ? $0 == latest : $0.revised <= latest.revised }),
                  !latest.removed, latest.evidence == .available,
                  (key.source == local) == (direction == .write),
                  (latest.origin == local) == (direction == .write) else { continue }
            accepted[key] = latest.version
        }
        return accepted
    }
}
