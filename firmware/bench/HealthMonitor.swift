import Foundation

// B253 / F52. Rebuild from reconciled records on every refresh, edit or late arrival.
// One scope binds the wearer, selected MG, fit, calibration and measurement definitions.
struct HealthMonitor {
    typealias Feature = CalibrationTimeline.Feature
    private static let vitals: [Feature: RecoveryStudy.Metric] = [
        .restingHeartRate: .restingBPM, .hrv: .rmssdMS, .respiratoryRate: .breathsPerMinute,
        .skinTemperature: .skinCelsius, .bloodOxygen: .oxygenPercent
    ]

    struct Reading: Equatable {
        let value: Double // bpm, ms, breaths/min, settled °C or SpO₂ percent
        let evidence: CalibrationTimeline.Evidence
    }

    struct Pressure: Equatable {
        let systolicMMHg, diastolicMMHg: Int
        let evidence: CalibrationTimeline.Evidence
    }

    struct Cycle: Equatable {
        let scope: UUID
        let night: CalibrationTimeline.Night
        let received: Date
        let readings: [Feature: Reading]
        var pressure: Pressure? // Separate qualified F60 output, never a cuff setup reading.
    }

    struct Pulse {
        let scope: UUID
        let connectedSince, at: Date
        let bpm: Int
        let evidence: CalibrationTimeline.Evidence
    }

    // Independently approved per-vital policy. No default window or clinical cutoffs.
    struct Policy {
        let revision: UUID
        let days, minimum: Int
        let typicalTail, outerTail: Double
        let approved: Bool
    }

    enum Change { case within, lower, higher, farLower, farHigher }
    struct Comparison {
        let typical, outer: ClosedRange<Double>
        let change: Change
    }

    struct Tile {
        let progress: CalibrationTimeline.Progress
        let value: Double?
        let policy: Policy?
        let prior: [Date: Double]
        let comparison: Comparison?
    }

    struct Alert: Hashable {
        let scope: UUID
        let day: Date
        let feature: Feature
    }

    let scope: UUID
    let day: Date
    let progress: CalibrationTimeline.Progress
    let liveBPM: Int?
    let pressure: Pressure?
    let pressureProgress: CalibrationTimeline.Progress
    private(set) var tiles = [Feature: Tile]()

    init(scope: UUID, asOf: Date, calendar: Calendar, cycles: [Cycle], policies: [Feature: Policy],
         setup: CalibrationTimeline.Setup = .init(), pulse: Pulse? = nil) {
        self.scope = scope
        day = calendar.startOfDay(for: asOf)
        if let pulse, pulse.scope == scope, pulse.evidence == .available {
            liveBPM = WorkoutOverlay.current((pulse.at, pulse.bpm), since: pulse.connectedSince, at: asOf)
        } else { liveBPM = nil }

        let accepted = cycles.filter {
            $0.scope == scope && !$0.night.id.isEmpty && $0.night.wake <= $0.received && $0.received <= asOf
        }
        let timeline = CalibrationTimeline(asOf: asOf, calendar: calendar, nights: accepted.map(\.night))
        progress = timeline.progress(for: .healthMonitor, evidence: .available)
        let byDay = Dictionary(grouping: accepted.filter { $0.night.kind == .recovery }) {
            calendar.startOfDay(for: $0.night.wake)
        }
        // Partial batches may add a missing field. Competing values need upstream reconciliation.
        func unique<T: Equatable>(_ rows: [T]) -> T? {
            guard let first = rows.first, rows.allSatisfy({ $0 == first }) else { return nil }
            return first
        }
        let today = timeline.credit(on: day, for: .healthMonitor) == .recovery ? byDay[day] ?? [] : []
        let pair = unique(today.compactMap(\.pressure)).flatMap {
            $0.diastolicMMHg > 0 && $0.systolicMMHg > $0.diastolicMMHg ? $0 : nil
        }
        pressureProgress = timeline.progress(for: .bloodPressure, evidence: pair?.evidence ?? .missingSignal, setup: setup)
        pressure = pressureProgress.canShowResult ? pair : nil

        for (feature, metric) in Self.vitals {
            func reading(_ rows: [Cycle]) -> Reading? {
                guard let item = unique(rows.compactMap({ $0.readings[feature] })),
                      metric.valid(item.value) else { return nil }
                return item
            }
            let item = reading(today)
            let status = timeline.progress(for: feature, evidence: item?.evidence ?? .missingSignal)
            let value = status.canShowResult ? item?.value : nil
            let policy = policies[feature]
            var prior = [Date: Double]()
            var comparison: Comparison?
            if let policy, policy.approved, policy.minimum >= 2, policy.days >= policy.minimum,
               policy.outerTail >= 0, policy.outerTail < policy.typicalTail, policy.typicalTail < 0.5,
               let start = calendar.date(byAdding: .day, value: -policy.days, to: day) {
                for (date, rows) in byDay where date >= start && date < day {
                    guard timeline.credit(on: date, for: feature) == .recovery,
                          timeline.credit(on: date, for: .healthMonitor) == .recovery,
                          let past = reading(rows), past.evidence == .available else { continue }
                    prior[date] = past.value
                }
                if let value, progress.phase == .ready, prior.count >= policy.minimum {
                    comparison = Self.compare(value, with: prior.values.sorted(), policy: policy)
                }
            }
            tiles[feature] = Tile(progress: status, value: value, policy: policy, prior: prior, comparison: comparison)
        }
    }

    // Equal-weight empirical quantiles, interpolated between adjacent ordered nights.
    private static func compare(_ value: Double, with sorted: [Double], policy: Policy) -> Comparison? {
        func quantile(_ p: Double) -> Double {
            let index = p * Double(sorted.count - 1)
            let left = Int(index), right = Int(index.rounded(.up))
            return sorted[left] + (sorted[right] - sorted[left]) * (index - Double(left))
        }
        let low = quantile(policy.typicalTail), high = quantile(1 - policy.typicalTail)
        let bottom = quantile(policy.outerTail), top = quantile(1 - policy.outerTail)
        guard bottom.isFinite, top.isFinite, bottom <= low, low < high, high <= top else { return nil }
        let change: Change = value < bottom ? .farLower : value > top ? .farHigher :
            value < low ? .lower : value > high ? .higher : .within
        return Comparison(typical: low...high, outer: bottom...top, change: change)
    }

    // Supply already issued keys on every replay. Never send or mark a notification here.
    func eligibleAlerts(enabled: Set<Feature>, permitted: Bool, issued: Set<Alert>) -> Set<Alert> {
        guard permitted else { return [] }
        return Set(enabled.compactMap { feature in
            guard let change = tiles[feature]?.comparison?.change, change != .within else { return nil }
            return Alert(scope: scope, day: day, feature: feature)
        }).subtracting(issued)
    }
}
