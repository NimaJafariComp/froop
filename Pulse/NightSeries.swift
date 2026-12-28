import Foundation

/// One qualified value per local wake date. Missing or ambiguous nights stay empty.
struct NightSeries {
    struct Observation {
        let date: Date
        let value: Double
        let method: String
    }

    let period: DateInterval
    let dates: [Date]
    let values: [Date: Double]
    private let methods: Set<String>
    var missing: [Date] { dates.filter { values[$0] == nil } }
    var mixedMethods: Bool { methods.count > 1 }
    var average: Double? {
        guard !values.isEmpty, !mixedMethods else { return nil }
        return dates.compactMap { values[$0] }.reduce(0, +) / Double(values.count)
    }

    init(period: DateInterval, readings: [Observation], calendar: Calendar = .current) {
        self.period = period
        let count = calendar.dateComponents([.day], from: period.start, to: period.end).day ?? 0
        dates = (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: period.start) }
        let grouped = Dictionary(grouping: readings.filter { period.start <= $0.date && $0.date < period.end }) {
            calendar.startOfDay(for: $0.date)
        }
        let valid = grouped.compactMapValues { items -> Observation? in
            guard items.count == 1, let item = items.first, item.value.isFinite, !item.method.isEmpty else { return nil }
            return item
        }
        values = valid.mapValues(\.value)
        methods = Set(valid.values.map(\.method))
    }

    func comparable(to prior: Self) -> Bool {
        methods == prior.methods && methods.count == 1
    }

    // Round the two labels first so the change matches the numbers on screen.
    var displayedAverage: Double? { average.map { ($0 * 10).rounded(.toNearestOrEven) / 10 } }

    func difference(from prior: Self, atDisplayPrecision: Bool = false) -> Double? {
        guard comparable(to: prior), dates.count == prior.dates.count, missing.isEmpty, prior.missing.isEmpty,
              let recent = atDisplayPrecision ? displayedAverage : average,
              let earlier = atDisplayPrecision ? prior.displayedAverage : prior.average else { return nil }
        let change = recent - earlier
        return atDisplayPrecision ? (change * 10).rounded() / 10 : change
    }

    /// The calendar keeps the entire visible month. Comparisons stop at the
    /// shorter month or the review cutoff, whichever comes first.
    struct Month {
        let full: DateInterval
        let visible: DateInterval
        let matched: DateInterval
        let previous: DateInterval
        let firstColumn: Int

        init?(through day: Date, monthsBack: Int, calendar: Calendar = .current) {
            guard monthsBack >= 0, let anchor = calendar.dateInterval(of: .month, for: day),
                  let date = calendar.date(byAdding: .month, value: -monthsBack, to: anchor.start),
                  let month = calendar.dateInterval(of: .month, for: date),
                  let earlier = calendar.dateInterval(of: .month, for: month.start.addingTimeInterval(-1)),
                  let cutoff = calendar.dateInterval(of: .day, for: day)?.end else { return nil }
            full = month
            visible = DateInterval(start: month.start, end: min(month.end, cutoff))
            firstColumn = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
            guard let recentDays = calendar.dateComponents([.day], from: month.start, to: visible.end).day,
                  let priorDays = calendar.dateComponents([.day], from: earlier.start, to: earlier.end).day,
                  let end = calendar.date(byAdding: .day, value: min(recentDays, priorDays), to: month.start),
                  let priorEnd = calendar.date(byAdding: .day, value: min(recentDays, priorDays), to: earlier.start) else { return nil }
            matched = DateInterval(start: month.start, end: end)
            previous = DateInterval(start: earlier.start, end: priorEnd)
        }
    }
}

/// Local experiments, never inputs to official scores, medical alerts or exports.
/// Compare a finished night with the preceding seven wake dates only.
struct NightEstimate: Sendable {
    struct Input: Sendable {
        let period: DateInterval
        var asleep: TimeInterval?
        var span: TimeInterval?
        var onset: Date?
        var lowBPM: Double?
        var variability: Double?
        var fromBand = false

        var continuity: Double? {
            guard let asleep, let span, asleep >= 7200, asleep <= span, span <= period.duration else { return nil }
            return asleep / span
        }
        var hasPulse: Bool {
            guard let lowBPM, let variability else { return false }
            return (30...220).contains(lowBPM) && (0...1700).contains(variability)
        }
    }

    let current: Input
    let priorSleep: [Input]
    let sleepNights, pulseNights: Int
    let usualSleep, usualBPM, usualVariability: Double?
    let midpointDeviationMinutes: Int?
    var durationReference: Double? { usualSleep.map { max(7 * 3600, $0) } }
    var sleep: Int? {
        guard let asleep = current.asleep, let continuity = current.continuity, let durationReference else { return nil }
        // Duration relative to personal history and continuity within the detected span.
        return Int((100 * min(1, asleep / durationReference) * continuity).rounded())
    }

    var recovery: Int? {
        guard current.hasPulse, let bpm = current.lowBPM, let ms = current.variability,
              let usualBPM, let usualVariability else { return nil }
        // Reduced-input RecoveryStudy rule. Each signal can move the midpoint by 25 points.
        func bounded(_ delta: Double) -> Double { max(-1, min(1, delta)) }
        let rate = bounded((usualBPM - bpm) / 10)
        let beats = bounded((ms - usualVariability) / max(10, usualVariability * 0.3))
        return Int((50 + 25 * (rate + beats)).rounded())
    }

    // Prefer the live recording when both baselines are ready. Never pool
    // the two interval scales or build a night out of mismatched sources.
    static func preferred(phone: NightEstimate, band: NightEstimate) -> NightEstimate {
        if !phone.current.hasPulse && !band.current.hasPulse {
            // Keep the stronger baseline visible while waiting for tonight's reading.
            return band.pulseNights > phone.pulseNights ? band : phone
        }
        if phone.recovery != nil || !band.current.hasPulse { return phone }
        if band.recovery != nil || !phone.current.hasPulse { return band }
        return band.pulseNights > phone.pulseNights ? band : phone
    }

    init(current: Input, history: [Input], calendar: Calendar = .current) {
        self.current = current
        let cutoff = calendar.date(byAdding: .day, value: -7, to: current.period.end) ?? current.period.start
        let prior = history.filter { $0.period.end >= cutoff && $0.period.end <= current.period.start }
        let unique = Dictionary(grouping: prior) { calendar.startOfDay(for: $0.period.end) }
            .values.compactMap { $0.count == 1 ? $0.first : nil }
        priorSleep = unique.filter { $0.continuity != nil }
        let durations = priorSleep.compactMap(\.asleep)
        let pulse = unique.filter { $0.hasPulse && $0.fromBand == current.fromBand }
        sleepNights = durations.count
        pulseNights = pulse.count
        func median(_ values: [Double]) -> Double? {
            guard values.count >= 3 else { return nil }
            let sorted = values.sorted()
            return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
        }
        // Fischer et al. (2021), midsleep standard deviation. Use local clock
        // minutes relative to midnight to keep 23:55 and 00:05 ten minutes apart.
        func midpoint(_ input: Input) -> Double? {
            guard input.continuity != nil, let start = input.onset, let span = input.span,
                  start >= input.period.start, start.addingTimeInterval(span) <= input.period.end else { return nil }
            let middle = start.addingTimeInterval(span / 2)
            let hour = calendar.component(.hour, from: middle)
            return Double((hour >= 12 ? hour - 24 : hour) * 60 + calendar.component(.minute, from: middle))
        }
        let earlier = unique.compactMap(midpoint)
        if let today = midpoint(current), earlier.count >= 3 {
            let all = earlier + [today]
            let mean = all.reduce(0, +) / Double(all.count)
            let variance = all.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) } / Double(all.count - 1)
            midpointDeviationMinutes = Int(variance.squareRoot().rounded())
        } else {
            midpointDeviationMinutes = nil
        }
        usualSleep = median(durations)
        usualBPM = median(pulse.compactMap(\.lowBPM))
        usualVariability = median(pulse.compactMap(\.variability))
    }
}

struct BreathingNight: Sendable {
    let rate: Double
    let blocks: Int
    let fromBand: Bool

    init?(rate: Double?, blocks: Int, fromBand: Bool) {
        guard let rate, (6...30).contains(rate), blocks >= 3 else { return nil }
        self.rate = rate
        self.blocks = blocks
        self.fromBand = fromBand
    }

    var source: String { fromBand ? "Band history" : "iPhone recording" }

    struct Week: Sendable {
        let current: BreathingNight?
        let prior: [Date: Double]
        let fromBand: Bool

        init(current: BreathingNight?, history: [Date: [BreathingNight]], endingOn day: Date, calendar: Calendar = .current) {
            self.current = current
            let end = calendar.startOfDay(for: day)
            var phone = [Date: Double](), band = [Date: Double]()
            for offset in 1...7 {
                guard let date = calendar.date(byAdding: .day, value: -offset, to: end),
                      let readings = history[date] else { continue }
                for reading in readings {
                    if reading.fromBand { band[date] = reading.rate }
                    else { phone[date] = reading.rate }
                }
            }
            fromBand = current?.fromBand ?? (band.count > phone.count)
            prior = fromBand ? band : phone
        }

        var baseline: Double? {
            let values = prior.values.sorted()
            guard values.count >= 3 else { return nil }
            return (values[(values.count - 1) / 2] + values[values.count / 2]) / 2
        }
    }
}
