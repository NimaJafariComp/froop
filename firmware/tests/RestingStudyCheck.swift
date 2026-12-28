import Foundation

enum RestingStudyCheck {
    static func check() {
        typealias Night = CalibrationTimeline.Night
        typealias Packet = RestingStudy.Packet
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let start = Date(timeIntervalSinceReferenceDate: 3600)
        let sleep = DateInterval(start: start.addingTimeInterval(-600), duration: 1800)
        let night = Night(id: "main", wake: sleep.end, kind: .recovery)
        func study(_ nights: [Night], duration: Double = 300, chosen: Double = -60,
                   disturbed: [DateInterval] = []) -> RestingStudy? {
            RestingStudy(recordingID: 7, window: .init(start: start, duration: duration),
                         chosenAt: start.addingTimeInterval(chosen), mainSleep: sleep,
                         disturbances: disturbed, nights: nights, asOf: sleep.end.addingTimeInterval(60),
                         calendar: calendar)
        }
        precondition(study([night], duration: 299) == nil && study([night], chosen: 1) == nil)
        precondition(study([night], disturbed: [.init(start: start, duration: 1)]) == nil)
        for kind in [Night.Kind.sleep, .nap, .rejected, .accuracyPending] {
            precondition(study([.init(id: "main", wake: sleep.end, kind: kind)]) == nil)
        }
        guard let run = study([night], disturbed: [.init(start: start.addingTimeInterval(300), duration: 30)])
        else { preconditionFailure() }
        var bins = (0..<300).map { i in
            RestingStudy.Pulse(recordingID: 7, second: start.addingTimeInterval(Double(i)),
                               bpm: i < 150 ? 55 : 66, clean: true)
        }
        let resting = run.restingBPM(bins)
        precondition(resting?.value == 60.5 && resting?.observations == 300)
        precondition(resting?.progress.canShowResult == false && resting?.progress.experimentalLabel != nil)
        let packets = (0..<150).map {
            Packet(recordingID: 7, ordinal: 10 + $0, startTick: 2000 * $0, words: [900, 1100], cleanNN: true)
        }
        let hrv = run.rmssdMS(packets, scale: .validatedMilliseconds)
        precondition(hrv?.value == 200 && hrv?.observations == 300)
        precondition(hrv?.progress.canShowResult == false && hrv?.progress.experimentalLabel != nil)
        precondition(run.rmssdMS(packets, scale: .unresolved) == nil)
        precondition(run.rmssdMS(packets, scale: .validated1024) == nil)
        // Reversing one pair preserves the packet duration but makes its two boundary differences zero.
        var reversed = packets
        reversed[1] = Packet(recordingID: 7, ordinal: 11, startTick: 2000, words: [1100, 900], cleanNN: true)
        let ordered = run.rmssdMS(reversed, scale: .validatedMilliseconds)
        precondition(ordered?.value == (297.0 * 40_000 / 299).squareRoot())
        let ticks = Packet(recordingID: 7, ordinal: 1, startTick: 0,
                           words: Array(repeating: [UInt16(992), 1056], count: 150).flatMap { $0 }, cleanNN: true)
        precondition(run.rmssdMS([ticks], scale: .validated1024)?.value == 62.5)
        let edges = Packet(recordingID: 7, ordinal: 1, startTick: -100,
                           words: [800] + Array(repeating: UInt16(1000), count: 299) + [900], cleanNN: true)
        let constant = run.rmssdMS([edges], scale: .validatedMilliseconds)
        precondition(constant?.value == 0 && constant?.observations == 299)
        let padded = Packet(recordingID: 7, ordinal: 1, startTick: -2000,
                            words: [800, 1200] + Array(repeating: UInt16(1000), count: 300) + [900], cleanNN: true)
        let cropped = run.rmssdMS([padded], scale: .validatedMilliseconds)
        precondition(cropped?.value == 0 && cropped?.observations == 300)
        var excluded = night
        excluded.excluded = [.hrv]
        let limited = study([excluded])
        precondition(limited?.restingBPM(bins) != nil && limited?.rmssdMS(packets, scale: .validatedMilliseconds) == nil)
        let conflict = Night(id: "competing", wake: sleep.end.addingTimeInterval(1), kind: .recovery)
        precondition(study([night, conflict])?.restingBPM(bins) == nil)
        precondition(run.restingBPM(Array(bins.dropLast())) == nil)
        let second = bins[34].second
        for (id, time, rate, valid) in [(7, second, 0, true), (7, second, 55, false),
                                       (7, bins[35].second, 55, true), (8, second, 55, true)] {
            bins[34] = .init(recordingID: id, second: time, bpm: rate, clean: valid)
            precondition(run.restingBPM(bins) == nil)
        }
        precondition(run.rmssdMS(Array(packets.dropLast()), scale: .validatedMilliseconds) == nil)
        for (id, number, from, words, clean) in [
            (7, 11, 2000, [UInt16(900), 1100], false), (7, 11, 2001, [900, 1100], true),
            (7, 10, 2000, [900, 1100], true), (7, 12, 2000, [900, 1100], true),
            (8, 11, 2000, [900, 1100], true), (7, 11, 2000, [200, 1800], true),
            (7, 11, 2000, [], true), (7, 11, 2000, [900], true)
        ] {
            var bad = packets
            bad[1] = Packet(recordingID: id, ordinal: number, startTick: from, words: words, cleanNN: clean)
            precondition(run.rmssdMS(bad, scale: .validatedMilliseconds) == nil)
        }
    }
}
