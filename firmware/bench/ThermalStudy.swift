import Foundation

// B226 / F49. Neither an R18 code nor event 17 identifies a calibrated skin sensor.
enum ThermalStudy {
    enum Wrist { case left, right }
    enum Contact { case unknown, off, settling, settled }

    // Issued only after verification for this wearer, selected MG, firmware and clock.
    // Changing any of them requires a new scope. No default settling or coverage rule.
    struct Calibration: Equatable {
        let scope: UUID
        let site: Wrist
        let revision: UUID
        let validCelsius: ClosedRange<Double>
        let settlingSeconds: TimeInterval
        let minimumCoverage: Double
    }

    struct Exposure {
        let interval: DateInterval  // measured support only, never inferred from the next receipt
        let contact: Contact
        let calibration: Calibration?
        let celsius: Double?
    }

    struct Night {
        let recovery: CalibrationTimeline.Night
        let window: DateInterval
        let calibration: Calibration
        let coveredSeconds: TimeInterval
        var excludedSeconds: TimeInterval { window.duration - coveredSeconds }
        let meanCelsius: Double
        let baselineApproved: Bool

        // A recovery label must already be independently qualified. Only an explicitly
        // verified historical observation may supply a baseline, never a pending result.
        init?(recovery: CalibrationTimeline.Night, window: DateInterval, calibration: Calibration?,
              exposures: [Exposure], baselineApproved: Bool = false) {
            guard let calibration, recovery.kind == .recovery, !recovery.id.isEmpty,
                  !recovery.excluded.contains(.skinTemperature), recovery.wake == window.end,
                  window.duration.isFinite, window.duration > 0,
                  calibration.validCelsius.lowerBound.isFinite, calibration.validCelsius.upperBound.isFinite,
                  calibration.validCelsius.lowerBound < calibration.validCelsius.upperBound,
                  calibration.settlingSeconds.isFinite, calibration.settlingSeconds > 0,
                  calibration.minimumCoverage > 0, calibration.minimumCoverage <= 1 else { return nil }
            var last = window.start, contactStart: Date?
            var previous = Contact.unknown
            var covered = 0.0, weighted = 0.0
            for item in exposures {
                let interval = item.interval
                guard interval.start >= last, interval.duration > 0, interval.end <= window.end,
                      item.calibration == nil || item.calibration == calibration else { return nil }
                if interval.start != last || (previous == .settled && item.contact == .settling) {
                    contactStart = nil
                }
                last = interval.end
                previous = item.contact
                guard item.contact == .settling || item.contact == .settled,
                      item.calibration != nil, let value = item.celsius,
                      calibration.validCelsius.contains(value) else {
                    contactStart = nil
                    continue
                }
                let start = contactStart ?? interval.start
                contactStart = start
                guard item.contact == .settled else { continue }
                let ready = start.addingTimeInterval(calibration.settlingSeconds)
                let duration = max(0, interval.end.timeIntervalSince(max(ready, interval.start)))
                covered += duration
                weighted += duration * value
            }
            guard covered > 0, covered <= window.duration,
                  covered / window.duration >= calibration.minimumCoverage,
                  weighted.isFinite, (weighted / covered).isFinite else { return nil }
            self.recovery = recovery
            self.window = window
            self.calibration = calibration
            self.coveredSeconds = covered
            self.meanCelsius = weighted / covered
            self.baselineApproved = baselineApproved
        }
    }

    struct Deviation {
        let label: String
        let baselineCelsius: Double
        let deltaCelsius: Double
    }

    // Equal weight per prior qualified recovery in the prespecified comparison set.
    static func compare(_ current: Night, prior: [Night], calendar: Calendar) -> Deviation? {
        var end = Date.distantPast, total = 0.0
        for night in prior {
            guard night.baselineApproved, night.calibration == current.calibration,
                  night.window.start >= end, night.window.end <= current.window.start else { return nil }
            end = night.window.end
            total += night.meanCelsius
        }
        let timeline = CalibrationTimeline(asOf: current.recovery.wake, calendar: calendar,
                                           nights: prior.map(\.recovery) + [current.recovery])
        let progress = timeline.progress(for: .skinTemperature, evidence: .accuracyPending)
        guard !prior.isEmpty, timeline.recoveries == prior.count + 1, let label = progress.experimentalLabel,
              total.isFinite else { return nil }
        let baseline = total / Double(prior.count)
        let delta = current.meanCelsius - baseline
        guard delta.isFinite else { return nil }
        return Deviation(label: label, baselineCelsius: baseline, deltaCelsius: delta)
    }
}
