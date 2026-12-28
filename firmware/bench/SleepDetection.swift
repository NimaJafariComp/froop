import Foundation

/// Retrospective F34 proposal only. Heuristic thresholds, no trained model or F38 stages.
struct SleepDetection: Equatable {
    let window: DateInterval
    let awake: [DateInterval]
    let sleepingBPM: Double
    let priorNights: Int
    let referenceDays: Int
    let partialDay: Bool
    private let recordingID: Int
    private let observedThrough: Date

    var asleepSeconds: TimeInterval { window.duration - awake.reduce(0) { $0 + $1.duration } }

    // Calibrated on-wrist epochs within one local noon-to-noon period.
    static func main(_ epochs: [DetectionEpoch], calendar: Calendar, history: [Self] = []) -> Self? {
        guard DetectionEpoch.continuous(epochs), let start = epochs.first?.start, let end = epochs.last?.end,
              end.timeIntervalSince(start) > 70 * 60, epochs.count.isMultiple(of: 6),
              let today = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: start),
              let noon = calendar.date(byAdding: .day, value: start < today ? -1 : 0, to: today),
              let next = calendar.date(byAdding: .day, value: 1, to: noon), end <= next,
              let cutoff = calendar.date(byAdding: .day, value: -30, to: noon) else { return nil }
        let partial = start != noon || end != next
        guard let candidate = mainWindow(epochs, partial: partial) else { return nil }

        // Only earlier main proposals supplied as eligible by this replay, once per day.
        let eligible = history.filter { $0.window.end > cutoff && $0.observedThrough <= noon }
        var grouped = [Date: [Self]]()
        for night in eligible {
            // Rebuild the noon-day key in one calendar even after a time-zone change.
            let wake = night.window.end
            let offset = calendar.component(.hour, from: wake) < 12 ? -1 : 0
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: wake))
            else { continue }
            grouped[day, default: []].append(night)
        }
        let prior = grouped.compactMapValues { nights -> Double? in
            guard let first = nights.first, nights.allSatisfy({
                $0.window == first.window && $0.awake == first.awake && $0.sleepingBPM == first.sleepingBPM
            }) else { return nil }
            return first.sleepingBPM
        }
        let days = calendar.dateComponents([.day], from: prior.keys.min() ?? noon, to: noon).day ?? 0
        let baseline = prior.isEmpty ? nil : prior.values.sorted()[prior.count / 2]
        // Require movement and a pulse drop relative to both five-minute waking flanks.
        func wakingPulse(_ samples: ArraySlice<DetectionEpoch>) -> Double? {
            guard samples.filter({ $0.accelerationG >= 0.04 }).count >= 30 else { return nil }
            return samples.map(\.bpm).sorted()[30]
        }
        let left = candidate.lowerBound * 6
        let right = candidate.upperBound * 6
        guard let before = wakingPulse(epochs[(left - 60)..<left]),
              let after = wakingPulse(epochs[right..<(right + 60)]) else { return nil }
        let waking = min(before, after)

        // Walch-inspired inputs. Local pulse range is not beat-to-beat variability.
        var sleeping: [Int] = []
        for slot in candidate {
            let samples = epochs[(slot * 6)..<(slot * 6 + 6)]
            guard samples.allSatisfy({ $0.accelerationG < 0.04 }) else { continue }
            let bpm = samples.map(\.bpm)
            let hour = calendar.component(.hour, from: epochs[slot * 6].start)
            let fall = hour >= 20 || hour < 10 ? 5.0 : 10.0
            let ceiling = min(waking - fall, baseline.map { $0 + 8 } ?? waking)
            if bpm.max()! - bpm.min()! < 10 && bpm.reduce(0, +) / 6 <= ceiling {
                sleeping.append(slot)
            }
        }

        // Keep observed wake within sessions. Split at exactly 50 min until equality is resolved.
        var best: [Int] = []
        var current: [Int] = []
        for slot in sleeping {
            if let last = current.last, slot - last - 1 >= 100 {
                if current.count > best.count { best = current }
                current = []
            }
            current.append(slot)
        }
        if current.count > best.count { best = current }
        guard best.count > 120, let first = best.first, let last = best.last else { return nil }
        func time(_ slot: Int) -> Date { epochs[slot * 6].start }
        let awake = zip(best, best.dropFirst()).compactMap { a, b in
            b > a + 1 ? DateInterval(start: time(a + 1), end: time(b)) : nil
        }
        let bpm = best.flatMap { epochs[($0 * 6)..<($0 * 6 + 6)].map(\.bpm) }.sorted()
        return Self(window: DateInterval(start: time(first), end: time(last + 1)), awake: awake,
                    sleepingBPM: bpm[bpm.count / 2], priorNights: prior.count, referenceDays: days,
                    partialDay: partial, recordingID: epochs[0].recordingID, observedThrough: end)
    }

    /// Compare only the detected window with the same recording's Oxford asleep
    /// predictions.csv rows. Require resolved source times and all 30 s labels.
    /// Non-wear (-1) invalidates the comparison. Neither side is ground truth.
    func sleepNetAgreement(recordingID: Int, rows: [(start: Date, rawLabel: Int)])
        -> (bothSleep: Int, bothWake: Int, pulseOnlySleep: Int, oxfordOnlySleep: Int)? {
        guard recordingID == self.recordingID, Double(rows.count) * 30 == window.duration else { return nil }
        var sleep = 0, wake = 0, pulseOnly = 0, oxfordOnly = 0
        for (index, row) in rows.enumerated() {
            guard row.start == window.start.addingTimeInterval(Double(index) * 30),
                  (0...4).contains(row.rawLabel) else { return nil }
            let isAwake = awake.contains { $0.start <= row.start && row.start < $0.end }
            switch (isAwake, row.rawLabel == 0) {
            case (false, false): sleep += 1
            case (true, true): wake += 1
            case (false, true): pulseOnly += 1
            case (true, false): oxfordOnly += 1
            }
        }
        return (sleep, wake, pulseOnly, oxfordOnly)
    }

    // HDCZA-style centered five-minute median of 5 s angle changes, evaluated every 30 s.
    private static func mainWindow(_ epochs: [DetectionEpoch], partial: Bool) -> Range<Int>? {
        let changes = zip(epochs, epochs.dropFirst()).map { abs($0.angleDegrees - $1.angleDegrees) }
        let slots = 5..<(epochs.count / 6 - 5)
        let medians = slots.map { slot in
            let start = slot * 6 + 3 - 30
            let sorted = changes[start..<(start + 60)].sorted()
            return (sorted[29] + sorted[30]) / 2
        }
        // A partial night lacks a daily percentile. Use a fixed quiet-angle cutoff instead.
        let threshold = partial ? 2.0 : 15 * medians.sorted()[medians.count / 10]
        var blocks: [Range<Int>] = []
        var start = slots.lowerBound
        for slot in slots.lowerBound...slots.upperBound {
            if slot < slots.upperBound && medians[slot - slots.lowerBound] < threshold { continue }
            if slot - start > 60 {
                // Join under 60 minutes for window discovery only.
                if let previous = blocks.last, start - previous.upperBound < 120 {
                    start = previous.lowerBound
                    blocks.removeLast()
                }
                blocks.append(start..<slot)
            }
            start = slot + 1
        }
        guard let longest = blocks.max(by: { $0.count < $1.count }),
              longest.lowerBound >= 10, longest.upperBound <= epochs.count / 6 - 10 else { return nil }
        return longest
    }
}
