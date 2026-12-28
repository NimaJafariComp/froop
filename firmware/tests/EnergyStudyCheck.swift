import Foundation

enum EnergyStudyCheck {
    static func check() {
        typealias Study = EnergyStudy
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func day(_ month: Int, _ date: Int) -> DateInterval {
            let local = calendar.date(from: DateComponents(year: 2024, month: month, day: date))!
            return calendar.dateInterval(of: .day, for: local)!
        }
        let normal = day(2, 20)
        let profile = Study.Profile(scope: UUID(), kilograms: 64)
        // Synthetic rates give 1 kcal/min sleeping, 1.25 sedentary, 4 to 8 gross while moving.
        let rule = Study.Rule(reviewedVersion: "fixture", profile: profile,
                              valid: .init(start: day(1, 1).start, end: day(12, 31).end),
                              calibrationRecordings: [1], lowestBPM: 40, highestRestBPM: 80,
                              quietG: 0.02, maximumG: 0.25, basalKcalPerKgMinute: 1.0 / 64,
                              sedentaryKcalPerKgMinute: 1.25 / 64,
                              exercise: [.init(bpm: 100, grossKcalPerKgMinute: 4.0 / 64),
                                         .init(bpm: 160, grossKcalPerKgMinute: 8.0 / 64)])
        func minute(_ index: Int, _ bpm: Double = 60, _ g: Double = 0.01,
                    _ context: Study.Minute.Context = .awake, on date: DateInterval = normal) -> Study.Minute {
            let start = date.start.addingTimeInterval(Double(index * 60))
            let epochs = (0..<12).map { i in
                DetectionEpoch(start: start.addingTimeInterval(Double(i * 5)), bpm: bpm, accelerationG: g,
                               rotationDPS: nil, angleDegrees: 0, cadenceHz: 0, recordingID: 2)
            }
            return .init(start: start, context: context, epochs: epochs)
        }
        func study(_ rows: [Study.Minute], date: DateInterval = normal, count: Int = 1,
                   asOf: Date? = nil, current: Study.Profile = profile, model: Study.Rule = rule,
                   inputs: CalibrationTimeline.Evidence = .available) -> Study? {
            let nights = (0..<count).map { i in
                CalibrationTimeline.Night(id: "n\(i)", wake: calendar.date(byAdding: .day, value: -i - 1, to: date.start)!,
                                          kind: .recovery)
            }
            return Study(day: date.start, asOf: asOf ?? date.end, calendar: calendar, nights: nights,
                         profile: current, rule: model, recordingID: 2, minutes: rows, inputs: inputs)
        }

        let minutes = [minute(0, 55, 0.01, .sleep), minute(1, 90), minute(2, 100, 0.1),
                       minute(3, 130, 0.1), minute(4, 160, 0.1)]
        let first = DateInterval(start: normal.start, duration: 300)
        let early = study(minutes, asOf: first.end)!
        precondition(early.progress.experimentalLabel == "Experimental — accuracy pending")
        precondition(!early.progress.canShowResult && early.progress.next?.remaining == 13)
        precondition(early.coveredSeconds == 300 && early.missingSeconds == 0 && early.daily == nil)
        let sum = early.energy(in: first)!
        precondition(sum.basal == 5 && sum.resting == 5.25 && sum.active == 15 && sum.total == 20.25)
        precondition(early.energy(in: .init(start: minutes[2].start, duration: 180))?.total == 18)
        precondition(study(minutes, count: 0) == nil && study(minutes, count: 13)?.progress.next?.remaining == 1)
        precondition(study(minutes, count: 14)?.progress.next == nil)
        precondition(study(minutes, inputs: .accuracyPending) == nil)
        precondition(study(minutes, asOf: minutes[4].start) == nil)
        precondition(study(minutes + [minutes[4]]) == nil)

        var reference = Study.Calorimetry(recordingID: 2, interval: first, intensity: .mixed,
                                          independent: true, grossKcal: 22.5)
        let error = early.error(against: reference)!
        precondition(error.signedKcal == -2.25 && error.absoluteFraction == 0.1)
        let trials: [(Int, Study.Calorimetry.Intensity, Double)] = [
            (1, .rest, 1.25), (2, .light, 4), (3, .moderate, 6), (4, .vigorous, 8)
        ]
        for (i, intensity, expected) in trials {
            let trial = Study.Calorimetry(recordingID: 2, interval: .init(start: minutes[i].start, duration: 60),
                                          intensity: intensity, independent: true, grossKcal: expected)
            let result = early.error(against: trial)!
            precondition(result.intensity == intensity && result.absoluteFraction == 0)
        }
        reference.independent = false
        precondition(early.error(against: reference) == nil)
        reference.independent = true
        reference.recordingID = 1
        precondition(early.error(against: reference) == nil)
        reference.recordingID = 2
        reference.grossKcal = 0
        precondition(early.error(against: reference) == nil)

        var bad = minutes
        bad[2].epochs.remove(at: 3)
        bad.remove(at: 1)
        let gaps = study(bad, asOf: first.end)!
        precondition(gaps.missingSeconds == 120 && gaps.coveredSeconds == 180 && gaps.energy(in: first) == nil)
        reference.grossKcal = 22.5
        precondition(gaps.error(against: reference) == nil)
        precondition(gaps.energy(in: .init(start: minutes[3].start, duration: 120))?.total == 14)
        bad[0].epochs[1].recordingID = 3
        precondition(study(bad) == nil)
        precondition(study([minute(0, 130), minute(1, 80, 0.1), minute(2, 95, 0.1),
                            minute(3, 161, 0.1), minute(4, 100, 0.1, .sleep), minute(5, 60, 0.01, .unknown),
                            minute(6, 100, 0.3), minute(7, 39)]) == nil)
        var changed = profile
        changed.kilograms = 65
        precondition(study(minutes, current: changed) == nil)
        var invalid = rule
        invalid.calibrationRecordings = [2]
        precondition(study(minutes, model: invalid) == nil)
        invalid = rule
        invalid.exercise[1].bpm = 100
        precondition(study(minutes, model: invalid) == nil)
        invalid = rule
        invalid.basalKcalPerKgMinute = .nan
        precondition(study(minutes, model: invalid) == nil)
        invalid = rule
        invalid.valid = DateInterval(start: normal.start, duration: 180)
        precondition(study(minutes, model: invalid)?.coveredSeconds == 180)

        for (date, hours) in [(normal, 24), (day(3, 10), 23), (day(11, 3), 25)] {
            let count = 60 * hours
            var rows = (0..<count).map { minute($0, 60, 0.01, .sleep, on: date) }
            rows[10] = minute(10, 130, 0.1, on: date)
            let full = study(rows, date: date)!
            precondition(full.missingSeconds == 0 && full.coveredSeconds == Double(hours * 3600))
            precondition(full.daily?.basal == Double(count) && full.daily?.total == Double(count + 5))
            precondition(full.energy(in: .init(start: rows[10].start, duration: 60))?.active == 5)
            rows.remove(at: 11)
            let partial = study(rows, date: date)!
            precondition(partial.missingSeconds == 60 && partial.daily == nil)
        }
    }
}
