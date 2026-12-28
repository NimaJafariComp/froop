import Foundation

@main
struct WindowCoverageCheck {
    private static func checkStages() {
        // Reproduce the final Python training script's independent synthetic check.
        var pulse = [Double]()
        for i in 0..<300 {
            let rate = 58 + (i / 30) % 5 * 2 + (i * 7) % 5
            pulse += Array(repeating: Double(rate), count: 30)
        }
        let period = DateInterval(start: Date(timeIntervalSince1970: 1_800_000_000), duration: 9000)
        let experiment = PulseStageExperiment.estimate(window: period, rates: pulse)!
        precondition(experiment.totals == [.awake: 1320, .light: 810, .deep: 5340])
        precondition(experiment.missing == 1530 && experiment.restorative == nil)
        precondition(PulseStageExperiment.estimate(window: period, rates: Array(pulse.dropLast())) == nil)
        precondition(PulseStageExperiment.estimate(window: period, rates: Array(repeating: 60, count: 9000)) == nil)
        pulse[600] = .nan
        precondition(PulseStageExperiment.estimate(window: period, rates: pulse) == nil)
        let window = DateInterval(start: Date(timeIntervalSince1970: 1_800_000_000), duration: 480)
        func span(_ name: SleepTimeline.Stage, _ start: Double, _ seconds: Double) -> SleepTimeline.Span {
            .init(stage: name, interval: .init(start: window.start.addingTimeInterval(start), duration: seconds))
        }
        let spans = [span(.awake, 0, 30), span(.deep, 30, 90), span(.awake, 120, 15),
                     span(.awake, 135, 15), span(.rem, 150, 120), span(.light, 270, 210)]
        let night = SleepTimeline(window: window, spans: spans)!
        precondition(night.asleep == 420 && night.restorative == 210 && night.interruptions == 1)
        precondition(night.span(at: spans[1].interval.start)?.stage == .deep && night.span(at: window.end) == nil)
        let partial = SleepTimeline(window: window, spans: [spans[1], spans[4]])!
        precondition(partial.missing == 270 && partial.span(at: spans[1].interval.end) == nil)
        precondition(partial.asleep == nil && partial.restorative == nil && partial.interruptions == nil)
        precondition(SleepTimeline(window: window, spans: [span(.light, 0, 480)])?.restorative == nil)
        for bad in [[], [spans[0],spans[0]], [spans[1],spans[0]], [span(.rem, -1, 10)],
                    [span(.light, 470, 11)], [span(.deep, 60, 0)]] {
            precondition(SleepTimeline(window: window, spans: bad) == nil)
        }
    }

    private static func checkStress() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let day = DateInterval(start: start, duration: 86_400)
        let cutoff = start.addingTimeInterval(300)
        func span(_ offset: Double, _ value: Double, workout: Bool = false) -> StressTimeline.Span {
            .init(time: DateInterval(start: start.addingTimeInterval(offset), duration: 60),
                  value: value, level: workout ? .high : .low, workout: workout)
        }
        let input = [span(30, 3, workout: true), span(-30, 0), span(90, .nan), span(150, 3.1), span(270, 1)]
        let trace = StressTimeline(day: day, through: cutoff, spans: input)!
        precondition(trace.spans.count == 2 && trace.missing == 210 && trace.workoutTime == 60)
        precondition(trace.span(at: start)?.value == 0 && trace.spans.first?.time.duration == 30)
        precondition(trace.span(at: start.addingTimeInterval(30))?.workout == true)
        precondition(trace.span(at: start.addingTimeInterval(90)) == nil && trace.span(at: cutoff) == nil)
        precondition(StressTimeline(day: day, through: cutoff, spans: input + [span(29, 0)]) == nil)
        precondition(StressTimeline(day: day, through: day.end, spans: [])?.missing == day.duration)
    }

    private static func checkRecordedStress(origin: Date) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = LiveDatabase(folder: folder)
        let calendar = Calendar.current
        let day = calendar.dateInterval(of: .day, for: origin)!
        func record(_ id: Int64, daysAgo: Int, offset: Double = 0, minutes: Int, bpm: Int, swing: Int) async throws {
            let date = calendar.date(byAdding: .day, value: -daysAgo, to: day.start)!
            let start = calendar.startOfDay(for: date).addingTimeInterval(offset)
            for i in 0...(60 * minutes) {
                let ticks = 1024 + (i.isMultiple(of: 2) ? swing : -swing)
                let bytes = Data([UInt8(ticks % 256), UInt8(ticks / 256)])
                try await db.insert(.init(recording: id, id: Int64(i + 1), received: start.addingTimeInterval(Double(i)),
                                          elapsed: Double(i), bpm: bpm, startsSegment: i == 0, rrBytes: bytes,
                                          contactConfirmed: true))
            }
        }
        try await record(1, daysAgo: 1, minutes: 6, bpm: 59, swing: 15)
        try await record(2, daysAgo: 2, minutes: 5, bpm: 61, swing: 5)
        try await record(3, daysAgo: 3, minutes: 4, bpm: 61, swing: 5)
        try await record(4, daysAgo: 8, minutes: 5, bpm: 61, swing: 5)
        try await record(5, daysAgo: 0, minutes: 1, bpm: 60, swing: 10)
        try await record(6, daysAgo: 0, offset: 90, minutes: 1, bpm: 61, swing: 5)
        try await record(7, daysAgo: 0, offset: 180, minutes: 1, bpm: 58, swing: 20)
        let early = try await StressTimeline.recorded(day: day, through: day.end, database: db, workouts: [])
        precondition(early.priorDays == 2 && early.spans.isEmpty)
        try await record(8, daysAgo: 7, minutes: 5, bpm: 61, swing: 5)
        let start = day.start.addingTimeInterval(60)
        let workout = RunRecord(start: start, end: start.addingTimeInterval(60), seconds: 60, source: .timer)
        let result = try await StressTimeline.recorded(day: day, through: day.end, database: db, workouts: [workout])
        // One longer day has equal weight. Two days tie the second minute.
        precondition(result.priorDays == 3 && result.spans.map(\.value) == [1, 2, 0])
        precondition(result.spans.map(\.level) == [.moderate, .high, .low])
        precondition(result.spans.map(\.workout) == [false, true, false])
        let cutoff = day.start.addingTimeInterval(149)
        let partial = try await StressTimeline.recorded(day: day, through: cutoff, database: db, workouts: [])
        precondition(partial.spans.map(\.time) == [DateInterval(start: day.start, duration: 60)])
        let finished = try await StressTimeline.recorded(day: day, through: cutoff.addingTimeInterval(1),
                                                         database: db, workouts: [])
        precondition(finished.spans.map(\.value) == [1, 2])
    }

    private static func checkNightEstimates() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        func night(_ days: Int) -> NightEstimate.Input {
            let start = Date(timeIntervalSince1970: 1_800_000_000 - Double(days) * 86400)
            return .init(period: DateInterval(start: start, duration: 36000), asleep: 28800,
                         span: 28800, lowBPM: 60, variability: 40)
        }
        func timed(_ days: Int, _ shift: Double) -> NightEstimate.Input {
            let day = cal.startOfDay(for: night(days).period.end)
            return .init(period: .init(start: day.addingTimeInterval(-7200), duration: 36000),
                         asleep: 7200, span: 7200, onset: day.addingTimeInterval(-3600 + shift))
        }
        let timing = NightEstimate(current: timed(0, 300), history: [timed(1, -300), timed(2, 300), timed(3, -300)], calendar: cal)
        precondition(timing.midpointDeviationMinutes == 6)
        let end = cal.startOfDay(for: night(0).period.end)
        let saved = BreathingNight(rate: 15, blocks: 3, fromBand: true)!
        let live = BreathingNight(rate: 19, blocks: 4, fromBand: false)!
        precondition(BreathingNight(rate: 15, blocks: 2, fromBand: true) == nil)
        precondition(BreathingNight(rate: .nan, blocks: 6, fromBand: true) == nil)
        func wake(_ days: Int) -> Date { cal.startOfDay(for: night(days).period.end) }
        var history = [end: [saved], wake(8): [saved], wake(1): [saved, live], wake(2): [live], wake(7): [saved]]
        func week(_ reading: BreathingNight?) -> BreathingNight.Week {
            .init(current: reading, history: history, endingOn: end, calendar: cal)
        }
        precondition(week(saved).prior.count == 2 && week(saved).baseline == nil)
        history[wake(3)] = [BreathingNight(rate: 12, blocks: 6, fromBand: true)!]
        precondition(week(nil).baseline == 15 && week(live).baseline == nil)
        history[wake(4)] = [BreathingNight(rate: 14, blocks: 6, fromBand: true)!]
        precondition(week(saved).baseline == 14.5)
        let prior = [night(1), night(2), night(7)]
        var current = night(0)
        func scores(_ history: [NightEstimate.Input]) -> NightEstimate {
            NightEstimate(current: current, history: history, calendar: cal)
        }
        precondition(scores(prior).sleep == 100 && scores(prior).recovery == 50)
        var stored = current
        stored.fromBand = true
        let bandNights = prior.map { item in
            var value = item
            value.fromBand = true
            return value
        }
        let mixed = scores([night(1), night(2), bandNights[2]])
        precondition(mixed.recovery == nil && mixed.sleep == 100 && mixed.pulseNights == 2)
        var empty = NightEstimate.Input(period: current.period)
        let waiting = NightEstimate(current: empty, history: Array(prior.dropLast()), calendar: cal)
        empty.fromBand = true
        let pending = NightEstimate.preferred(phone: waiting, band: .init(current: empty, history: bandNights, calendar: cal))
        precondition(pending.pulseNights == 3 && pending.recovery == nil && pending.sleep == nil)
        let band = NightEstimate(current: stored, history: bandNights, calendar: cal)
        precondition(band.recovery == 50 && NightEstimate.preferred(phone: mixed, band: band).current.fromBand)
        precondition(!NightEstimate.preferred(phone: scores(prior), band: band).current.fromBand)
        let short = scores([night(1), night(2), night(8), night(0), night(-1)])
        precondition(short.recovery == nil && short.sleep == nil)
        precondition(scores(prior + [night(7)]).sleep == nil)
        current.asleep = 7200
        current.span = 7200
        let brief = prior.map { item in
            var short = item
            short.asleep = 7200
            short.span = 7200
            return short
        }
        precondition(scores(brief).sleep == 29)
        current.span = 28800
        current.asleep = 21600
        current.lowBPM = 55
        current.variability = 46
        precondition(scores(prior).sleep == 56 && scores(prior).recovery == 75)
        current.variability = .nan
        precondition(scores(prior).recovery == nil && scores(prior).sleep == 56)
        current.span = 100
        current.variability = 90
        current.lowBPM = 40
        precondition(scores(prior).sleep == nil && scores(prior).recovery == 100)
    }

    private static func checkNightSeries() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        cal.firstWeekday = 2
        func date(_ month: Int, _ day: Int) -> Date {
            cal.date(from: DateComponents(year: 2024, month: month, day: day))!
        }
        let march = NightSeries.Month(through: date(3, 31), monthsBack: 0, calendar: cal)!
        precondition(march.full == march.visible && march.firstColumn == 4)
        precondition(march.matched.end == date(3, 30) && march.previous.end == date(3, 1))
        let feb = NightSeries.Month(through: date(3, 31), monthsBack: 1, calendar: cal)!
        precondition(feb.visible.start == date(2, 1) && feb.previous.end == date(1, 30))
        let partial = NightSeries.Month(through: date(3, 10), monthsBack: 0, calendar: cal)!
        precondition(partial.visible.end == date(3, 11) && partial.previous.end == date(2, 11))
        func series(_ period: DateInterval, _ extra: [NightSeries.Observation] = [], method: String = "A") -> NightSeries {
            let rows = (0..<32).map { i in
                NightSeries.Observation(date: cal.date(byAdding: .day, value: i, to: period.start)!,
                                        value: Double(i), method: method)
            }
            return NightSeries(period: period, readings: rows + extra, calendar: cal)
        }
        let current = series(march.matched)
        let prior = series(march.previous)
        precondition(current.dates.count == 29 && current.average == 14 && current.values[date(3, 1)] == 0)
        precondition(current.difference(from: prior) == 0)
        let higher = NightSeries(period: march.matched, readings: current.dates.map {
            .init(date: $0, value: current.values[$0]! + 2, method: "A")
        }, calendar: cal)
        precondition(higher.difference(from: prior) == 2 && prior.difference(from: higher) == -2)
        func constant(_ value: Double, _ period: DateInterval) -> NightSeries {
            let dates = series(period).dates
            return NightSeries(period: period, readings: dates.map {
                .init(date: $0, value: value, method: "A")
            }, calendar: cal)
        }
        let recent = constant(56.86, march.matched)
        let earlier = constant(56.44, march.previous)
        precondition(recent.displayedAverage == 56.9 && earlier.displayedAverage == 56.4)
        precondition(recent.difference(from: earlier, atDisplayPrecision: true) == 0.5)
        precondition(abs(recent.difference(from: earlier)! - 0.42) < 1e-10)
        precondition(series(march.visible).difference(from: prior) == nil)
        precondition(current.difference(from: series(march.previous, method: "B")) == nil)
        let duplicate = NightSeries.Observation(date: date(3, 10).addingTimeInterval(3600), value: 9, method: "A")
        let interrupted = series(march.matched, [duplicate])
        precondition(interrupted.missing == [date(3, 10)] && interrupted.difference(from: prior) == nil)
        let mixed = NightSeries(period: march.matched, readings: [duplicate,
            .init(date: date(3, 1), value: 8, method: "B"), .init(date: date(3, 2), value: .nan, method: "A")], calendar: cal)
        precondition(mixed.values.count == 2 && mixed.mixedMethods && mixed.average == nil)
    }

    static func main() async throws {
        checkNightSeries()
        checkNightEstimates()
        checkStages()
        checkStress()
        let origin = Date(timeIntervalSince1970: 1_800_000_000)
        func time(_ t: Double) -> Date { origin.addingTimeInterval(t) }
        func point(_ t: Double, elapsed: Double? = nil, rr: Bool = true, bpm: Int = 72) -> WindowCoverage.Point {
            .init(received: time(t), elapsed: elapsed ?? t, hasRR: rr, bpm: bpm)
        }
        let window = DateInterval(start: time(1), end: time(11))
        var coverage = WindowCoverage(window: window)
        precondition(coverage.result == .init(seconds: 0, missing: 10, intervalSeconds: 0))
        coverage.add(from: point(0), to: point(1), sessionStart: origin, startsSegment: false)
        coverage.add(from: point(0.5), to: point(2), sessionStart: origin, startsSegment: false)
        coverage.add(from: point(2), to: point(4, rr: false), sessionStart: origin, startsSegment: false)
        coverage.add(from: point(4, rr: false), to: point(5), sessionStart: origin, startsSegment: false)
        coverage.add(from: point(5), to: point(6), sessionStart: origin, startsSegment: true)
        coverage.add(from: point(6), to: point(9), sessionStart: origin, startsSegment: false)
        coverage.add(from: point(10.5), to: point(12), sessionStart: origin, startsSegment: false)
        coverage.add(from: point(11), to: point(13), sessionStart: origin, startsSegment: false)
        precondition(coverage.result == .init(seconds: 4.5, missing: 5.5, intervalSeconds: 1.5, average: 72,
                                              longestGap: DateInterval(start: time(5), end: time(10.5)), gapCount: 1))

        // A second recording supplies RR inside and beyond a longer HR-only pair.
        // A third starts later, with no coverage across the inter-session gap.
        var union = WindowCoverage(window: window)
        union.add(from: point(1, rr: false), to: point(3), sessionStart: origin, startsSegment: false)
        for _ in 0..<2 {
            union.add(from: point(1.5, elapsed: 0), to: point(2.5, elapsed: 1),
                      sessionStart: time(1.5), startsSegment: false)
        }
        union.add(from: point(2.5, elapsed: 1), to: point(3.5, elapsed: 2),
                  sessionStart: time(1.5), startsSegment: false)
        union.add(from: point(4, elapsed: 0), to: point(5, elapsed: 1), sessionStart: time(4), startsSegment: false)
        precondition(union.result == .init(seconds: 3.5, missing: 6.5, intervalSeconds: 3, overlap: true,
                                           longestGap: DateInterval(start: time(3.5), end: time(4)), gapCount: 1))

        // A clipped start, two tied gaps, a split and a clipped end. Earliest ties win.
        var spans = WindowCoverage(window: window)
        for (a, b, split) in [(0.5, 2.0, false), (2, 3, false), (3, 5, true),
                              (5, 7, false), (9, 10, false), (10, 12, false)] {
            spans.add(from: point(a), to: point(b), sessionStart: origin, startsSegment: split, recording: 1)
        }
        precondition(spans.result?.longestStretch == DateInterval(start: time(1), end: time(3)))
        precondition(spans.result?.gapCount == 2)
        precondition(spans.result?.longestGap == DateInterval(start: time(3), end: time(5)))

        let limits = HeartZones(cutoffs: [100, 120, 140, 160], effective: time(1.5))
        var measured = WindowCoverage(window: window, zones: limits)
        for (a, b, bpm) in [(0.0, 2.0, 180), (2, 2.5, 99), (2.5, 4, 100), (4, 6, 120),
                            (6, 7, 140), (7, 10, 199), (10, 12, 160)] {
            measured.add(from: point(a, bpm: bpm), to: point(b), sessionStart: origin, startsSegment: false)
        }
        let summary = measured.result!
        precondition(summary.seconds == 7 && summary.missing == 3)
        precondition(summary.average == (180 + 49.5 + 150 + 240 + 140 + 160) / 7)
        precondition(summary.zones == limits && summary.zoneTimes == [0.5, 1.5, 2, 1, 1])
        precondition(summary.zoneGroups?.lower == 4 && summary.zoneGroups?.upper == 2)
        measured.add(from: point(10.5, bpm: 180), to: point(11), sessionStart: origin, startsSegment: false)
        precondition(measured.result?.seconds == 7 && measured.result?.overlap == true)
        precondition(measured.result?.average == nil && measured.result?.zoneTimes == nil)
        precondition(measured.result?.zoneGroups == nil)
        var badLimits = WindowCoverage(window: window, zones: HeartZones(cutoffs: [], effective: origin))
        badLimits.add(from: point(1), to: point(2), sessionStart: origin, startsSegment: false)
        precondition(badLimits.result?.average == 72 && badLimits.result?.zoneTimes == nil)

        var long = WindowCoverage(window: window)
        long.add(from: point(1), to: point(3.25, elapsed: 3), sessionStart: origin, startsSegment: false)
        long.add(from: point(4), to: point(6, elapsed: 6.25), sessionStart: origin, startsSegment: false)
        precondition(long.result?.seconds == 0)
        for (first, second) in [(point(2), point(1)), (point(2), point(3, elapsed: 2)),
                                (point(3, elapsed: 1), point(4, elapsed: 2)),
                                (point(3, elapsed: 3.75), point(5, elapsed: 4.25)),
                                (point(2), point(3, elapsed: .nan)), (point(2), point(3, elapsed: .infinity))] {
            var invalid = WindowCoverage(window: window)
            invalid.add(from: first, to: second, sessionStart: origin, startsSegment: false)
            invalid.add(from: point(6), to: point(7), sessionStart: origin, startsSegment: false)
            precondition(invalid.result == nil)
        }
        union.add(from: point(1), to: point(2), sessionStart: origin, startsSegment: false)
        precondition(union.result == nil)

        // Count a pair across a quarter boundary once. The second overlapping pair
        // adds field time in the overlap but cannot add heart-rate time twice.
        var timeline = WindowCoverage(window: DateInterval(start: origin, duration: 1800.25),
                                      quarterHours: true)
        timeline.add(from: point(899, rr: false), to: point(901), sessionStart: origin, startsSegment: false)
        timeline.add(from: point(899.5), to: point(901.5), sessionStart: origin, startsSegment: false)
        timeline.add(from: point(901.5), to: point(902), sessionStart: origin, startsSegment: true)
        timeline.add(from: point(1799.5), to: point(1801), sessionStart: origin, startsSegment: false)
        let split = timeline.result!
        precondition(split.overlap && split.seconds == 3.25 && split.checkedIntervalSeconds == 2.75)
        precondition(split.quarters == [origin: .init(heart: 1, intervals: 0.5),
                                        time(900): .init(heart: 2, intervals: 2),
                                        time(1800): .init(heart: 0.25, intervals: 0.25)])

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25)] {
            let date = calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
            let local = calendar.dateInterval(of: .day, for: date)!
            let night = RateWindow.overnight(endingOn: date, calendar: calendar)!
            let week = DateInterval(start: calendar.date(byAdding: .day, value: -3, to: local.start)!,
                                    end: calendar.date(byAdding: .day, value: 3, to: local.end)!)
            let days = RateBins(windows: [], period: week, daily: true, through: local.end, calendar: calendar)
            precondition(days.bins.count == 7 && days.index(at: local.start) == 3)
            precondition(days.bins[3].end == local.end && days.bins[4].future)
            precondition(days.bins[3].center == local.start.addingTimeInterval(Double(hours * 1800)))
            let slots = RateBins(windows: [], period: local, daily: false, through: local.end, calendar: calendar)
            precondition(slots.bins.count == hours * 4)
            // Spring skips 02:00. Both fall 01:00 slots remain independently selectable.
            precondition(calendar.component(.hour, from: slots.bins[4].start) == 1)
            precondition(calendar.component(.hour, from: slots.bins[8].start) == (hours == 23 ? 3 : 1))
            precondition(slots.index(at: slots.bins[8].start) == 8 && slots.index(at: local.end) == nil)
            for (period, length) in [(local, hours), (night, hours - 14)] {
                var daily = WindowCoverage(window: period)
                let start = period.start.addingTimeInterval(-1)
                daily.add(from: .init(received: start, elapsed: 0, hasRR: true, bpm: 76),
                          to: .init(received: start.addingTimeInterval(2), elapsed: 2, hasRR: true, bpm: 94),
                          sessionStart: start, startsSegment: false)
                precondition(daily.result == .init(seconds: 1, missing: Double(length * 3600 - 1), intervalSeconds: 1, average: 76))
            }
        }
        try await checkNights(calendar: calendar)
        try await checkBeatStretch(origin: origin)
        try await checkRecordedStress(origin: origin)
        checkBeatTiming(origin: origin)
        checkExperimentalRMSSD(origin: origin)
        checkExperimentalBreaths(origin: origin)
        checkDailyLoad(origin: origin)
        checkSelection()
        checkPeak()
        checkSustainedRises()
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = LiveDatabase(folder: folder)
        func insert(_ session: Int64, _ id: Int64, _ t: Double, _ elapsed: Double,
                    rr: Data = Data([0, 4]), split: Bool = false, bpm: Int = 72) async throws {
            try await db.insert(.init(recording: session, id: id, received: time(t), elapsed: elapsed,
                                      bpm: bpm, startsSegment: split, rrBytes: rr))
        }
        try await insert(1, 1, 0, 0)
        try await insert(1, 2, 2, 2)
        let band = (0..<60).map { WindowCoverage.StoredPair(start: time(Double($0)), bpm: 150, nextBPM: 150) }
        let combined = try await db.windowCoverage(in: DateInterval(start: origin, duration: 60),
            includeIntervals: false, maximum: 200, storedPairs: band)
        precondition(combined?.seconds == 60 && combined?.storedSeconds == 58 && combined?.overlap == false)
        precondition(combined?.average == (2 * 72.0 + 58 * 150.0) / 60)
        precondition(combined?.loadProfile?.secondsByWeight == [2, 0, 0, 58, 0, 0])
        precondition(combined?.intervalSeconds == 0 && combined?.beatMinutes.isEmpty == true)
        try await insert(500, 1, 10000.5, 0)
        try await insert(500, 2, 10005, 4.5, split: true)
        let filledGap = try await db.windowCoverage(in: DateInterval(start: time(10000), duration: 60),
            includeIntervals: false, maximum: 200, storedPairs: (0..<60).map {
                .init(start: time(10000 + Double($0)), bpm: 150, nextBPM: 150)
            })
        precondition(filledGap?.storedSeconds == 60 && filledGap?.loadProfile?.recordedStrain != nil)
        try await db.delete(500)
        let through = time(3600)
        for overnight in [true, false] {
            let period = BandReceiptPeriod.interval(day: origin, now: through, overnight: overnight, calendar: calendar)!
            let saved = try await db.overnightCoverage(in: period)
            precondition(saved?.seconds == 2 && saved?.checkedIntervalSeconds == 2)
            precondition(saved?.missing == period.duration - 2)
        }
        try await insert(1, 3, 4, 4, rr: Data([0, 0]))
        try await insert(1, 4, 5, 5, split: true)
        try await insert(1, 6, 6, 6)
        try await insert(1, 7, 10, 10, rr: Data())
        try await insert(1, 8, 12, 12)
        let selected = try await db.windowCoverage(in: window, zones: limits)
        precondition(selected?.average == 72 && selected?.zoneTimes == [3, 0, 0, 0, 0])
        try await insert(2, 1, 1.5, 0)
        try await insert(2, 2, 3, 1.5)
        let result = try await db.windowCoverage(in: window)
        precondition(result == .init(seconds: 4, missing: 6, intervalSeconds: 2, overlap: true,
                                     quarters: [time(1): .init(heart: 4, intervals: 2)],
                                     longestGap: DateInterval(start: time(4), end: time(10)), gapCount: 1))
        try await insert(3, 1, 4, 0)
        try await insert(3, 2, 5, 9)
        let invalid = try await db.windowCoverage(in: window)
        precondition(invalid == nil)
        // A straddling reading contributes time but is outside the in-window range.
        // Oversized optional fields must not prevent day-level rate calculations.
        let nextDay = calendar.date(byAdding: .day, value: 1, to: origin)!
        let starts = [calendar.startOfDay(for: nextDay), RateWindow.overnight(endingOn: nextDay, calendar: calendar)!.start]
        for (index, start) in starts.enumerated() {
            let boundary = DateInterval(start: start, duration: 10)
            let t = start.timeIntervalSince(origin)
            try await insert(Int64(4 + index), 1, t - 0.5, 0, bpm: 150)
            try await insert(Int64(4 + index), 2, t + 0.5, 1, rr: Data(repeating: 1, count: 514), bpm: 80)
            let values = try await db.dailyRates(in: boundary)
            let clipped = try await db.windowCoverage(in: boundary, includeIntervals: false)
            precondition(values.count == 1 && values.first?.low == 80 && values.first?.high == 80)
            precondition(clipped?.average == 150 && clipped?.seconds == 0.5)
            precondition(clipped?.longestStretch == DateInterval(start: start, duration: 0.5))
            precondition(clipped?.longestGap == nil && clipped?.gapCount == 0)
            precondition(clipped?.quarters.isEmpty == true)
            let overnight = try await db.overnightCoverage(in: boundary)
            precondition(overnight == clipped && overnight?.checkedIntervalSeconds == nil)
            if index == 1 {
                let night = NightWindow(offset: 0, through: nextDay, calendar: calendar)!
                let seconds = try await night.coveredSeconds(from: db)
                // Half a second at 22:00 and another half at the midnight cutoff.
                precondition(seconds == 1)
                let period = BandReceiptPeriod.interval(day: nextDay, now: nextDay, overnight: true, calendar: calendar)!
                let saved = try await db.overnightCoverage(in: period)
                precondition(saved?.seconds == seconds && saved?.checkedIntervalSeconds == nil)
            }
        }
        for (index, pair) in [(-10.0, 1.0), (11, 9), (10.1, 9.9)].enumerated() {
            let base = Double(index + 1) * 100
            let id = Int64(10 + 2 * index)
            try await insert(id, 1, base, 0)
            try await insert(id, 2, base + 1, 1)
            try await insert(id + 1, 1, base + pair.0, 0)
            try await insert(id + 1, 2, base + pair.1, 1)
            let jump = try await db.windowCoverage(in: DateInterval(start: time(base), duration: 10))
            precondition(jump == nil)
        }
        // A source can end exactly where another one begins. Complete daily coverage alone is insufficient.
        let span = DateInterval(start: time(3600), duration: 1020)
        for t in stride(from: 0, through: 1020, by: 2) {
            let rate = (300..<900).contains(t) ? 100 : 75
            let id = Int64(t / 2 + 1)
            try await insert(30, id, 3600 + Double(t), Double(t), bpm: rate)
            if t <= 600 { try await insert(31, id, 5400 + Double(t), Double(t), bpm: rate) }
            if t >= 600 { try await insert(32, id - 300, 5400 + Double(t), Double(t - 600), bpm: rate) }
        }
        let first = try await db.windowCoverage(in: span, includeIntervals: false, reviewRises: true)
        precondition(first?.rises == [DateInterval(start: time(3900), end: time(4500))])
        let other = try await db.windowCoverage(in: DateInterval(start: time(5400), duration: 1020),
                                                 includeIntervals: false, reviewRises: true, maximum: 210)
        precondition(other?.seconds == 1020 && other?.rises.isEmpty == true)
        precondition(other?.aerobicLoad == 0 && other?.partial == false)
        precondition(other?.longestStretch == DateInterval(start: time(5400), duration: 600))
        precondition(other?.longestGap == nil && first?.longestStretch == span)
        precondition(other?.lowest == nil && other?.completeQuarters == 0, "Joined two recordings into a single quarter")
        let nightOnly = try await db.windowCoverage(in: span)
        precondition(nightOnly?.rises.isEmpty == true)
        precondition(nightOnly?.lowest == .init(start: span.start, average: (75 + 200) / 3.0))
        precondition(nightOnly?.lowest == first?.lowest && nightOnly?.completeQuarters == 1)
        let clippedSpan = DateInterval(start: time(3900.5), end: time(4499.5))
        let load = try await db.windowCoverage(in: clippedSpan, includeIntervals: false, maximum: 200)
        precondition(load?.seconds == 599 && load?.aerobicLoad == 599.0 / 60)
        // A singleton can contradict the maximum and interrupt review without adding duration.
        try await insert(33, 1, 4201.5, 0, bpm: 201)
        let withheld = try await db.windowCoverage(in: clippedSpan, includeIntervals: false, maximum: 200)
        precondition(withheld?.seconds == 599 && withheld?.exceedsMaximum == true && withheld?.aerobicLoad == nil)
        let interrupted = try await db.windowCoverage(in: span, includeIntervals: false, reviewRises: true)
        precondition(interrupted?.seconds == 1020 && interrupted?.rises.isEmpty == true)
        // A missing ordinal and a repeated instant must not join unrelated pairs.
        try await insert(34, 1, 7200, 0)
        try await insert(34, 2, 7201, 1)
        try await insert(34, 4, 7201, 1)
        try await insert(34, 5, 7202, 2)
        let damaged = try await db.windowCoverage(in: DateInterval(start: time(7200), duration: 2))
        precondition(damaged == nil)
        print("Window coverage, daily load, sustained rises and chart selection passed for SQLite, clipping, gaps, overlapping sessions, clocks and DST")
    }

    private static func checkBeatTiming(origin: Date) {
        func check(bpm: Int = 60, split: Bool = false, repeatList: Bool = false,
                   lostContact: Bool = false, alternating: Bool = false,
                   ticks: (Int) -> Int) -> WindowCoverage.BeatChecks {
            var coverage = WindowCoverage(window: DateInterval(start: origin, duration: 61), quarterHours: true)
            func point(_ i: Int) -> WindowCoverage.Point {
                let t = Double(i) + (alternating && !i.isMultiple(of: 2) ? -0.5 : 0)
                let value = ticks(i) + ((repeatList && i == 30) ? 1 : i % 2)
                let word = Data([UInt8(value % 256), UInt8(value / 256)])
                let bytes = alternating && i.isMultiple(of: 2) ? word + word + word : word
                return .init(received: origin.addingTimeInterval(t), elapsed: t, hasRR: true,
                             bpm: bpm, intervalBytes: bytes, contactConfirmed: !(lostContact && i == 30))
            }
            for i in 1...60 {
                coverage.add(from: point(i - 1), to: point(i), sessionStart: origin,
                             startsSegment: split && i == 30, recording: 1)
            }
            return coverage.result!.beatChecks
        }
        let consistent = WindowCoverage.BeatChecks(checked: 1)
        precondition(check { _ in 990 } == consistent)
        precondition(check { _ in 1040 } == consistent)
        precondition(check(bpm: 120, alternating: true) { _ in 500 } == consistent)
        precondition(check(bpm: 62) { _ in 1000 } == consistent)
        precondition(check(bpm: 90) { _ in 1000 } == .init(checked: 1, countMismatch: 1, disagreed: 1))
        // Correct total duration cannot hide opposite errors in the two halves.
        precondition(check { $0 <= 30 ? 800 : 1200 } == .init(checked: 1, durationMismatch: 1, disagreed: 1))
        precondition(check(bpm: 90) { _ in 800 } == .init(checked: 1, countMismatch: 1, durationMismatch: 1, disagreed: 1))
        precondition(check(split: true) { _ in 1000 }.checked == 0)
        precondition(check(repeatList: true) { _ in 1000 }.checked == 0)
        precondition(check(lostContact: true) { _ in 1000 }.checked == 0)
    }

    private static func checkExperimentalBreaths(origin: Date) {
        func evaluate(_ frequencies: [Int], overlap: Bool = false, multi: Bool = false,
                      split: Bool = false, contact: Bool = true) -> WindowCoverage.Summary {
            let length = frequencies.count * 60
            var coverage = WindowCoverage(window: DateInterval(start: origin, duration: Double(length + 1)), quarterHours: true)
            func point(_ i: Int) -> WindowCoverage.Point {
                let frequency = frequencies[max(0, i - 1) / 60]
                let phase = 2 * Double.pi * Double(frequency * i) / 60 + .pi / 8
                let ticks = Int((1024 + 40 * sin(phase)).rounded()) / (multi ? 2 : 1)
                let bytes = Data([UInt8(ticks % 256), UInt8(ticks / 256)])
                return .init(received: origin.addingTimeInterval(Double(i)), elapsed: Double(i),
                             hasRR: true, bpm: multi ? 120 : 60, intervalBytes: multi ? bytes + bytes : bytes,
                             contactConfirmed: contact || i != 90)
            }
            for i in 1...length {
                coverage.add(from: point(i - 1), to: point(i), sessionStart: origin,
                             startsSegment: split && i == 90, recording: 1)
            }
            if overlap {
                coverage.add(from: point(length - 1), to: point(length), sessionStart: origin, startsSegment: false, recording: 2)
            }
            return coverage.result!
        }
        let stable = [15, 15, 15]
        let rhythm = evaluate(stable)
        precondition(rhythm.experimentalBreaths == 15 && rhythm.breathBlocks == 3)
        precondition(evaluate([15, 15]).experimentalBreaths == nil)
        precondition(evaluate([11, 15, 19]).experimentalBreaths == nil)
        precondition(evaluate([30, 30, 30]).experimentalBreaths == nil)
        precondition(evaluate([0, 0, 0]).experimentalBreaths == nil)
        precondition(evaluate(stable, multi: true).experimentalBreaths == nil)
        precondition(evaluate(stable, overlap: true).experimentalBreaths == nil)
        precondition(evaluate(stable, split: true).experimentalBreaths == nil)
        precondition(evaluate(stable, contact: false).experimentalBreaths == nil)
    }

    private static func checkExperimentalRMSSD(origin: Date) {
        func evaluate(bpm: Int = 60, split: Bool = false, contact: Bool = true, clockOffset: Double = 0,
                      overlap: Bool = false, multiple: Bool = false, mixed: Bool = false,
                      ticks: (Int) -> Int) -> WindowCoverage.Summary {
            var coverage = WindowCoverage(window: DateInterval(start: origin, duration: 121), quarterHours: true)
            func point(_ i: Int) -> WindowCoverage.Point {
                let t = Double(i)
                let value = ticks(i)
                let bytes = Data([UInt8(value % 256), UInt8(value / 256)])
                let wall = t + (i >= 60 ? clockOffset : 0)
                return .init(received: origin.addingTimeInterval(wall), elapsed: t, hasRR: true,
                             bpm: bpm, intervalBytes: mixed && i % 4 == 0 ? bytes + Data([61, 3]) : (multiple ? bytes + bytes : bytes),
                             contactConfirmed: contact || ![30, 90].contains(i))
            }
            for i in 1...120 {
                coverage.add(from: point(i - 1), to: point(i), sessionStart: origin,
                             startsSegment: split && [30, 90].contains(i), recording: 1)
            }
            if overlap {
                coverage.add(from: point(119), to: point(120), sessionStart: origin, startsSegment: false, recording: 2)
            }
            return coverage.result!
        }
        // No difference across a block boundary. The second minute starts 24 ticks higher.
        func ticks(_ i: Int) -> Int { (i.isMultiple(of: 2) ? 1014 : 1034) + (i > 60 ? 4 : 0) }
        let clean = evaluate(ticks: ticks)
        precondition(clean.rmssdBlocks == 2 && clean.experimentalRMSSD == 20 * 1000.0 / 1024)
        precondition(clean.beatMinutes.count == 2 && clean.beatMinutes[0].bpm == 60)
        precondition(clean.beatMinutes[1].rmssdMS == clean.experimentalRMSSD)
        let shifted = evaluate(clockOffset: 0.25, ticks: ticks).beatMinutes
        precondition(shifted[0].time == DateInterval(start: origin, duration: 60.25))
        precondition(shifted[1].time.start == shifted[0].time.end && shifted[0].bpm == 60)
        precondition(evaluate(contact: false, ticks: ticks).beatMinutes.isEmpty)
        precondition(evaluate(overlap: true, ticks: ticks).beatMinutes.isEmpty)
        precondition(evaluate(split: true, ticks: ticks).experimentalRMSSD == nil)
        precondition(evaluate(contact: false, ticks: ticks).experimentalRMSSD == nil)
        precondition(evaluate(overlap: true, ticks: ticks).experimentalRMSSD == nil)
        precondition(evaluate(bpm: 90, ticks: ticks).experimentalRMSSD == nil)
        let multi = evaluate(bpm: 120, multiple: true) { ticks($0) / 2 }
        precondition(multi.beatChecks.disagreed == 0 && multi.experimentalRMSSD == 0)
        let mixed = evaluate(bpm: 75, mixed: true) { $0.isMultiple(of: 2) ? 809 : 829 }
        precondition(mixed.rmssdBlocks == 2 && mixed.experimentalRMSSD == clean.experimentalRMSSD)
        let jump = evaluate { $0 == 30 ? 1400 : ticks($0) }
        precondition(jump.rmssdBlocks == 1 && jump.experimentalRMSSD == clean.experimentalRMSSD)
        let wrongScale = evaluate { 980 + $0 % 2 }
        precondition(wrongScale.beatChecks.disagreed == 0 && wrongScale.experimentalRMSSD == nil)
    }

    private static func checkBeatStretch(origin: Date) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = LiveDatabase(folder: folder)
        func time(_ seconds: Double) -> Date { origin.addingTimeInterval(seconds) }
        func range(_ start: Double, _ end: Double) -> DateInterval {
            DateInterval(start: time(start), end: time(end))
        }
        func insert(_ id: Int64, _ seconds: Double, _ rr: Data, contact: Bool = true,
                    split: Bool = false, session: Int64 = 1, start: Double = 0) async throws {
            try await db.insert(.init(recording: session, id: id, received: time(seconds), elapsed: seconds - start,
                                      bpm: 72, startsSegment: split, rrBytes: rr, contactConfirmed: contact))
        }
        for (index, seconds) in (Array(0...12) + [16, 17, 18]).enumerated() {
            let rr: Data
            switch seconds {
            case 9: rr = Data([0, 0])
            case 10: rr = Data([1, 4, 0, 0])
            case 11: rr = Data()
            default: rr = Data([UInt8(seconds == 3 ? 2 : seconds), 4])
            }
            try await insert(Int64(index + 1), Double(seconds), rr, contact: seconds != 7, split: seconds == 17)
        }

        // A lone receipt in another recording does not overlap any covered time.
        try await insert(1, 4.5, Data([7, 4]), session: 4, start: 4.5)
        let full = try await db.overnightCoverage(in: range(0, 19))
        precondition(full?.seconds == 13 && full?.checkedIntervalSeconds == 9)
        precondition(full?.longestBeatStretch == range(3, 6))
        precondition(full?.longestIntervalDelivery == range(3, 8))

        let clipped = try await db.overnightCoverage(in: range(0.5, 6))
        precondition(clipped?.checkedIntervalSeconds == 5.5 && clipped?.longestBeatStretch == range(3, 5))
        let rightEdge = try await db.overnightCoverage(in: range(0, 1))
        precondition(rightEdge?.checkedIntervalSeconds == 1 && rightEdge?.longestBeatStretch == nil)
        let leftEdge = try await db.overnightCoverage(in: range(0.5, 2))
        precondition(leftEdge?.checkedIntervalSeconds == 1.5 && leftEdge?.longestBeatStretch == nil)
        let unknown = try await db.overnightCoverage(in: range(6, 9))
        precondition(unknown?.checkedIntervalSeconds == 2 && unknown?.longestBeatStretch == nil)
        precondition(unknown?.longestIntervalDelivery == range(6, 8))
        let invalid = try await db.overnightCoverage(in: range(8, 13))
        precondition(invalid?.checkedIntervalSeconds == 0 && invalid?.longestBeatStretch == nil)
        let gapAndSplit = try await db.overnightCoverage(in: range(12, 19))
        precondition(gapAndSplit?.seconds == 1 && gapAndSplit?.longestBeatStretch == range(17, 18))

        try await insert(1, 18, Data([25, 4]), session: 2, start: 18)
        try await insert(2, 20, Data([26, 4]), session: 2, start: 18)
        let adjoining = try await db.overnightCoverage(in: range(17, 21))
        precondition(adjoining?.overlap == false && adjoining?.longestBeatStretch == range(18, 20))
        try await insert(1, 2.5, Data([30, 4]), session: 3, start: 2.5)
        try await insert(2, 3.5, Data([31, 4]), session: 3, start: 2.5)
        let overlapping = try await db.overnightCoverage(in: range(0, 21))
        precondition(overlapping?.overlap == true && overlapping?.longestBeatStretch == nil)
        precondition(overlapping?.longestIntervalDelivery == nil)
        let heartOnly = try await db.windowCoverage(in: range(17, 21), includeIntervals: false)
        precondition(heartOnly?.longestIntervalDelivery == nil)
        precondition(heartOnly?.seconds == 3 && heartOnly?.checkedIntervalSeconds == nil && heartOnly?.longestBeatStretch == nil)
        for i in 0...120 {
            try await insert(Int64(i + 1), 100 + Double(i), Data([UInt8(i % 2), 4]), session: 5, start: 100)
        }
        let both = try await db.overnightCoverage(in: range(100, 221))
        precondition(both?.beatChecks == .init(checked: 2, countMismatch: 2, disagreed: 2))
        let edges = try await db.overnightCoverage(in: range(100.5, 220))
        precondition(edges?.beatChecks.checked == 1)
        let noFields = try await db.windowCoverage(in: range(100, 221), includeIntervals: false)
        precondition(noFields?.beatChecks.checked == 0)
        let withOverlap = try await db.overnightCoverage(in: range(0, 221))
        precondition(withOverlap?.beatChecks.checked == 0)
    }

    private static func checkDailyLoad(origin: Date) {
        var trace = Edwards.Profile(width: 900)
        trace.add(weight: 0, seconds: 1, through: 1)
        trace.add(weight: 4, seconds: 2, through: 900.25)
        trace.add(weight: 1, seconds: 1, through: 2701)
        precondition(trace.slots[0]?.seconds == 2.75 && trace.slots[0]?.weightedSeconds == 7)
        precondition(trace.slots[1]?.seconds == 0.25 && trace.slots[1]?.weightedSeconds == 1)
        precondition(trace.slots[2] == nil && trace.slots[3]?.seconds == 1)
        precondition(trace.secondsByWeight == [1, 1, 0, 0, 2, 0] && trace.load == 9.0 / 60)
        func point(_ t: Int, _ bpm: Int) -> WindowCoverage.Point {
            .init(received: origin.addingTimeInterval(Double(t)), elapsed: Double(t), hasRR: false, bpm: bpm)
        }
        let window = DateInterval(start: origin.addingTimeInterval(0.5), duration: 60)
        let rates = [99, 100, 120, 140, 160, 180, 200]
        func sample(maximum: Int?, first: Int = 99) -> WindowCoverage {
            var day = WindowCoverage(window: window, maximum: maximum)
            for i in 0...60 {
                let earlier = i == 0 ? first : rates[i / 10]
                let later = i == 60 ? 201 : rates[(i + 1) / 10]
                day.add(from: point(i, earlier), to: point(i + 1, later), sessionStart: origin, startsSegment: false)
                if i == 59 { precondition(day.result?.aerobicLoad == nil) }
            }
            return day
        }
        // Both edges clip. The last in-window 0.5 s receives weight 5.
        var day = sample(maximum: 200)
        day.endSegment(at: window.end, bpm: 201)
        precondition(day.result?.aerobicLoad == 152.5 / 60 && day.result?.partial == false)
        let score = day.result?.loadProfile?.recordedStrain
        precondition(abs((score ?? -1) - 21 * log1p(152.5 / 60) / log1p(7200.0)) < 1e-10)
        precondition(day.result?.loadProfile?.secondsByWeight == [9.5, 10, 10, 10, 10, 10.5])
        for maximum in [nil, 99, 241] { precondition(sample(maximum: maximum).result?.aerobicLoad == nil) }
        let high = sample(maximum: 200, first: 201).result!
        precondition(high.exceedsMaximum && high.average != nil && high.aerobicLoad == nil)
        day.add(from: point(60, 100), to: point(61, 100), sessionStart: origin, startsSegment: false)
        precondition(day.result?.seconds == 60 && day.result?.overlap == true && day.result?.aerobicLoad == nil)

        var partial = WindowCoverage(window: DateInterval(start: origin, duration: 64), maximum: 200)
        precondition(partial.result?.aerobicLoad == nil)
        for i in 0..<64 where i != 31 && i != 32 {
            let end = i == 30 ? 33 : i + 1
            partial.add(from: point(i, 180), to: point(end, 180), sessionStart: origin, startsSegment: i == 33)
        }
        precondition(partial.result?.seconds == 60 && partial.result?.missing == 4)
        precondition(partial.result?.loadProfile?.slots[0]?.seconds == 60)
        precondition(partial.result?.partial == true && partial.result?.aerobicLoad == 5)
        precondition(partial.result?.loadProfile?.recordedStrain != nil)
        precondition(high.loadProfile?.recordedStrain == nil && day.result?.loadProfile?.recordedStrain == nil)
        partial.endSegment(at: point(31, 201).received, bpm: 201)
        precondition(partial.result?.exceedsMaximum == true && partial.result?.aerobicLoad == nil)
    }

    private static func checkNights(calendar: Calendar) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = LiveDatabase(folder: folder)
        let unavailable = folder.appendingPathExtension("file")
        try Data().write(to: unavailable)
        defer { try? FileManager.default.removeItem(at: unavailable) }
        do {
            let night = NightWindow(offset: 0, through: .now, calendar: calendar)!
            _ = try await night.coveredSeconds(from: LiveDatabase(folder: unavailable))
            preconditionFailure("Unavailable archive must not appear empty")
        } catch {}
        for (month, day, hours) in [(3, 8, 9), (11, 1, 11)] {
            let morning = calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 6))!
            let week = NightWindow.week(through: morning, calendar: calendar)
            precondition(week.map(\.offset) == Array(-6...0))
            let followingWeek = calendar.date(byAdding: .day, value: 7, to: morning)!
            let historical = NightWindow.week(through: followingWeek, including: -7, calendar: calendar)
            precondition(historical.map(\.offset) == Array(-13 ... -7))
            precondition(historical == NightWindow.week(through: followingWeek, including: -13, calendar: calendar))
            precondition(historical.map(\.period) == week.map(\.period))
            precondition(historical.last?.observed.duration == Double(hours) * 3600)
            precondition(NightWindow.offsets(including: -14) == -20 ... -14)
            precondition(NightWindow(offset: 1, through: morning, calendar: calendar) == nil)
            precondition(week == NightWindow.week(through: morning.addingTimeInterval(59.99), calendar: calendar))
            precondition(week != NightWindow.week(through: morning.addingTimeInterval(60), calendar: calendar))
            let last = week.last!
            let selected = BandReceiptPeriod.interval(day: morning, now: morning.addingTimeInterval(55),
                                                       overnight: true, calendar: calendar)
            precondition(selected == last.observed)
            precondition(BandReceiptPeriod.interval(day: morning, now: followingWeek, overnight: true,
                                                     calendar: calendar) == last.period)
            precondition(BandReceiptPeriod.interval(day: followingWeek, now: morning, overnight: true,
                                                     calendar: calendar) == nil)
            precondition(BandReceiptPeriod.interval(day: followingWeek, now: morning, overnight: false,
                                                     calendar: calendar) == nil)
            let active = BandReceiptPeriod.interval(day: morning, now: morning.addingTimeInterval(55),
                                                    overnight: false, calendar: calendar)
            precondition(active == DateInterval(start: calendar.startOfDay(for: morning), end: morning))
            let fullDay = BandReceiptPeriod.interval(day: morning, now: followingWeek, overnight: false,
                                                     calendar: calendar)
            precondition(fullDay == calendar.dateInterval(of: .day, for: morning))
            let midnight = fullDay!.end
            precondition(BandReceiptPeriod.interval(day: morning, now: midnight.addingTimeInterval(0.5),
                                                    overnight: false, calendar: calendar)?.end == midnight.addingTimeInterval(-60))
            precondition(BandReceiptPeriod.interval(day: morning, now: midnight.addingTimeInterval(LiveSession.maximumCoverageGap),
                                                    overnight: false, calendar: calendar) == fullDay)
            let rest = RestWindow(kind: .main, start: last.period.start, onset: nil,
                                  end: morning, zoneID: calendar.timeZone.identifier)
            let nap = RestWindow(kind: .nap, start: morning.addingTimeInterval(-900),
                                 onset: nil, end: morning, zoneID: rest.zoneID)
            precondition(last.mainRest(in: [nap, rest], zone: calendar.timeZone) == rest)
            precondition(week[5].mainRest(in: [rest], zone: calendar.timeZone) == nil)
            precondition(last.mainRest(in: [nap], zone: calendar.timeZone) == nil)
            let away = RestWindow(kind: .main, start: last.period.start, onset: nil,
                                  end: morning, zoneID: "Pacific/Kiritimati")
            precondition(last.mainRest(in: [away], zone: calendar.timeZone) == nil)
            precondition(last.period.duration == Double(hours * 3600))
            precondition(last.observed.duration == Double((hours - 2) * 3600) && last.observed.end == morning)
            precondition(week.dropLast().allSatisfy { $0.observed == $0.period && $0.period.duration == 36000 })
            precondition(week[5].period.end == last.period.start.addingTimeInterval(-14 * 3600))
            let empty = try await last.coveredSeconds(from: db)
            precondition(empty == 0)
            func sample(_ recording: Int64, _ id: Int64, _ seconds: Double, _ elapsed: Double) async throws {
                try await db.insert(PhoneReceipt(recording: recording, id: id,
                    received: morning.addingTimeInterval(seconds), elapsed: elapsed, bpm: 78,
                    startsSegment: false, rrBytes: Data()))
            }
            // The rolling week must end on the chosen morning, not the last day of its page.
            let prior = week[5].period.start.addingTimeInterval(60)
            for index in 0...4 {
                try await db.insert(PhoneReceipt(recording: Int64(500 + month), id: Int64(index + 1),
                    received: prior.addingTimeInterval(Double(index)), elapsed: Double(index), bpm: 72,
                    startsSegment: false, rrBytes: Data([UInt8(index), 4]), contactConfirmed: index != 3))
            }
            let rolling = try await NightRecording.week(ending: morning, through: morning, database: db, calendar: calendar)
            precondition(rolling.map(\.observed) == week.map(\.observed))
            precondition(rolling[5].signal?.seconds == 4 && rolling[5].signal?.checkedIntervalSeconds == 4)
            precondition(rolling[5].signal?.longestIntervalDelivery?.duration == 4)
            precondition(rolling[5].signal?.longestBeatStretch?.duration == 2 && rolling[6].signal?.seconds == 0)
            let earlier = try await NightRecording.week(ending: week[5].period.end, through: followingWeek,
                                                        database: db, calendar: calendar)
            precondition(earlier.count == 7 && earlier.last?.id == rolling[5].id)
            precondition(earlier.last?.signal == rolling[5].signal)
            let key = Int64(month * 10)
            try await sample(key, 1, -7, 0)
            try await sample(key, 2, -5, 2)
            try await sample(key, 3, -1, 6)
            try await sample(key, 4, 1, 8)
            try await sample(key + 1, 1, -6, 0)
            try await sample(key + 1, 2, -4, 2)
            let partial = try await last.coveredSeconds(from: db)
            precondition(partial == 4)
            let later = NightWindow.week(through: morning.addingTimeInterval(10800), calendar: calendar).last!
            let complete = try await later.coveredSeconds(from: db)
            precondition(complete == 5 && later.observed == last.period)
            let refreshed = try await NightRecording.week(ending: morning, through: followingWeek,
                database: db, previous: rolling, calendar: calendar)
            precondition(refreshed[6].observed.duration == Double(hours) * 3600)
            precondition(refreshed[6].signal?.seconds == 5 && refreshed[6].signal?.longestBeatStretch == nil)
            precondition(refreshed[5].signal == rolling[5].signal)
            // The last pair can straddle 08:00. Don't cache the incomplete last minute for the day.
            let cutoff = last.period.end
            let penultimate = NightWindow(offset: 0, through: cutoff, calendar: calendar)!
            precondition(penultimate.observed.end == cutoff.addingTimeInterval(-60))
            for i in 0...450 {
                try await sample(key + 3, Int64(i + 1), 6299.5 + Double(i * 2), Double(i * 2))
            }
            let before = try await db.windowCoverage(in: penultimate.observed, includeIntervals: false)
            precondition(before?.lowest == nil)
            try await sample(key + 3, 452, 7200.5, 901)
            let final = NightWindow(offset: 0, through: cutoff.addingTimeInterval(2), calendar: calendar)!
            let overlapping = try await db.windowCoverage(in: final.observed, includeIntervals: false)
            precondition(overlapping?.overlap == true && overlapping?.lowest == nil)
            try await db.delete(key + 1)
            let after = try await db.windowCoverage(in: final.observed, includeIntervals: false)
            precondition(final == later && final != penultimate)
            precondition(after?.lowest == .init(start: cutoff.addingTimeInterval(-900), average: 78))
            try await sample(key + 2, 1, -3, 0)
            try await sample(key + 2, 2, -2, 10)
            let invalid = try await last.coveredSeconds(from: db)
            precondition(invalid == nil)
            for id in [key, key + 2, key + 3] { try await db.delete(id) }
            try await db.delete(Int64(500 + month))
            let reopened = try await NightRecording.week(ending: morning, through: followingWeek,
                                                         database: db, calendar: calendar)
            precondition(reopened.allSatisfy { $0.signal?.seconds == 0 })
            let cleared = try await last.coveredSeconds(from: db)
            precondition(cleared == 0)
        }
    }

    private static func checkSustainedRises() {
        let start = Date(timeIntervalSince1970: 1_793_517_600)
        func time(_ t: Int) -> Date { start.addingTimeInterval(Double(t)) }
        func point(_ t: Int, _ rate: Int) -> WindowCoverage.Point {
            .init(received: time(t), elapsed: Double(t), hasRR: false, bpm: rate)
        }
        func scan(duration: Double = 1020, high: Int = 90, split: Int? = nil, end: Int = 900,
                  skip: Int? = nil, mixed: Int? = nil, returned: Bool = true) -> WindowCoverage.Summary {
            var day = WindowCoverage(window: DateInterval(start: start, duration: duration), reviewRises: true)
            for t in 0..<Int(duration.rounded(.up)) where t != skip {
                let minute = t % 1200
                let rate = (300..<end).contains(minute) || (!returned && minute >= 960) ? high : 70
                day.add(from: point(t, rate), to: point(t + 1, rate), sessionStart: start,
                        startsSegment: t == split, recording: t == mixed ? 2 : 1)
            }
            return day.result!
        }
        let first = DateInterval(start: time(300), end: time(900))
        let second = DateInterval(start: time(1500), end: time(2100))
        let day = scan(duration: 2220)
        precondition(day.rises == [first, second])
        precondition(scan(high: 89).rises.isEmpty && scan(end: 840).rises.isEmpty)
        precondition(scan(duration: 1019.999).rises.isEmpty && scan(returned: false).rises.isEmpty)
        precondition(scan(split: 410).rises.isEmpty && scan(skip: 45).rises.isEmpty)
        precondition(scan(mixed: 601).rises.isEmpty && scan(skip: 920).rises.isEmpty)
        // 21,025 bpm·s over the baseline and 5,405 bpm·s per high minute differ by exactly 20 bpm.
        var equal = WindowCoverage(window: DateInterval(start: start, duration: 1020), reviewRises: true)
        for t in 0..<1020 {
            let rate = t == 0 ? 95 : (300..<900).contains(t) ? (t % 60 == 0 ? 95 : 90) : 70
            equal.add(from: point(t, rate), to: point(t + 1, rate), sessionStart: start, startsSegment: false, recording: 1)
        }
        precondition(equal.result?.rises == [first])
        let prior = RunRecord(start: time(-600), end: time(301), seconds: 901, source: .timer)
        let adjacent = RunRecord(start: time(900), end: time(1500), seconds: 600, source: .timer)
        precondition(day.unloggedRises(excluding: [adjacent]) == [first, second])
        precondition(day.unloggedRises(excluding: [prior]) == [second])

        // In each high minute a 2 s pair carries 100 bpm and a 1 s pair carries 70 bpm.
        // The mean by time reaches 90. A sample-count mean would miss the threshold.
        var weighted = WindowCoverage(window: DateInterval(start: start, duration: 1020), reviewRises: true)
        for t in stride(from: 0, to: 1020, by: 3) {
            weighted.add(from: point(t, (300..<900).contains(t) ? 100 : 70), to: point(t + 2, 70),
                         sessionStart: start, startsSegment: false, recording: 1)
            weighted.add(from: point(t + 2, 70), to: point(t + 3, 70),
                         sessionStart: start, startsSegment: false, recording: 1)
        }
        precondition(weighted.result?.rises == [first])
        weighted.add(from: point(1019, 70), to: point(1020, 70), sessionStart: start,
                     startsSegment: false, recording: 2)
        precondition(weighted.result?.overlap == true && weighted.result?.rises.isEmpty == true)
    }

    private static func checkPeak() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func point(_ t: Double, _ bpm: Int) -> WindowCoverage.Point {
            .init(received: start.addingTimeInterval(t), elapsed: t, hasRR: false, bpm: bpm)
        }
        var day = WindowCoverage(window: DateInterval(start: start, duration: 4_499.5), quarterHours: true)
        // The two-second pair from 899 to 901 contributes one second to each block.
        for t in 0..<4500 where t != 900 {
            let rate = t < 900 ? 60 : t < 1800 ? 120 : t < 2700 ? 40 : t < 3600 ? 85 : 210
            let end = t == 899 ? 901 : t + 1
            day.add(from: point(Double(t), rate), to: point(Double(end), rate),
                    sessionStart: start, startsSegment: t == 1900, recording: 1)
            if t == 899 { precondition(day.result?.peak == .init(start: start, average: 60)) }
        }
        let result = day.result!
        precondition(result.completeQuarters == 3 && result.peak?.start == start.addingTimeInterval(900))
        precondition(result.peak?.average == (60 + 899 * 120.0) / 900)
        precondition(result.lowest == .init(start: start, average: 60))
        precondition(result.firstBlock == result.lowest && result.changeBPM == 25)
        precondition(result.changeDescription == "25 bpm higher")
        precondition(result.lastBlock == .init(start: start.addingTimeInterval(2700), average: 85))
        let averages = (0...4).map { result.quarters[start.addingTimeInterval(Double($0 * 900))]?.average }
        precondition(averages == [60, result.peak?.average, nil, 85, nil])
        precondition(result.checkedIntervalSeconds == 0)
        day.add(from: point(4499, 180), to: point(4500, 180), sessionStart: start, startsSegment: false)
        precondition(day.result?.overlap == true && day.result?.peak == nil && day.result?.completeQuarters == 0)
        precondition(day.result?.lowest == nil && day.result?.changeBPM == nil)
        precondition(day.result?.firstBlock == nil && day.result?.lastBlock == nil)
        precondition(day.result?.quarters.values.allSatisfy { $0.average == nil } == true)

        var tied = WindowCoverage(window: DateInterval(start: start, duration: 2700))
        for t in stride(from: 0, to: 2700, by: 2) where t != 2400 {
            let rate = t < 1800 ? 90 : 210
            tied.add(from: point(Double(t), rate), to: point(Double(t + 2), rate),
                     sessionStart: start, startsSegment: false, recording: 1)
        }
        precondition(tied.result?.completeQuarters == 2 && tied.result?.peak == .init(start: start, average: 90))
        precondition(tied.result?.lowest == tied.result?.peak)
        precondition(tied.result?.changeBPM == 0 && tied.result?.lastBlock?.start == start.addingTimeInterval(900))
        precondition(tied.result?.changeDescription == "Same rounded average")

        // A cluster of readings after a gap contributes no time to the gap.
        var burst = WindowCoverage(window: DateInterval(start: start, duration: 1800), quarterHours: true)
        let offsets = [0.0, 4.485, 4.486, 4.487, 4.488] + (5...1800).map(Double.init)
        for (a, b) in zip(offsets, offsets.dropFirst()) {
            burst.add(from: point(a, a < 900 ? 45 : 74), to: point(b, 74), sessionStart: start,
                      startsSegment: b == 4.485, recording: 1)
        }
        let review = burst.result!
        precondition(abs(review.missing - 4.485) < 0.001 && review.completeQuarters == 1)
        precondition(review.lowest == .init(start: start.addingTimeInterval(900), average: 74))
        precondition(review.firstBlock == review.lastBlock && review.changeBPM == nil)
        precondition(review.changeDescription == nil)

        var falling = WindowCoverage(window: DateInterval(start: start, duration: 1800))
        for t in 0..<1800 {
            let bpm = t < 450 ? 82 : t < 900 ? 81 : t < 1300 ? 81 : 80
            falling.add(from: point(Double(t), bpm), to: point(Double(t + 1), bpm),
                        sessionStart: start, startsSegment: false, recording: 1)
        }
        precondition(falling.result?.changeBPM == -2)
        precondition(falling.result?.changeDescription == "2 bpm lower")
    }

    private static func checkSelection() {
        func time(_ s: Double) -> Date { Date(timeIntervalSince1970: s) }
        let period = DateInterval(start: time(0), end: time(3600))
        let rows = [RateWindow(start: time(0), low: 72, high: 72, count: 1),
                    RateWindow(start: time(1800), low: 61, high: 75, count: 2),
                    RateWindow(start: time(2700), low: 82, high: 82, count: 1)]
        let grid = RateBins(windows: rows, period: period, daily: false, through: time(1900))
        let bins = grid.bins
        precondition(bins.count == 4 && bins[0].center == time(450) && bins[0].value?.count == 1)
        precondition(grid.index(at: time(-1)) == nil && grid.index(at: time(0)) == 0)
        precondition(grid.index(at: time(899.9)) == 0 && grid.index(at: time(900)) == 1)
        precondition(!bins[1].partial && !bins[1].future && bins[1].value == nil)
        precondition(bins[2].partial && bins[2].through == time(1900) && bins[2].value?.count == 2)
        precondition(bins[3].future && !bins[3].partial && bins[3].value == nil)
        precondition(grid.move(from: 0, by: 1) == 1 && grid.move(from: 2, by: -1) == 1)
        precondition(grid.move(from: 0, by: -1) == nil && grid.move(from: 3, by: 1) == nil)
        let exact = RateBins(windows: rows, period: period, daily: false, through: time(1800))
        precondition(exact.bins[2].future && exact.bins[2].value == nil)
    }
}
