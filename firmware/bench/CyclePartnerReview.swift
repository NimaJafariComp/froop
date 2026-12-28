import Foundation

// B313 · F63/F98. Local outbound review of today's processed MG sleep only.
struct CyclePartnerReview {
    struct Connection {
        let scope, account: UUID
        let grant: ServiceGrant
        let evidence: CalibrationTimeline.Evidence // Current account, membership, device and regional eligibility.
        let ageInYears: Int?
    }

    struct Processed {
        let scope: UUID
        let cycle: SleepNeed.Cycle
        var processedAt: Date
        var automatic: Bool
        var asleepSeconds: Double
        var sleepEvidence, temperatureEvidence: CalibrationTimeline.Evidence
        var temperature: ThermalStudy.Night?
    }

    struct Preview: Equatable {
        let feature: CalibrationTimeline.Feature
        let wakeDay: Date
        let zone: TimeZone
        let asleepSeconds, skinCelsius: Double?
    }

    let context: RecoveryStudy
    let calibration: ThermalStudy.Calibration?
    let account: UUID
    var connection: Connection?
    var privacy: StatVisibility

    func preview(for feature: CalibrationTimeline.Feature, sample: Processed?) -> Preview? {
        let provider: String
        switch feature {
        case .naturalCycles: provider = "Natural Cycles"
        case .clue: provider = "Clue Plus"
        default: return nil
        }
        let now = context.asOf, calendar = context.calendar
        guard now > .distantPast, now < .distantFuture,
              let connection, connection.scope == context.scope, connection.account == account,
              let access = connection.grant.access(for: provider, scope: feature.rawValue, at: now), access != .free,
              let sample, sample.scope == context.scope, sample.automatic,
              let cycle = context.cycles.last, cycle == sample.cycle,
              cycle.onset >= connection.grant.issued, cycle.night.wake <= sample.processedAt, sample.processedAt <= now,
              calendar.isDate(cycle.night.wake, inSameDayAs: now), !cycle.night.excluded.contains(feature),
              sample.asleepSeconds > 0, sample.asleepSeconds <= cycle.inBed,
              !privacy.hidden.contains(where: { $0.start < cycle.night.wake && cycle.onset < $0.end })
        else { return nil }

        var end = Date.distantPast
        for entry in context.cycles {
            guard entry.zone == calendar.timeZone, entry.revision >= 0, entry.ordered(after: end),
                  entry.bed.end == entry.night.wake, entry.night.timeInBed.map({ $0 == entry.inBed }) ?? true
            else { return nil }
            end = entry.night.wake
        }
        let timeline = CalibrationTimeline(asOf: now, calendar: calendar, nights: context.cycles.map(\.night))
        var setup = CalibrationTimeline.Setup()
        setup.confirmed[.sleepDetection] = [.sleepDetected]
        guard timeline.sleeps == context.cycles.count,
              timeline.progress(for: .sleepDetection, evidence: sample.sleepEvidence, setup: setup).canShowResult
        else { return nil }

        let audience = StatVisibility.Surface.group(feature.rawValue + "-" + account.uuidString)
        let fields = privacy.visible(on: audience, at: now)
            .intersection(privacy.visible(on: audience, at: cycle.night.wake))
            .intersection(privacy.visible(on: audience, at: sample.processedAt))
        let sleep = fields.contains("sleep") ? sample.asleepSeconds : nil
        var celsius: Double?
        if fields.contains("skinCelsius"), let temperature = sample.temperature,
           temperature.recovery == cycle.night, temperature.window == cycle.bed,
           temperature.calibration == calibration, temperature.calibration.scope == context.scope,
           timeline.progress(for: .skinTemperature, evidence: sample.temperatureEvidence).canShowResult {
            celsius = temperature.meanCelsius
        }
        setup.ageInYears = connection.ageInYears
        setup.confirmed[feature] = [.partnerApproval, .processedSleep]
        if feature == .naturalCycles {
            // WHOOP permits processed sleep alone when overnight temperature is missing.
            guard sleep != nil else { return nil }
            setup.confirmed[feature]?.formUnion([.eligibleMember, .acceptedSample])
        } else if celsius != nil {
            setup.confirmed[feature]?.insert(.source(.skinTemperature))
        }
        guard timeline.progress(for: feature, evidence: connection.evidence, setup: setup).canShowResult else { return nil }
        return Preview(feature: feature, wakeDay: calendar.startOfDay(for: cycle.night.wake), zone: cycle.zone,
                       asleepSeconds: sleep, skinCelsius: celsius)
    }
}
