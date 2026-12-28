import Foundation

enum CyclePartnerReviewCheck {
    static func check() {
        typealias Review = CyclePartnerReview
        typealias Feature = CalibrationTimeline.Feature
        let scope = UUID(), account = UUID()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = calendar.date(from: DateComponents(year: 2024, month: 3, day: 10, hour: 10))!
        func at(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }
        let cycles: [SleepNeed.Cycle] = (0...6).reversed().map { age in
            let wake = calendar.date(byAdding: .day, value: -age, to: at(-7200))!
            let night = CalibrationTimeline.Night(id: String(age), wake: wake, kind: .recovery)
            return .init(night: night, revision: 1, bed: .init(start: wake.addingTimeInterval(-28800), end: wake),
                         zone: calendar.timeZone)
        }
        let cycle = cycles.last!
        let calibration = ThermalStudy.Calibration(scope: scope, site: .left, revision: UUID(), validCelsius: 25...40,
                                                   settlingSeconds: 60, minimumCoverage: 0.95)
        let otherWrist = ThermalStudy.Calibration(scope: scope, site: .right, revision: calibration.revision,
                                                 validCelsius: 25...40, settlingSeconds: 60, minimumCoverage: 0.95)
        let exposure = ThermalStudy.Exposure(interval: cycle.bed, contact: .settled, calibration: calibration, celsius: 33)
        let temperature = ThermalStudy.Night(recovery: cycle.night, window: cycle.bed, calibration: calibration,
                                            exposures: [exposure])!
        let sample = Review.Processed(scope: scope, cycle: cycle, processedAt: at(-3600), automatic: true,
                                      asleepSeconds: 27000, sleepEvidence: .available, temperatureEvidence: .available,
                                      temperature: temperature)
        let all: Set<String> = ["sleep", "skinCelsius", "rmssdMS", "cycle"]
        func review(_ feature: Feature, history: [SleepNeed.Cycle] = cycles, wearer: UUID = scope,
                    partner: UUID = account, provider: String? = nil, key: String? = nil, age: Int? = 18,
                    access: ServiceGrant.Access = .trial, issued: Date = cycle.onset, revoked: Date? = nil,
                    expires: Date = at(60), evidence: CalibrationTimeline.Evidence = .available,
                    fields: Set<String> = all, hidden: [DateInterval] = [],
                    current: ThermalStudy.Calibration? = calibration) -> Review {
            let context = RecoveryStudy(scope: scope, cycles: history, calendar: calendar, asOf: now)
            let name = feature == .clue ? "Clue Plus" : "Natural Cycles"
            let grant = ServiceGrant(provider: provider ?? name, access: access, scopes: [key ?? feature.rawValue],
                                     issued: issued, expires: expires, revoked: revoked)
            let connection = Review.Connection(scope: wearer, account: partner, grant: grant, evidence: evidence,
                                               ageInYears: age)
            let audience = StatVisibility.Surface.group(feature.rawValue + "-" + account.uuidString)
            return Review(context: context, calibration: current, account: account, connection: connection,
                          privacy: .init(selected: all, hidden: hidden, authorized: [audience: fields]))
        }
        let stale = SleepNeed.Cycle(night: cycle.night, revision: 2, bed: cycle.bed, zone: cycle.zone)
        let wrongZone = SleepNeed.Cycle(night: cycles[0].night, revision: 1, bed: cycles[0].bed, zone: .gmt)
        for feature in [Feature.naturalCycles, .clue] {
            let base = review(feature)
            let expected = Review.Preview(feature: feature, wakeDay: calendar.startOfDay(for: now),
                                          zone: calendar.timeZone, asleepSeconds: 27000, skinCelsius: 33)
            precondition(base.preview(for: feature, sample: sample) == expected)
            precondition(base.preview(for: .cycleInsights, sample: sample) == nil)
            precondition(base.preview(for: feature == .clue ? .naturalCycles : .clue, sample: sample) == nil)
            precondition(base.preview(for: feature, sample: nil) == nil)
            var disconnected = base
            disconnected.connection = nil
            for denied in [disconnected, review(feature, wearer: UUID()), review(feature, partner: UUID()),
                           review(feature, provider: "other"), review(feature, key: "other"),
                           review(feature, access: .free), review(feature, evidence: .accuracyPending),
                           review(feature, issued: at(-35999)), review(feature, revoked: now), review(feature, expires: now),
                           review(feature, fields: ["rmssdMS", "cycle"]), review(feature, hidden: [cycle.bed]),
                           review(feature, hidden: [.init(start: sample.processedAt, duration: 1)]),
                           review(feature, history: cycles.dropLast() + [stale]),
                           review(feature, history: [wrongZone] + cycles.dropFirst())] {
                precondition(denied.preview(for: feature, sample: sample) == nil)
            }
            var row = sample
            row.sleepEvidence = .accuracyPending
            precondition(base.preview(for: feature, sample: row) == nil)
            row = sample
            row.automatic = false
            precondition(base.preview(for: feature, sample: row) == nil)
            row = sample
            row.asleepSeconds = 28801
            precondition(base.preview(for: feature, sample: row) == nil)
            row = sample
            row.processedAt = at(1)
            precondition(base.preview(for: feature, sample: row) == nil)

            let sleepOnly = feature == .clue ? nil : Review.Preview(feature: feature, wakeDay: expected.wakeDay,
                zone: expected.zone, asleepSeconds: 27000, skinCelsius: nil)
            row = sample
            row.temperatureEvidence = .pending
            precondition(base.preview(for: feature, sample: row) == sleepOnly)
            row = sample
            row.temperature = nil
            precondition(base.preview(for: feature, sample: row) == sleepOnly)
            for limited in [review(feature, history: Array(cycles.suffix(6))), review(feature, fields: ["sleep"]),
                            review(feature, current: nil), review(feature, current: otherWrist)] {
                precondition(limited.preview(for: feature, sample: sample) == sleepOnly)
            }
        }
        for age in [nil, 17] {
            precondition(review(.naturalCycles, age: age).preview(for: .naturalCycles, sample: sample) == nil)
        }
        let limited = review(.clue, age: nil, fields: ["skinCelsius"]).preview(for: .clue, sample: sample)
        precondition(limited?.skinCelsius == 33 && limited?.asleepSeconds == nil)
    }
}
