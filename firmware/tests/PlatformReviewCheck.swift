import Foundation

enum PlatformReviewCheck {
    static func check(month: (Int, Bool) -> ActivityPeriod) {
        let current = month(0, true), now = current.interval.end
        let profile = UUID(), session = UUID(), other = UUID()
        func grant(_ key: String, revoked: Date? = nil) -> ServiceGrant {
            .init(provider: "WHOOP", access: .paid, scopes: [key], issued: now.addingTimeInterval(-100),
                  expires: now.addingTimeInterval(100), revoked: revoked)
        }
        func update(_ offer: String = "50.44.1.0", app: Bool = true, revoked: Date? = nil) -> FirmwareUpdateReview {
            .init(band: profile, installed: "50.37.1.0", offered: offer,
                  eligibility: grant("F95", revoked: revoked), appCurrent: app)
        }
        var before = FirmwareUpdateReview.Observation(band: profile, version: "50.37.1.0", battery: 19, read: now)
        precondition(update().review(before, asOf: now) == .charge)
        before.battery = 20
        precondition(update(app: false).review(before, asOf: now) == .updateApp)
        precondition(update().review(before, asOf: now) == .officialWorkflow)
        precondition(update("50.44.1").review(before, asOf: now) == nil)
        precondition(update("50.37.1.0").review(before, asOf: now) == nil)
        precondition(update("50.9.1.0").review(before, asOf: now) == nil)
        precondition(update(revoked: now).review(before, asOf: now) == nil)
        let later = now.addingTimeInterval(1)
        precondition(update().review(before, asOf: later) == nil)
        var after = before
        after.read = later
        precondition(update().review(before, asOf: later, after: after) == .unchanged)
        after.version = "50.43.1.0"
        precondition(update().review(before, asOf: later, after: after) == .unexpectedVersion)
        after.version = "50.44.1.0"
        precondition(update().review(before, asOf: later, after: after) == .checkRecordings)
        precondition(update().review(before, asOf: later, after: after, recordingsIntact: true) == .requalifySensors)
        precondition(update().review(before, asOf: later, after: after,
                                     recordingsIntact: true, sensorsRequalified: true) == .reconciled)
        after.band = other
        precondition(update().review(before, asOf: later, after: after) == nil)

        let audience = StatVisibility.Surface.group("web-" + session.uuidString)
        func web(_ id: UUID, revoked: Date? = nil, hidden: [DateInterval] = []) -> WebComparison {
            .init(profile: profile, session: id, access: grant("F93", revoked: revoked),
                  privacy: .init(selected: ["activityFrequency"], hidden: hidden,
                                 authorized: [audience: ["activityFrequency"]]))
        }
        let jan = WebComparison.Period(profile: profile, activity: month(-1, true), evidence: .available)
        let feb = WebComparison.Period(profile: profile, activity: current, evidence: .available)
        let gap = WebComparison.Period(profile: profile, activity: month(-1, false), evidence: .available)
        precondition(web(session).sessionsPerDay(from: jan, to: feb, asOf: now)?.change == 1.0 / 29)
        let partial = web(session).sessionsPerDay(from: gap, to: feb, asOf: now)
        precondition(partial?.current != nil && partial?.prior == nil && partial?.change == nil)
        for denied in [web(other), web(session, revoked: now), web(session, hidden: [current.interval])] {
            precondition(denied.sessionsPerDay(from: jan, to: feb, asOf: now) == nil)
        }
        let foreign = WebComparison.Period(profile: other, activity: current, evidence: .available)
        precondition(web(session).sessionsPerDay(from: jan, to: foreign, asOf: now) == nil)

        typealias HC = HealthConnectReview
        func exchange(_ platform: HC.Platform, grants: Bool = true) -> HC {
            .init(platform: platform, profile: profile, local: session, permissions: grants ?
                [.read: [.exercise, .weight, .steps], .write: [.exercise, .weight, .steps]] : [:])
        }
        let android = exchange(.android)
        let id = UUID()
        func row(_ kind: HC.Kind, local: Bool = false) -> HC.Revision {
            let source = local ? session : other
            return .init(key: .init(source: source, record: id, kind: kind), profile: profile,
                         version: 1, revised: now, origin: source, evidence: .available, removed: false)
        }
        let weight = row(.weight), steps = row(.steps, local: true)
        var echo = row(.exercise)
        echo.origin = session
        var foreignRow = row(.exercise)
        foreignRow.profile = other
        let rows = [weight, weight, steps, row(.steps), row(.weight, local: true), echo, foreignRow, row(.sleep, local: true)]
        precondition(exchange(.iPhone).eligible(rows, direction: .read, at: now) == nil)
        precondition(exchange(.android, grants: false).eligible(rows, direction: .read, at: now) == nil)
        precondition(android.eligible(rows, direction: .read, at: now) == [weight.key: 1])
        precondition(android.eligible(rows, direction: .write, at: now) == [steps.key: 1])
        var deleted = weight
        deleted.removed = true
        precondition(android.eligible(rows + [deleted], direction: .read, at: now) == [:])
        deleted.version = 2
        precondition(android.eligible([deleted] + rows, direction: .read, at: now) == [:])
        deleted.removed = false
        deleted.evidence = .accuracyPending
        precondition(android.eligible(rows + [deleted], direction: .read, at: now) == [:])
    }
}
