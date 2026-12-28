import Foundation

enum ScaleImportCheck {
    static func check() {
        typealias Scale = ScaleImport
        let profile = UUID(), other = UUID(), key = UUID()
        let now = Date(timeIntervalSince1970: 1_710_000_000)
        let issued = now.addingTimeInterval(-600)
        let zone = TimeZone(identifier: "America/Los_Angeles")!
        let calendar = Calendar(identifier: .gregorian)
        func access(_ owner: UUID = profile, provider: String = "Withings", scope: String = "F97",
                    from: Date = issued, revoked: Date? = nil, expiry: Date = now.addingTimeInterval(1)) -> Scale.Connection {
            .init(profile: owner, grant: ServiceGrant(provider: provider, access: .paid, scopes: [scope],
                                                      issued: from, expires: expiry, revoked: revoked))
        }
        func read(_ rows: [Scale.Revision], _ connection: Scale.Connection? = access(),
                  evidence: CalibrationTimeline.Evidence = .available) -> Scale? {
            Scale(rows, profile: profile, connection: connection, asOf: now, calendar: calendar, evidence: evidence)
        }
        let first = Scale.WeighIn(measured: now.addingTimeInterval(-86400), zone: zone, method: .bodyScan,
            fields: [.weight: .mass(150, .customary), .fatPercent: .percent(24), .leanPercent: .percent(76),
                     .segmentFatPercent(.leftArm): .percent(18), .segmentMuscleMass(.torso): .mass(20, .metric)])
        let a = Scale.Revision(profile: profile, id: key, number: 1, received: issued, sample: first)
        var retry = a
        retry.received = now
        var foreign = a
        foreign.profile = other
        foreign.number = 2
        foreign.sample = nil
        var b = a
        b.id = UUID()
        b.sample = .init(measured: issued, zone: zone, method: .bodyComp, fields: [.weight: .mass(68, .metric)])
        let imported = read([b, foreign, retry, a, a])!
        precondition(imported.progress.canShowResult && imported.progress.basis == .external)
        precondition(imported.records.count == 2 && imported.records[key] == first)
        let weights = imported.series(.weight, method: .bodyScan)
        precondition(weights.count == 1 && weights[0].measured == first.measured)
        precondition(weights[0].value == Decimal(6_803_885_550) / 100_000_000)
        precondition(imported.series(.weight, method: .bodyComp).first?.value == 68)
        precondition(imported.series(.leanPercent, method: .bodyComp).isEmpty)
        precondition(imported.series(.segmentFatPercent(.leftArm), method: .bodyScan).first?.value == 18)
        precondition(imported.series(.segmentFatPercent(.rightArm), method: .bodyScan).isEmpty)
        var recent = b
        recent.sample?.method = .bodyScan
        let ordered = read([recent, retry])!.series(.weight, method: .bodyScan)
        precondition(ordered.map(\.id) == [key, recent.id])
        recent.sample?.measured = first.measured
        let sameTime = read([recent, a])!.series(.weight, method: .bodyScan)
        precondition(sameTime.map(\.id) == [key, recent.id].sorted { $0.uuidString < $1.uuidString })

        var corrected = a
        corrected.number = 2
        corrected.sample?.fields = [.weight: .mass(69, .metric)]
        corrected.sample?.measured = issued
        precondition(read([retry, corrected, a])?.records[key] == corrected.sample)
        var removed = corrected
        removed.sample = nil
        precondition(read([corrected, removed]) == nil)
        removed.number = 3
        precondition(read([removed, retry, corrected])?.records.isEmpty == true)
        precondition(read([removed, retry], access(from: now))?.records.isEmpty == true)
        precondition(read([retry], access(from: now))?.records[key] == first)
        removed.received = now.addingTimeInterval(1)
        precondition(read([removed, retry])?.records[key] == first)
        for denied in [nil, access(other), access(provider: "other"), access(scope: "F98"),
                       access(revoked: now), access(expiry: now)] {
            let result = read([a], denied)!
            precondition(result.records.isEmpty && result.progress.action == .complete(.partnerApproval))
        }
        precondition(read([foreign])?.progress.action == .complete(.acceptedSample))
        precondition(read([a], evidence: .unverified)?.records.isEmpty == true)
        precondition(read([a], evidence: .syncing)?.records.isEmpty == true)
        var bad = b
        bad.sample?.measured = now
        precondition(read([bad]) == nil)
        bad = b
        for fields: [Scale.Metric: Scale.Quantity] in [
            [:], [.segmentMuscleMass(.torso): .mass(1, .metric)], [.weight: .mass(0, .metric)],
            [.fatPercent: .mass(18, .metric)], [.leanPercent: .percent(101)], [.fatPercent: .percent(-1)],
            [.weight: .percent(45)], [.weight: .mass(.nan, .metric)]
        ] {
            bad.sample?.fields = fields
            precondition(read([bad]) == nil)
        }
    }
}
