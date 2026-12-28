import Foundation

// B299 · F97. An authorized Withings snapshot for local review only.
struct ScaleImport {
    enum Method { case bodySmart, bodyComp, bodyScan }
    enum Region { case leftArm, rightArm, leftLeg, rightLeg, torso }
    enum Metric: Hashable {
        case weight, leanPercent, fatPercent
        case segmentFatPercent(Region), segmentMuscleMass(Region)
    }

    enum Quantity: Equatable {
        case mass(Decimal, UnitPreference), percent(Decimal)

        func normalized(for metric: Metric, method: Method) -> Decimal? {
            switch metric {
            case .segmentFatPercent, .segmentMuscleMass: guard method == .bodyScan else { return nil }
            default: break
            }
            switch (metric, self) {
            case (.weight, .mass(let value, let units)),
                 (.segmentMuscleMass, .mass(let value, let units)):
                let kg = units.kilograms(fromMass: value)
                return !kg.isNaN && kg > 0 ? kg : nil
            case (.leanPercent, .percent(let value)), (.fatPercent, .percent(let value)),
                 (.segmentFatPercent, .percent(let value)):
                return !value.isNaN && (0...100).contains(value) ? value : nil
            default: return nil
            }
        }
    }

    struct WeighIn: Equatable {
        var measured: Date
        var zone: TimeZone
        var method: Method
        var fields: [Metric: Quantity]
    }

    struct Connection {
        let profile: UUID
        let grant: ServiceGrant
    }

    struct Revision {
        var profile: UUID
        var id: UUID
        var number: Int
        var received: Date
        var sample: WeighIn? // Complete replacement. A nil sample withdraws this weigh-in.
    }

    let progress: CalibrationTimeline.Progress
    let records: [UUID: WeighIn]

    // Compare only like methods, metrics and regions. Keep the original units in records.
    func series(_ metric: Metric, method: Method) -> [(id: UUID, measured: Date, value: Decimal)] {
        records.compactMap { id, sample in
            guard sample.method == method,
                  let value = sample.fields[metric]?.normalized(for: metric, method: method) else { return nil }
            return (id, sample.measured, value)
        }.sorted {
            if $0.measured == $1.measured { return $0.id.uuidString < $1.id.uuidString }
            return $0.measured < $1.measured
        }
    }

    init?(_ revisions: [Revision], profile: UUID, connection: Connection?, asOf: Date, calendar: Calendar,
          evidence: CalibrationTimeline.Evidence = .unverified) {
        guard asOf > .distantPast, asOf < .distantFuture else { return nil }
        var setup = CalibrationTimeline.Setup()
        var records = [UUID: WeighIn]()
        // F97 is a local approval scope for this selected profile, not an OAuth scope.
        if let connection, connection.profile == profile,
           connection.grant.access(for: "Withings", scope: "F97", at: asOf) != nil {
            setup.confirmed[.withings] = [.partnerApproval]
            let visible = revisions.filter { evidence == .available && $0.profile == profile && $0.received <= asOf }
            for (id, versions) in Dictionary(grouping: visible, by: \.id) {
                // Resolve every known revision before checking renewal to avoid replaying a deleted entry.
                guard let number = versions.map(\.number).max(), number >= 0 else { return nil }
                let latest = versions.filter { $0.number == number }
                guard let current = latest.first(where: { $0.received >= connection.grant.issued }) else { continue }
                guard latest.allSatisfy({ $0.sample == current.sample }) else { return nil }
                guard let sample = current.sample else { continue }
                guard sample.measured > .distantPast, latest.allSatisfy({ sample.measured <= $0.received }),
                      !sample.fields.isEmpty, sample.fields.allSatisfy({
                        $0.value.normalized(for: $0.key, method: sample.method) != nil
                      }) else { return nil }
                records[id] = sample
            }
            if !records.isEmpty { setup.confirmed[.withings, default: []].insert(.acceptedSample) }
        }
        progress = CalibrationTimeline(asOf: asOf, calendar: calendar)
            .progress(for: .withings, evidence: evidence, setup: setup)
        self.records = progress.canShowResult ? records : [:]
    }
}
