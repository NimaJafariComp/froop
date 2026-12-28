import Foundation

enum CuffCalibrationCheck {
    static func check() {
        typealias Reading = CuffCalibration.Reading
        let group = UUID(), cuff = UUID()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func at(_ seconds: Int) -> Date { now.addingTimeInterval(Double(seconds)) }
        func row(_ offset: Int, purpose: Reading.Purpose = .setup, id: UUID = UUID(),
                 source: UUID? = nil, profile: UUID? = nil, accepted: Bool = true, lower: Int = 78) -> Reading {
            .init(id: id, setupID: profile ?? group, cuffID: source ?? cuff, date: at(offset),
                  systolicMMHg: 118, diastolicMMHg: lower, purpose: purpose, acceptedProtocol: accepted)
        }
        func build(_ rows: [Reading], age: Int = 30, completed: Bool = true,
                   expired: Bool = false, duration: Double = 18000, excluded: Bool = false,
                   frozen: Int = -150, wake: Int = -2000) -> CuffCalibration? {
            var input = CalibrationTimeline.Setup()
            input.ageInYears = age
            input.pressureUseExcluded = excluded
            input.cuffReadings = [at(-500), at(-400), at(-300)] // Must not leak into the new profile.
            let night = CalibrationTimeline.Night(id: "test", wake: at(wake), kind: .recovery, timeInBed: duration)
            return CuffCalibration(setupID: group, cuffID: cuff, questionnaireAt: completed ? at(-4000) : nil,
                expired: expired, readings: rows, setup: input,
                timeline: .init(asOf: at(frozen), calendar: calendar, nights: [night]), observedThrough: now)
        }
        let a = row(-600), b = row(-540), c = row(-480), comparison = row(-60, purpose: .heldOut)
        let rows = [c, a, comparison, b, a, row(-541), row(-4200), row(60),
                    row(-360, source: UUID()), row(-300, profile: UUID()), row(-240, lower: 119),
                    row(-180, accepted: false)]
        let result = build(rows)!
        precondition(result.accepted == [a, b, c] && result.progress.phase == .pending)
        precondition(!result.progress.canShowResult && result.progress.experimentalLabel == nil)
        precondition(result.progress.reminderDate == calendar.date(byAdding: .day, value: 30,
                                                                   to: calendar.startOfDay(for: c.date)))
        let window = DateInterval(start: at(-120), end: now)
        precondition(result.reference(window: window) == comparison)
        precondition(build(rows, frozen: -500)?.reference(window: window) == nil)
        precondition(build(rows, frozen: -100)?.reference(window: window) == nil)
        precondition(build(rows, wake: -30)?.reference(window: window) == nil)
        precondition(result.reference(window: .init(start: at(-120), end: at(1))) == nil)
        let tooClose = build([a, b, row(-119), comparison], frozen: -118)
        precondition(tooClose?.reference(window: .init(start: at(-117), end: now)) == nil)
        precondition(build(rows + [row(-50, purpose: .heldOut)])?.reference(window: window) == nil)
        precondition(build(rows + [row(-40)])?.reference(window: window) == nil)
        precondition(build(rows + [row(-60)]) == nil && build(rows + [row(-60, id: a.id)]) == nil)
        precondition(build([a, b, comparison])?.progress.action == .cuffReading)
        precondition(build(rows, completed: false)?.progress.action == .questionnaire)
        precondition(build(rows, duration: 17999)?.progress.action == .moreTimeInBed)
        for invalid in [build(rows, age: 17), build(rows, expired: true), build(rows, excluded: true)] {
            precondition(invalid != nil && invalid?.reference(window: window) == nil)
        }
    }
}
