import Foundation

// B259. Isolated F53 comparison. Scope binds the wearer, selected MG, compatible
// clocks, mounting, motion calibration and independently established beat units.
struct StressStudy {
    enum Context { case awakeRest, otherAwake, workout, sleep }

    struct Rule: Equatable {
        let scope: UUID
        let minimumDays: Int
        let maximumDelay: TimeInterval
        let quietG, quietDPS: Double
        let scale: RestingStudy.BeatScale
    }

    struct Window: Equatable {
        fileprivate let rule: Rule
        let time: DateInterval
        let received: Date
        let context: Context
        let moving: Bool
        let bpm, rmssdMS: Double
        let recordingID: Int
        let intervals: Int
    }

    struct Candidate {
        let window: Window
        let baseline: [Window]
        let progress: CalibrationTimeline.Progress
        let pulseRank, inverseVariabilityRank: Double
        var score: Double { 1.5 * (pulseRank + inverseVariabilityRank) }
        var latency: TimeInterval { window.received.timeIntervalSince(window.time.end) }
    }

    let rule: Rule
    let calendar: Calendar

    // Context must cover the entire window. Match study inputs on the source clock,
    // including normal intervals during exertion. A low motion observation cannot
    // identify a workout or certify the signal quality of a beat packet.
    func measure(epochs: [DetectionEpoch], packets: [RestingStudy.Packet], context: Context?,
                 received: Date, inputs: CalibrationTimeline.Evidence) -> Window? {
        guard inputs == .available, let context, epochs.count == 60, let first = epochs.first,
              let last = epochs.last, DetectionEpoch.continuous(epochs),
              received >= last.end, received < .distantFuture,
              rule.quietG.isFinite, (0...16).contains(rule.quietG),
              rule.quietDPS.isFinite, (0...4000).contains(rule.quietDPS),
              epochs.allSatisfy({ $0.rotationDPS != nil && (30...220).contains($0.bpm) }),
              let nn = RestingStudy.normalIntervals(packets, scale: rule.scale, recordingID: first.recordingID)
        else { return nil }
        let moving = epochs.contains {
            $0.accelerationG > rule.quietG || ($0.rotationDPS ?? .infinity) > rule.quietDPS
        }
        guard !moving || context != .awakeRest else { return nil }
        return Window(rule: rule, time: DateInterval(start: first.start, end: last.end),
                      received: received, context: context, moving: moving,
                      bpm: epochs.reduce(0) { $0 + $1.bpm } / Double(epochs.count),
                      rmssdMS: nn.rmssdMS, recordingID: first.recordingID, intervals: nn.count)
    }

    // Use only the same local clock slot from each preceding date. Never pick
    // the better of two readings on a repeated hour. Freeze before the test window.
    func compare(_ current: Window, history: [Window], nights: [CalibrationTimeline.Night],
                 asOf: Date, live: Bool) -> Candidate? {
        guard current.rule == rule, current.received <= asOf, asOf < .distantFuture,
              (2...14).contains(rule.minimumDays), rule.maximumDelay.isFinite, rule.maximumDelay >= 0,
              !live || asOf.timeIntervalSince(current.time.end) <= rule.maximumDelay else { return nil }
        let stamp = current.time.start
        let day = calendar.startOfDay(for: stamp)
        guard let limit = calendar.date(byAdding: .day, value: -14, to: day) else { return nil }
        let slot = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: stamp)
        let eligible = history.filter {
            $0.rule == rule && $0.received <= stamp && $0.time.start >= limit && $0.time.start < day &&
            calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: $0.time.start) == slot
        }
        let dates = Dictionary(grouping: eligible) { calendar.startOfDay(for: $0.time.start) }
        let prior = dates.values.compactMap { rows -> Window? in
            guard let first = rows.first, rows.allSatisfy({ $0 == first }),
                  first.context == current.context, first.moving == current.moving else { return nil }
            return first
        }.sorted { $0.time.start < $1.time.start }
        let progress = CalibrationTimeline(asOf: current.time.end, calendar: calendar, nights: nights)
            .progress(for: .stress, evidence: .accuracyPending)
        guard progress.experimentalLabel != nil, prior.count >= rule.minimumDays else { return nil }
        // Independent empirical ranks, equal weight per day, ties at midrank.
        func rank(_ key: KeyPath<Window, Double>) -> Double {
            let x = current[keyPath: key]
            let points = prior.reduce(0.0) { sum, row in
                let v = row[keyPath: key]
                return sum + (v == x ? 0.5 : v < x ? 1 : 0)
            }
            return points / Double(prior.count)
        }
        return Candidate(window: current, baseline: prior, progress: progress,
                         pulseRank: rank(\.bpm), inverseVariabilityRank: 1 - rank(\.rmssdMS))
    }
}
