import Foundation

// B237 / F60. Only entered reference pairs. No pressure estimator or inferred readings.
struct CuffCalibration {
    struct Reading: Equatable {
        enum Purpose { case setup, heldOut }
        let id: UUID
        let setupID: UUID // One wearer, selected MG, cuff and calibration revision.
        let cuffID: UUID
        let date: Date
        let systolicMMHg, diastolicMMHg: Int
        let purpose: Purpose
        let acceptedProtocol: Bool // Confirmed same measurement, verified cuff, units and conditions.
    }

    let accepted: [Reading]
    let progress: CalibrationTimeline.Progress
    private let heldOut: [Reading]
    private let frozenAt, observedThrough: Date
    private let changedSetup: Bool

    // Supply the eligibility snapshot frozen before the held-out comparison.
    init?(setupID: UUID, cuffID: UUID, questionnaireAt: Date?, expired: Bool,
          readings: [Reading], setup: CalibrationTimeline.Setup, timeline: CalibrationTimeline,
          observedThrough: Date) {
        guard observedThrough >= timeline.asOf, observedThrough <= .distantFuture else { return nil }
        self.observedThrough = observedThrough
        frozenAt = timeline.asOf
        let complete = questionnaireAt.map { $0 > .distantPast && $0 <= timeline.asOf } == true
        var byID = [UUID: Reading]()
        var byTime = [Date: Reading]()
        for row in readings where row.date <= observedThrough {
            guard byID[row.id] == nil || byID[row.id] == row else { return nil }
            byID[row.id] = row
            guard let questionnaireAt, complete, row.date >= questionnaireAt,
                  row.setupID == setupID, row.cuffID == cuffID, row.acceptedProtocol,
                  row.diastolicMMHg > 0, row.systolicMMHg > row.diastolicMMHg else { continue }
            // Do not select between competing values or use one measurement in both sets.
            guard byTime[row.date] == nil || byTime[row.date] == row else { return nil }
            byTime[row.date] = row
        }
        var input = setup
        input.questionnaireCompleted = complete
        let dates = byTime.values.filter { $0.purpose == .setup }.map(\.date)
        changedSetup = dates.contains { $0 > timeline.asOf }
        input.cuffReadings = CalibrationTimeline.cuffTimes(dates, through: timeline.asOf)
        accepted = input.cuffReadings.compactMap { byTime[$0] }
        heldOut = byTime.values.filter { $0.purpose == .heldOut }.sorted { $0.date < $1.date }
        progress = timeline.progress(for: .bloodPressure, evidence: expired ? .expired : .pending, setup: input)
    }

    // A later setup reading invalidates a comparison made against an older frozen setup.
    // The caller defines the prespecified reference window, independently of its readings.
    func reference(window: DateInterval) -> Reading? {
        guard !changedSetup, progress.phase == .pending, accepted.count >= 3, let last = accepted.last,
              frozenAt < window.start, window.duration > 0, window.end <= observedThrough else { return nil }
        let matches = heldOut.filter { $0.date >= window.start && $0.date < window.end }
        guard matches.count == 1, matches[0].date.timeIntervalSince(last.date) >= 60 else { return nil }
        return matches[0]
    }
}
