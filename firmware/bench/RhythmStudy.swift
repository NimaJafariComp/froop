import Foundation

/// B270 · F58/F59. Aggregate research evaluation of supplied, frozen decisions only.
/// No signal classifier, personal interpretation, notification or delivery evidence.
struct RhythmStudy {
    enum Route { case ecg, passive }

    struct Decision {
        enum Outcome { case flag, negative, lowRate, highRate, inconclusive, unreadable }
        let route: Route
        var recordingID: Int
        var interval: DateInterval
        var issued: Date
        var outcome: Outcome
    }

    struct Adjudication {
        enum Label { case episode(Int), negative, unresolved }
        var recordingID: Int // Link to the exact index window, not the reference monitor's own ID.
        var interval: DateInterval
        var reviewed: Date
        var independent: Bool
        var label: Label
    }

    struct Window {
        enum Context { case spot, wornAtRest, wornAsleep, ineligible }
        let recordingID: Int
        let interval: DateInterval
        var context: Context
        var qualified: Bool // Full contact, aligned source clock and usable ECG or passive pulse inputs.
        var decision: Decision?
        var ecg: Adjudication?
    }

    struct Report {
        var eligibleSeconds = 0.0, scoredSeconds = 0.0, comparableSeconds = 0.0
        var unadjudicatedSeconds = 0.0, unobservedSeconds = 0.0, ineligibleSeconds = 0.0
        var poorQuality = 0, missing = 0, inconclusive = 0, lowRate = 0, highRate = 0
        var episodes = 0, detected = 0, falseFlags = 0, trueNegatives = 0
        var notificationEligible = 0, falseAlerts = 0, unresolvedAlerts = 0
        var abstentions: Int { poorQuality + missing + inconclusive + lowRate + highRate }
        var coverage: Double? { eligibleSeconds > 0 ? scoredSeconds / eligibleSeconds : nil }
        var sensitivity: Double? { episodes > 0 ? Double(detected) / Double(episodes) : nil }
        var falseAlertsPerMonitoredDay: Double? {
            guard notificationsEvaluated, comparableSeconds > 0, unresolvedAlerts == 0 else { return nil }
            return Double(falseAlerts) * 86400 / comparableSeconds
        }
        fileprivate var notificationsEvaluated = false
    }

    // One held-out wearer, fixed eligibility, reviewed protocol and compatible clocks.
    // Authorization includes route-specific region and population review.
    let authorized: Set<Route>
    let reviewedProtocolFrozenAt: Date
    let monitoring: DateInterval
    let setup: CalibrationTimeline.Setup
    let noKnownDiagnosis: Bool
    let notificationsEnabled: Bool
    let calendar: Calendar
    let asOf: Date

    /// Supply the complete eligible wear ledger, including windows with no usable input.
    /// Each passive episode ID is assigned independently and remains stable across windows.
    func evaluate(_ route: Route, windows: [Window], priorNotification: Date? = nil) -> Report? {
        guard authorized.contains(route), !windows.isEmpty, asOf < .distantFuture,
              reviewedProtocolFrozenAt >= .distantPast, reviewedProtocolFrozenAt <= monitoring.start,
              monitoring.duration > 0, monitoring.end <= asOf,
              route == .ecg || noKnownDiagnosis else { return nil }
        let feature: CalibrationTimeline.Feature = route == .ecg ? .afib : .rhythm
        let timeline = CalibrationTimeline(asOf: asOf, calendar: calendar)
        guard timeline.progress(for: feature, evidence: .pending, setup: setup).phase == .pending else { return nil }

        var report = Report()
        report.notificationsEvaluated = route == .passive && notificationsEnabled
        var usedDays = Set<Date>()
        if let priorNotification {
            guard route == .passive, priorNotification >= .distantPast, priorNotification <= monitoring.start
            else { return nil }
            usedDays.insert(calendar.startOfDay(for: priorNotification))
        }
        var episodes = Set<Int>(), detected = Set<Int>(), spotIDs = Set<Int>()
        var flags = [(issued: Date, label: Adjudication.Label)]()
        var end = monitoring.start
        for window in windows {
            let time = window.interval
            guard window.recordingID > 0, time.duration > 0, time.start >= end, time.end <= monitoring.end
            else { return nil }
            report.unobservedSeconds += time.start.timeIntervalSince(end)
            end = time.end
            if route == .ecg {
                guard window.context == .spot, time.duration == 30,
                      spotIDs.insert(window.recordingID).inserted else { return nil }
            } else {
                guard window.context != .spot else { return nil }
                if window.context == .ineligible { report.ineligibleSeconds += time.duration; continue }
            }

            if let decision = window.decision {
                guard decision.route == route, decision.recordingID == window.recordingID,
                      decision.interval == time, decision.issued >= time.end, decision.issued <= asOf,
                      route == .ecg || (decision.outcome != .lowRate && decision.outcome != .highRate)
                else { return nil }
            }
            if let reference = window.ecg {
                guard reference.recordingID == window.recordingID, reference.interval == time,
                      reference.independent, reference.reviewed >= time.end,
                      window.decision.map({ reference.reviewed > $0.issued }) ?? true,
                      reference.reviewed <= asOf else { return nil }
            }

            report.eligibleSeconds += time.duration
            let label = window.ecg?.label ?? .unresolved
            switch label {
            case .episode(let id):
                guard id > 0 else { return nil }
                // Spot performance is per recording. Passive sensitivity is per distinct episode.
                episodes.insert(route == .ecg ? window.recordingID : id)
            case .unresolved: report.unadjudicatedSeconds += time.duration
            case .negative: break
            }

            guard window.qualified else { report.poorQuality += 1; continue }
            guard let decision = window.decision else { report.missing += 1; continue }
            switch decision.outcome {
            case .unreadable: report.poorQuality += 1; continue
            case .inconclusive: report.inconclusive += 1; continue
            case .lowRate: report.lowRate += 1; continue
            case .highRate: report.highRate += 1; continue
            case .flag: flags.append((decision.issued, label))
            case .negative: break
            }
            report.scoredSeconds += time.duration
            switch label {
            case .episode(let id):
                if decision.outcome == .flag { detected.insert(route == .ecg ? window.recordingID : id) }
            case .negative:
                if decision.outcome == .flag { report.falseFlags += 1 }
                else { report.trueNegatives += 1 }
            case .unresolved: continue
            }
            report.comparableSeconds += time.duration
        }
        report.unobservedSeconds += monitoring.end.timeIntervalSince(end)
        report.episodes = episodes.count
        report.detected = detected.count
        // Apply the day cap in decision order, without consulting the reference to select an event.
        if report.notificationsEvaluated {
            for flag in flags.sorted(by: { $0.issued < $1.issued }) {
                guard usedDays.insert(calendar.startOfDay(for: flag.issued)).inserted else { continue }
                report.notificationEligible += 1
                switch flag.label {
                case .negative: report.falseAlerts += 1
                case .unresolved: report.unresolvedAlerts += 1
                case .episode: break
                }
            }
        }
        return report
    }
}
