import Foundation

// B227, F46/F47. EXP-04 research windows, evaluated against a reconciled main sleep.
// The recording ID binds one selected MG, clock domain and firmware revision.
struct RestingStudy {
    struct Pulse {
        let recordingID: Int
        let second: Date
        let bpm: Int
        let clean: Bool // Worn, settled, low motion and valid source time.
    }

    enum BeatScale: Int {
        case unresolved = 0, validatedMilliseconds = 1000, validated1024 = 1024
    }

    struct Packet {
        let recordingID: Int
        let ordinal: Int
        // Independently established beat boundary relative to window.start, never a receipt time.
        let startTick: Int
        let words: [UInt16] // Original within-packet order.
        let cleanNN: Bool // All normal, ordered, worn and artifact-free, no corrections.
    }

    struct Candidate {
        let progress: CalibrationTimeline.Progress
        let value: Double
        let observations: Int
        let window: DateInterval
    }

    let window: DateInterval
    private let recordingID: Int
    private let timeline: CalibrationTimeline

    init?(recordingID: Int, window: DateInterval, chosenAt: Date, mainSleep: DateInterval,
          disturbances: [DateInterval], nights: [CalibrationTimeline.Night], asOf: Date, calendar: Calendar) {
        guard recordingID > 0, chosenAt >= .distantPast, chosenAt <= window.start,
              window.duration == 300, mainSleep.start >= .distantPast, mainSleep.end <= .distantFuture,
              mainSleep.start <= window.start, window.end <= mainSleep.end,
              mainSleep.end <= asOf, asOf <= .distantFuture, calendar.isDate(mainSleep.end, inSameDayAs: asOf),
              nights.contains(where: { !$0.id.isEmpty && $0.wake == mainSleep.end && $0.kind == .recovery }),
              disturbances.allSatisfy({ $0.duration.isFinite && $0.duration > 0 &&
                  ($0.end <= window.start || $0.start >= window.end) }) else { return nil }
        self.recordingID = recordingID
        self.window = window
        timeline = CalibrationTimeline(asOf: asOf, calendar: calendar, nights: nights)
    }

    private func candidate(_ feature: CalibrationTimeline.Feature, _ value: Double, _ count: Int) -> Candidate? {
        let progress = timeline.progress(for: feature, evidence: .accuracyPending)
        guard progress.experimentalLabel != nil, value.isFinite else { return nil }
        return Candidate(progress: progress, value: value, observations: count, window: window)
    }

    // Equal-duration one-second bins only. Never fill missing bins or select the lowest rate.
    func restingBPM(_ bins: [Pulse]) -> Candidate? {
        guard bins.count == Int(window.duration) else { return nil }
        var sum = 0
        for (i, bin) in bins.enumerated() {
            guard bin.recordingID == recordingID, bin.clean, (30...220).contains(bin.bpm),
                  bin.second == window.start.addingTimeInterval(Double(i)) else { return nil }
            sum += bin.bpm
        }
        return candidate(.restingHeartRate, Double(sum) / Double(bins.count), bins.count)
    }

    // Whole clean intervals only. A gap anywhere invalidates this preselected comparison.
    func rmssdMS(_ packets: [Packet], scale: BeatScale) -> Candidate? {
        guard let result = Self.normalIntervals(packets, scale: scale, recordingID: recordingID) else { return nil }
        return candidate(.hrv, result.rmssdMS, result.count)
    }

    // The same 300-second normal-interval requirement applies to the B259 comparison.
    static func normalIntervals(_ packets: [Packet], scale: BeatScale,
                                recordingID: Int) -> (rmssdMS: Double, count: Int)? {
        let hz = scale.rawValue
        guard recordingID > 0, hz > 0, let first = packets.first, first.ordinal >= 0,
              first.startTick <= 0 else { return nil }
        let end = 300 * hz
        var tick = first.startTick, count = 0, sum = 0.0
        var last: Double?
        for (index, packet) in packets.enumerated() {
            guard packet.recordingID == recordingID, packet.cleanNN, !packet.words.isEmpty,
                  packet.ordinal >= first.ordinal, packet.ordinal - first.ordinal == index,
                  packet.startTick == tick else { return nil }
            for word in packet.words {
                let ms = Double(word) * 1000 / Double(hz)
                guard (300...2000).contains(ms) else { return nil }
                let start = tick
                tick += Int(word)
                if start < 0 || tick > end { continue }
                if let last { sum += (ms - last) * (ms - last) }
                count += 1
                last = ms
            }
        }
        guard tick >= end, count >= 2 else { return nil }
        return ((sum / Double(count - 1)).squareRoot(), count)
    }
}
