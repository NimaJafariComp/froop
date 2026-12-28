import Foundation

extension FeatureCheck {
    static func sleepDetection() {
        // Seconds relative to local midnight. Alternating small angle changes avoid a flat sensor.
        func recording(dayOffset: Int = 0, full: Bool = false, pulse: Double = 58,
                       rest: Range<Int> = -3600..<25200, quietWake: Range<Int> = 0..<0,
                       moving: Range<Int> = 0..<0, variable: Range<Int> = 0..<0) -> [DetectionEpoch] {
            let bounds = full ? -43200..<43200 : -7200..<28800
            return stride(from: bounds.lowerBound, to: bounds.upperBound, by: 5).map { second in
                let still = rest.contains(second) && !moving.contains(second)
                let alternate = second.isMultiple(of: 10)
                let bpm = !still || quietWake.contains(second) ? 80 : pulse
                return DetectionEpoch(start: at(dayOffset * 86400 + second),
                                      bpm: bpm + (variable.contains(second) && alternate ? 12 : 0),
                                      accelerationG: still ? 0.01 : 0.09, rotationDPS: nil,
                                      angleDegrees: alternate ? 0 : (still ? 0.2 : 15), cadenceHz: 0)
            }
        }
        func detect(_ epochs: [DetectionEpoch], _ history: [SleepDetection] = []) -> SleepDetection? {
            SleepDetection.main(epochs, calendar: calendar, history: history)
        }
        let overnight = recording()
        let first = detect(overnight)!
        precondition(first.partialDay && first.priorNights == 0 && first.referenceDays == 0)
        precondition(first.window == span(-3600, 25200) && first.asleepSeconds == 28800)
        let full = detect(recording(full: true, moving: 0..<1200, variable: 1800..<2100))!
        precondition(!full.partialDay && full.awake == [span(0, 1200), span(1800, 2100)])
        precondition(full.asleepSeconds == 27300)
        // Exercise Oxford's row contract with synthetic labels only.
        var rows = stride(from: -3600, to: 25200, by: 30).map { (start: at($0), rawLabel: 2) }
        rows[0].rawLabel = 0
        rows[1].rawLabel = 4
        rows[120].rawLabel = 0
        let comparison = full.sleepNetAgreement(recordingID: 1, rows: rows)!
        precondition(comparison == (909, 1, 1, 49))
        precondition(full.sleepNetAgreement(recordingID: 2, rows: rows) == nil)
        precondition(full.sleepNetAgreement(recordingID: 1, rows: Array(rows.dropLast())) == nil)
        rows[0].rawLabel = -1
        precondition(full.sleepNetAgreement(recordingID: 1, rows: rows) == nil)
        rows[0] = rows[1]
        precondition(full.sleepNetAgreement(recordingID: 1, rows: rows) == nil)
        let joined = detect(recording(quietWake: 0..<2940))!
        precondition(joined.awake == [span(0, 2940)] && joined.window == first.window)
        precondition(detect(recording(quietWake: 0..<3000))?.window == span(3000, 25200))
        precondition(detect(recording(moving: 0..<3060))?.window == span(3060, 25200))
        precondition(detect(recording(rest: 0..<3600)) == nil)
        precondition(detect(recording(rest: 0..<3630))?.asleepSeconds == 3630)
        precondition(detect(recording(pulse: 79)) == nil)
        precondition(detect(Array(overnight.dropFirst(720))) == nil)
        precondition(detect(Array(overnight.dropLast(720))) == nil)
        precondition(detect(recording(full: true, pulse: 73, rest: -28800 ..< -14400)) == nil)
        precondition(detect(recording(pulse: 73)) != nil)
        var mixed = overnight
        mixed[2000].recordingID = 2
        precondition(detect(mixed) == nil)
        var gap = overnight
        gap.removeSubrange(2000..<2006)
        precondition(detect(gap) == nil)

        let prior = detect(recording(dayOffset: -30))!
        let history = [prior, prior, first, detect(recording(dayOffset: -31))!, detect(recording(dayOffset: 1))!]
        let learned = detect(overnight, history)!
        precondition(learned.priorNights == 1 && learned.referenceDays == 30)
        precondition(detect(overnight, history.reversed()) == learned)
        let conflict = detect(recording(dayOffset: -30, pulse: 60))!
        precondition(detect(overnight, [prior, conflict]) == first)
        precondition(detect(overnight, [conflict, prior]) == first)
        let previous = recording(dayOffset: -2)
        var east = calendar
        east.timeZone = TimeZone(identifier: "America/New_York")!
        let travel = SleepDetection.main(previous, calendar: east)!
        let replay = detect(previous, [prior])!
        precondition(detect(overnight, [detect(previous)!, travel, replay])?.priorNights == 1)
        precondition(detect(recording(pulse: .nan)) == nil)
        let elevated = recording(pulse: 68)
        precondition(detect(elevated) != nil && detect(elevated, history) == nil)
    }
}
