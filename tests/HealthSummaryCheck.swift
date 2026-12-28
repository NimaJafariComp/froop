import Foundation

@main
struct HealthSummaryCheck {
    static func main() {
        func time(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
        func sample(_ start: Double, _ end: Double, _ state: SleepSample.State = .asleep,
                    source: String = "A") -> SleepSample {
            SleepSample(start: time(start), end: time(end), state: state,
                        sourceID: source, source: "Watch")
        }

        let sources = HealthSource.choices([HealthSource(id: "A", name: "Watch"),
                                            HealthSource(id: "B", name: "Watch"),
                                            HealthSource(id: "A", name: "Old name")])
        precondition(sources.map(\.id) == ["A", "B"] && sources.map(\.name) == ["Watch (1)", "Watch (2)"])
        precondition(HealthSource.choices([sources[0]]).first?.name == "Watch (1)")
        precondition(HealthMetric.oxygen.displayValue(0.98) == 98)
        precondition(HealthMetric.oxygen.displayValue(98) == nil)
        precondition(HealthMetric.fat.displayValue(-0.1) == nil)
        precondition(HealthMetric.resting.displayValue(.infinity) == nil)
        precondition(HealthMetric.variability.displayValue(36) == 36)
        let window = time(0)..<time(100)
        let records = [
            sample(0, 100, .inBed), sample(10, 40), sample(-10, 20), sample(10, 40),
            sample(40, 50), sample(25, 30, .awake), sample(27, 33, .awake),
            sample(10, 85, source: "B"), sample(99, 145, .awake, source: "B"),
            sample(90, 110), sample(10, 10), sample(120, 130, source: "B")
        ]
        let blocks = SleepBlock.recorded(records, in: window)
        precondition(blocks.map(\.start) == [time(90), time(33), time(0)])
        precondition(blocks.map(\.duration) == [10, 17, 25])
        precondition(SleepBlock.recorded(records.reversed(), in: window) == blocks)
        precondition(SleepBlock.recorded([sample(0, 80, .inBed), sample(10, 50, .awake)], in: window).isEmpty)
        precondition(SleepBlock.recorded([], in: window).isEmpty)
        precondition(SleepBlock.recorded(records, in: time(20)..<time(20)).isEmpty)

        let staged = [
            sample(-10, 50, .core), sample(5, 20, .core), sample(5, 20, .core),
            sample(20, 30, .deep), sample(35, 40), sample(50, 60, .deep),
            sample(57, 60, .unknown), sample(60, 90, .rem),
            sample(65, 70, .awake), sample(68, 75, .awake), sample(90, 110),
            sample(0, 95, .inBed), sample(0, 99, .deep, source: "B"),
            sample(0, 120, .awake, source: "B"), sample(90, .infinity, .rem, source: "B")
        ]
        let detailed = SleepBlock.recorded(staged, in: window)
        precondition(SleepBlock.recorded(staged.reversed(), in: window) == detailed)
        precondition(detailed.map(\.start) == [time(75), time(60), time(0)])
        precondition(detailed.map(\.duration) == [25, 5, 57])
        let spans = detailed.reversed().flatMap(\.segments)
        precondition(spans.map(\.stage) == [.core, .unclear, .core, .unclear, .core, .deep, .rem, .rem, .unclear])
        precondition(spans.map(\.duration) == [20, 10, 5, 5, 10, 7, 5, 15, 10])
        precondition(SleepBlock.recorded([sample(1, 3, .unknown), sample(4, 5, .inBed)], in: window).isEmpty)
        let tie = [sample(0, 40, .rem), sample(10, 40, .deep, source: "B")]
        precondition(SleepBlock.recorded(tie, in: window).first?.duration == 30)
        precondition(SleepBlock.recorded(tie.reversed(), in: window) == SleepBlock.recorded(tie, in: window))

        let conflict = [sample(0, 20, .core), sample(20, 90, .deep, source: "B"),
                        sample(20, 95, .awake, source: "B")]
        let surviving = SleepBlock.recorded(conflict, in: window)
        precondition(surviving.count == 1 && surviving.first?.duration == 20)
        precondition(surviving.first?.segments.first?.stage == .core)

        let day = 86_400.0
        let week = SleepSummary(samples: [
            sample(-5, 10, .core), sample(day - 10, day + 15, .deep),
            sample(7 * day - 22, 7 * day + 1, .rem)
        ], endingAt: time(7 * day))
        precondition(week.window == time(0)..<time(7 * day))
        precondition(week.blocks.map(\.duration) == [22, 25, 10])
        precondition(week.rows.map(\.duration) == [20, 15, 0, 0, 0, 0, 22])
        precondition(week.rows[0].segments.map(\.stage) == [.core, .deep])
        precondition(week.rows[1].segments.first?.start == time(day))
        precondition(week.durations == [.core: 10, .deep: 25, .rem: 22])
        precondition(week.total == 57 && week.durations.values.reduce(0, +) == week.total)
        precondition(week.rows.reduce(0) { $0 + $1.duration } == week.total)
        let empty = SleepSummary(samples: [], endingAt: time(7 * day))
        precondition(empty.blocks.isEmpty && empty.durations.isEmpty && empty.rows.allSatisfy { $0.segments.isEmpty })
        print("Sleep source selection, clipped intervals, stage conflicts, gaps and seven-day totals passed")
    }
}
