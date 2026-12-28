import Accessibility
import Charts
import SwiftUI

struct StressCard: View {
    let receiver: Receiver
    let date: Date
    let active: Bool
    @State private var estimate: StressTimeline.Estimate?
    let open: () -> Void
    private var sample: Bool { FeatureContext(day: .now).sample }

    private var caption: String {
        if sample { return "Explore the sample timeline and workouts." }
        guard active, !receiver.relaying, let estimate else { return "See how your pulse and beat timing changed." }
        if let last = estimate.spans.last {
            let score = last.value.formatted(.number.precision(.fractionLength(1)))
            let time = last.time.end.formatted(date: .omitted, time: .shortened)
            return "\(score) of 3 · \(last.level.rawValue) at \(time). Experimental · \(estimate.source)"
        }
        return estimate.priorDays < 3 ? "Learning your usual rhythm · \(estimate.priorDays) of 3 days"
            : "No complete minutes of beat timing for this day."
    }

    var body: some View {
        let day = Calendar.current.dateInterval(of: .day, for: date)
        let visible = active && !sample && !receiver.relaying
        let refresh = Calendar.current.isDateInToday(date)
            ? Calendar.current.dateInterval(of: .minute, for: date)?.start : day?.start
        Button(action: open) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Stress Monitor", systemImage: "gauge.with.dots.needle.33percent").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Palette.secondaryText)
                }
                if visible, let estimate, let first = estimate.spans.first, let last = estimate.spans.last {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text("Last reading · \(last.time.end, format: .dateTime.hour().minute())")
                            Spacer()
                            score(last)
                        }
                        VStack(alignment: .leading) {
                            score(last)
                            Text("Last reading · \(last.time.end, format: .dateTime.hour().minute())")
                        }
                    }.font(.subheadline.monospacedDigit())
                    StressTrace(records: estimate.spans, start: first.time.start, end: last.time.end, cursor: nil)
                        .frame(height: 118).allowsHitTesting(false).accessibilityHidden(true)
                    Text("Experimental · \(estimate.source) · Gaps have no reading")
                        .font(.caption).foregroundStyle(Palette.secondaryText)
                } else {
                    Text(caption).font(.subheadline).foregroundStyle(Palette.secondaryText)
                }
            }
            .multilineTextAlignment(.leading).precisionPanel(tint: Palette.stress).privacySensitive()
        }
        .buttonStyle(.plain).accessibilityLabel("Stress Monitor")
        .accessibilityValue(caption)
        .task(id: visible ? refresh : nil) {
            estimate = nil
            guard visible, let day, let result = try? await StressTimeline.estimate(
                day: day, through: .now, database: receiver.recorder.database, workouts: []),
                !Task.isCancelled else { return }
            estimate = result
        }
        .accessibilityHint("Review recorded levels and time spent in each range")
    }

    private func score(_ record: StressTimeline.Span) -> some View {
        Text("\(record.level.rawValue) · \(record.value, format: .number.precision(.fractionLength(1)))")
            .bold().foregroundStyle(record.level.tint)
    }
}

struct BreathingMinute: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: ContinuousClock.Instant?
    @State private var held = Duration.zero

    private func elapsed(_ now: ContinuousClock.Instant) -> Duration {
        min(.seconds(60), held + (start.map { now - $0 } ?? .zero))
    }

    private func pause() {
        held = elapsed(.now)
        start = nil
    }

    var body: some View {
        VStack(spacing: 18) {
            LifeHeader(title: "Guided breathing", close: { dismiss() })
            ScrollView {
                TimelineView(.animation(minimumInterval: reduceMotion ? 0.25 : 1.0 / 30, paused: start == nil)) { _ in
                    let elapsedTime = elapsed(.now)
                    let seconds = Int(elapsedTime.components.seconds)
                    let done = seconds == 60
                    let progress = (elapsedTime / .seconds(1)).truncatingRemainder(dividingBy: 10)
                    let cue = done ? "Done" : start == nil ? (held == .zero ? "Ready" : "Paused") : progress < 5 ? "Inhale" : "Exhale"
                    VStack(spacing: 22) {
                        Text("One minute · Five seconds in, five out").font(.subheadline)
                        Circle().fill(.teal.opacity(0.16)).frame(width: 200, height: 200)
                            .scaleEffect(reduceMotion ? 1 : 0.88 - 0.12 * cos(progress * .pi / 5))
                            .overlay {
                                VStack {
                                    Text(cue).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.6)
                                    Text("\(60 - seconds) sec").monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                                }
                            }
                            .onChange(of: cue) { _, next in
                                if phase == .active { AccessibilityNotification.Announcement(next).post() }
                            }
                        HStack(spacing: 16) {
                            if !done {
                                Button(start != nil ? "Pause" : held == .zero ? "Start" : "Resume") {
                                    if start == nil { start = .now } else { pause() }
                                }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                            }
                            Button(done ? "Done" : "Stop") { dismiss() }.buttonStyle(.bordered).controlSize(.large)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .onChange(of: done) { _, finished in if finished { pause() } }
                }
            }
        }
        .padding(.horizontal, 16)
        .onChange(of: phase) { _, next in if next != .active { pause() } }
    }
}

struct StrainRecoveryCard: View {
    let today: Date
    @Binding var offset: Int
    let daySignal: WindowCoverage.Summary?
    let nightSignal: WindowCoverage.Summary?
    let scores: NightEstimate?
    @Environment(\.dynamicTypeSize) private var type
    @State private var info = false

    var body: some View {
        VStack(spacing: 7) {
            Button { info = true } label: {
                HStack {
                    Text("Strain & Recovery").lifeCaption()
                    Spacer()
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("About Strain and Recovery")
            let weekEnd = NightWindow.offsets(including: offset).upperBound
            if let date = Calendar.current.date(byAdding: .day, value: weekEnd, to: today) {
                ScoreWeekChart(day: date)
            }
            let columns = type >= .xxLarge ? 3 : 7
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: columns)) {
                ForEach(NightWindow.offsets(including: offset), id: \.self) { day in
                    let date = Calendar.current.date(byAdding: .day, value: day, to: today) ?? today
                    Button { offset = day } label: {
                        VStack(spacing: 4) {
                            Text(date, format: .dateTime.weekday(.narrow)).font(.caption)
                            Text(date, format: .dateTime.day()).font(.subheadline.weight(.semibold))
                        }
                        .padding(.vertical, 5).frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(day == offset ? Palette.night : Palette.secondaryText)
                        .background(day == offset ? Palette.action : .clear, in: Capsule())
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                    .accessibilityAddTraits(day == offset ? .isSelected : [])
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                let strain = daySignal?.loadProfile?.recordedStrain
                if let strain {
                    LabeledContent("Recorded strain", value: "\(strain.formatted(.number.precision(.fractionLength(1)))) / 21")
                }
                if let recovery = scores?.recovery {
                    LabeledContent("Recovery", value: "\(recovery)%")
                }
                if strain != nil || scores?.recovery != nil {
                    Text("Experimental · Strain tracks recorded effort. Recovery compares overnight pulse and beat timing with your usual range.")
                        .font(.footnote).foregroundStyle(Palette.secondaryText)
                }
                if let groups = daySignal?.zoneGroups, groups.lower + groups.upper > 0 {
                    Label("Time in your heart rate zones", systemImage: "bolt.fill").foregroundStyle(Palette.activity)
                    LabeledContent("Zones 1–3", value: NightWindow.duration(groups.lower))
                    LabeledContent("Zones 4–5", value: NightWindow.duration(groups.upper))
                    if daySignal?.partial == true {
                        Text("Only recorded time counts toward your zones.").foregroundStyle(Palette.secondaryText)
                    }
                }
                if let nightSignal, (nightSignal.checkedIntervalSeconds ?? 0) > 0 {
                    Label("Overnight beat timing", systemImage: "heart.fill").foregroundStyle(Palette.pulse)
                    BeatStretchNote(summary: nightSignal)
                    if scores?.recovery == nil {
                        Text("Recovery needs a clear night and enough previous readings.").foregroundStyle(Palette.secondaryText)
                    }
                } else if strain == nil && scores?.recovery == nil {
                    Text("Choose a day to review your recordings.").foregroundStyle(Palette.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(.subheadline).privacySensitive()
        }
        .precisionPanel(tint: Palette.activity)
        .buttonStyle(.plain)
        .alert("Strain & Recovery", isPresented: $info) {
            Button("Done", role: .cancel) {}
        } message: {
            Text("Select a day to review it on Today. Strain uses a 0–21 scale and Recovery uses 0–100%. Only supported estimates appear. Gaps in heart rate can lower recorded strain.")
        }
    }
}

struct ScoreWeekChart: View {
    let day: Date
    @Environment(Receiver.self) private var receiver: Receiver?
    @Environment(\.scenePhase) private var phase
    @State private var loaded: (Request, [Reading])?
    @State private var failed: Request?
    @State private var retry = 0

    private struct Request: Equatable {
        let end: Date
        let revision: Int
        let maximum: Int?
        let retry: Int
    }

    private struct Reading {
        let date: Date
        let strain: Double?
        let recovery: Int?
        let fromBand: Bool
    }

    var body: some View {
        let key = receiver.flatMap { source in
            phase == .active && !source.relaying && !FeatureContext(day: day).sample
                ? Request(end: Calendar.current.startOfDay(for: day), revision: source.archiveRevision,
                          maximum: source.strainMaximum, retry: retry) : nil
        }
        VStack(alignment: .leading, spacing: 10) {
            if let key, let loaded, key == loaded.0 {
                if loaded.1.contains(where: { $0.strain != nil || $0.recovery != nil }) {
                    HStack {
                        Label("Strain · 0–21", systemImage: "circle.fill").foregroundStyle(Palette.activity)
                        Spacer()
                        Label("Recovery · %", systemImage: "diamond.fill").foregroundStyle(Palette.pulse)
                    }.font(.caption.bold())
                    plot(loaded.1)
                    Text("Seven days · Gaps mean a score is unavailable.")
                        .font(.caption).foregroundStyle(Palette.secondaryText)
                } else {
                    Text("No scores yet for this week.").foregroundStyle(Palette.secondaryText)
                }
            } else if let key, failed == key {
                Button("Couldn’t load this week. Try again") { retry += 1 }.frame(minHeight: 44)
            } else if key != nil {
                ProgressView("Checking this week…")
            }
        }
        .privacySensitive()
        .task(id: key) {
            guard let key, let receiver else { loaded = nil; return }
            let database = receiver.recorder.database
            let now = Date.now
            do {
                let nights = try await database.recoveryHistory(endingOn: key.end, days: 7, through: now)
                var readings: [Reading] = []
                for offset in -6...0 {
                    try Task.checkCancellation()
                    guard let date = Calendar.current.date(byAdding: .day, value: offset, to: key.end) else { return }
                    var strain: Double?
                    if let maximum = key.maximum, let period = BandReceiptPeriod.interval(day: date, now: now, overnight: false) {
                        let summary = try await database.dailyCoverage(in: period, maximum: maximum)
                        strain = summary?.loadProfile?.recordedStrain
                    }
                    readings.append(Reading(date: date, strain: strain, recovery: nights[date]?.recovery,
                                            fromBand: nights[date]?.current.fromBand ?? false))
                }
                if !Task.isCancelled { loaded = (key, readings) }
            } catch {
                if !Task.isCancelled { failed = key }
            }
        }
    }

    private func plot(_ rows: [Reading]) -> some View {
        Chart {
            ForEach(rows.indices, id: \.self) { i in
                let row = rows[i]
                if let strain = row.strain {
                    let run = rows[..<i].lastIndex { $0.strain == nil } ?? -1
                    LineMark(x: .value("Day", Double(i)), y: .value("Strain", strain), series: .value("Range", "S\(run)"))
                        .foregroundStyle(Palette.activity).accessibilityHidden(true)
                    PointMark(x: .value("Day", Double(i)), y: .value("Strain", strain))
                        .foregroundStyle(Palette.activity).symbolSize(38)
                        .accessibilityLabel("Strain, \(row.date, format: .dateTime.month().day())")
                        .accessibilityValue("\(strain, format: .number.precision(.fractionLength(1))) of 21")
                }
                if let recovery = row.recovery {
                    let run = rows[..<i].lastIndex { $0.recovery == nil || $0.fromBand != row.fromBand } ?? -1
                    let y = Double(recovery) * 21 / 100
                    LineMark(x: .value("Day", Double(i)), y: .value("Recovery", y), series: .value("Range", "R\(run)"))
                        .foregroundStyle(Palette.pulse).accessibilityHidden(true)
                    PointMark(x: .value("Day", Double(i)), y: .value("Recovery", y))
                        .foregroundStyle(Palette.pulse).symbol(.diamond).symbolSize(48)
                        .accessibilityLabel("Recovery, \(row.date, format: .dateTime.month().day())")
                        .accessibilityValue("\(recovery)%")
                }
            }
        }
        .chartXScale(domain: -0.25...6.25)
        .chartYScale(domain: -1.0...22.0)
        .chartXAxis {
            AxisMarks(values: rows.indices.map { Double($0) }) { tick in
                AxisValueLabel {
                    if let i = tick.as(Double.self), rows.indices.contains(Int(i)) {
                        Text(rows[Int(i)].date, format: .dateTime.weekday(.narrow))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [0.0, 7.0, 14.0, 21.0]) {
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                AxisValueLabel().foregroundStyle(Palette.activity)
            }
            AxisMarks(position: .trailing, values: [0.0, 7.0, 14.0, 21.0]) { tick in
                AxisValueLabel {
                    if let y = tick.as(Double.self) {
                        Text((y / 21).formatted(.percent.precision(.fractionLength(0)))).foregroundStyle(Palette.pulse)
                    }
                }
            }
        }
        .frame(height: 162)
    }
}
