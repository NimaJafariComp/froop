import Charts
import SwiftUI

private extension SleepTimeline.Stage {
    var lane: Double {
        switch self {
        case .awake: 3.5
        case .rem: 2.5
        case .light: 1.5
        case .deep: 0.5
        }
    }

    var color: Color {
        switch self {
        case .awake: Palette.heart
        case .rem: Palette.activity
        case .light: Palette.sleep
        case .deep: Color("PulseDeep")
        }
    }

    var detail: String {
        switch self {
        case .awake: "Time awake within the night, including time before sleep and after waking."
        case .rem: "Rapid eye movement sleep. Together with deep sleep, this contributes to the restorative total."
        case .light: "The lighter periods of non-REM sleep. These minutes count toward time asleep."
        case .deep: "Slow-wave sleep. These minutes count toward both time asleep and restorative sleep."
        }
    }
}

extension FeatureContext {
    var stages: SleepTimeline? {
        #if DEBUG && targetEnvironment(simulator)
        guard sample else { return nil }
        let wake = Calendar.current.startOfDay(for: day).addingTimeInterval(6 * 3600)
        let start = wake.addingTimeInterval(-8 * 3600)
        let periods: [(SleepTimeline.Stage, Range<Int>)] = [
            (.awake, 0..<15), (.light, 15..<38), (.deep, 38..<79), (.light, 79..<103),
            (.rem, 103..<127), (.light, 127..<167), (.deep, 167..<211), (.awake, 211..<219),
            (.light, 219..<260), (.rem, 260..<292), (.light, 292..<340), (.deep, 340..<358),
            (.light, 358..<402), (.rem, 402..<450), (.light, 450..<468), (.awake, 468..<480)
        ]
        let spans = periods.compactMap { stage, minutes -> SleepTimeline.Span? in
            if gaps && minutes.lowerBound == 219 { return nil }
            let interval = DateInterval(start: start.addingTimeInterval(Double(minutes.lowerBound * 60)),
                                        duration: Double(minutes.count * 60))
            return .init(stage: stage, interval: interval)
        }
        return SleepTimeline(window: DateInterval(start: start, end: wake), spans: spans)
        #else
        return nil
        #endif
    }
}

struct SleepStagesPage: View {
    let context: FeatureContext
    var timeline: SleepTimeline?

    var body: some View {
        let night = timeline ?? context.stages
        FeaturePage("Sleep stages", context: context, calibration: .sleepStages) {
            if let night {
                HStack(alignment: .top) {
                    metric("Time asleep", night.asleep)
                    Spacer()
                    metric("Restorative", night.restorative)
                }
                StagePlot(night: night, breakdown: true).precisionPanel()
            } else {
                ExperimentalStageReview(context: context)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Guide to the stages").lifeCaption().foregroundStyle(Palette.secondaryText)
                ForEach(SleepTimeline.Stage.allCases, id: \.self) { stage in
                    DisclosureGroup {
                        Text(stage.detail).font(.subheadline).foregroundStyle(Palette.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
                    } label: {
                        HStack(spacing: 10) {
                            Circle().fill(stage.color).frame(width: 9, height: 9)
                            Text(stage.rawValue).font(.subheadline.weight(.semibold)).frame(minWidth: 48, alignment: .leading)
                        }.frame(minHeight: 44)
                    }
                    if stage != .deep { Divider() }
                }
            }.precisionPanel()
            if let night {
                SleepContinuity(night: night)
            } else {
                Label("Restorative sleep", systemImage: "sparkles").font(.headline)
                Text("Deep and REM sleep add up to restorative sleep. Both stages and a complete timeline are needed for a total.")
                    .font(.subheadline).foregroundStyle(Palette.secondaryText)
            }
        }
        .tint(Palette.sleep)
    }

    private func metric(_ label: String, _ time: TimeInterval?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).lifeCaption().foregroundStyle(Palette.secondaryText)
            PrecisionValue(value: time.map(NightWindow.displayTime) ?? "—", unit: "", size: 32)
        }
    }
}

struct ExperimentalStageReview: View {
    let context: FeatureContext
    var inline = false
    @Environment(Receiver.self) private var receiver: Receiver?
    @Environment(\.scenePhase) private var phase
    @State private var requested = false
    @State private var result: (key: Request, timeline: SleepTimeline?, pulse: [NightPulsePoint])?
    @State private var failed = false
    @State private var retry = false

    private struct Request: Equatable {
        let window: DateInterval
        let revision: Int
        let retry: Bool
    }

    private var request: Request? {
        guard inline || requested, !context.sample, phase == .active, let receiver, !receiver.relaying,
              let window = RateWindow.overnight(endingOn: context.day), window.end <= Date.now else { return nil }
        return Request(window: window, revision: receiver.archiveRevision, retry: retry)
    }

    var body: some View {
        let key = request
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Sleep stages", systemImage: "moon.stars.fill").font(.subheadline.bold())
                Spacer()
                Text(context.sample ? "Sample" : "Experimental").font(.caption).foregroundStyle(Palette.secondaryText)
            }.foregroundStyle(Palette.sleep)
            if let sample = context.stages {
                StagePlot(night: sample, breakdown: true)
            } else if let key, let result, result.key == key {
                if let night = result.timeline {
                    StagePlot(night: night, breakdown: true, pulse: result.pulse).id(key.window).privacySensitive()
                    if !inline {
                        Text("Heart rate can suggest patterns, but it often confuses stages. These estimates don’t affect your scores.")
                    }
                } else {
                    Text("We need a complete sleep period with at least two hours of changing heart rate saved on your band. Your diary can’t fill missing readings.")
                }
                if !inline { Button("Hide estimate") { requested = false }.frame(minHeight: 44) }
            } else if key != nil && !failed {
                ProgressView("Reading your night…")
            } else if inline {
                if failed {
                    Button("Couldn’t read band history. Try again") { retry.toggle() }.frame(minHeight: 44)
                } else if let window = RateWindow.overnight(endingOn: context.day), window.end > Date.now {
                    Text("Check after 8 AM for last night’s stages.").foregroundStyle(Palette.secondaryText)
                } else {
                    Text("Waiting for overnight band readings.").foregroundStyle(Palette.secondaryText)
                }
            } else {
                Text("Explore possible stages from your band’s saved heart rate. In our tests on public wrist data, we left 18% of eligible intervals blank. Of the rest, 61% matched lab labels. We haven’t tested this on your MG.")
                if failed {
                    Button("Couldn’t read band history. Try again") { retry.toggle() }.frame(minHeight: 44)
                } else if !context.sample, let receiver, !receiver.relaying {
                    if let window = RateWindow.overnight(endingOn: context.day), window.end <= Date.now {
                        Button("Explore estimates") { requested = true }
                            .buttonStyle(.bordered).frame(minHeight: 44)
                    } else {
                        Text("Check after 8 AM when the overnight window closes.")
                    }
                }
            }
            if inline, result?.timeline != nil {
                DisclosureGroup("About these estimates") {
                    Text("We estimate stages from heart rate. On public wrist data, 61% of classified intervals matched lab labels. We haven’t validated this on your MG. Stages don’t affect your scores.")
                    if let source = URL(string: "https://physionet.org/content/sleep-accel/1.0.0/") {
                        Link("Study data · Walch, PhysioNet", destination: source)
                    }
                }.font(.footnote).frame(minHeight: 44)
            } else if !inline, let source = URL(string: "https://physionet.org/content/sleep-accel/1.0.0/") {
                Link("Study data · Walch, PhysioNet", destination: source)
                    .font(.footnote).frame(minHeight: 44)
            }
        }
        .font(.subheadline).precisionPanel(tint: Palette.sleep)
        .task(id: key) {
            result = nil
            failed = false
            guard let key, let receiver else { return }
            do {
                let input = try await receiver.recorder.database.stageInput(in: key.window)
                guard !Task.isCancelled else { return }
                let night = input.flatMap { PulseStageExperiment.estimate(window: $0.window, rates: $0.rates) }
                result = (key, night, input.map { NightPulsePoint.trace(start: $0.window.start, rates: $0.rates) } ?? [])
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

struct StageSparkline: View {
    let night: SleepTimeline

    var body: some View {
        Canvas { context, size in
            let scale = size.width / night.window.duration
            var previous: SleepTimeline.Span?
            for span in night.spans {
                let x = span.interval.start.timeIntervalSince(night.window.start) * scale
                let y = size.height * (1 - span.stage.lane / 4)
                let width = span.interval.duration * scale
                if let previous, previous.interval.end == span.interval.start {
                    var link = Path()
                    link.move(to: CGPoint(x: x, y: size.height * (1 - previous.stage.lane / 4)))
                    link.addLine(to: CGPoint(x: x, y: y))
                    context.stroke(link, with: .color(span.stage.color), lineWidth: 1)
                }
                let bar = CGRect(x: x, y: y - 2.5, width: width, height: 5)
                context.fill(Path(roundedRect: bar, cornerRadius: 1.5), with: .color(span.stage.color))
                previous = span
            }
        }.frame(height: 38).accessibilityHidden(true)
    }
}

private struct NightPulsePoint: Identifiable {
    let id: Date
    let bpm: Double

    // stageInput requires a contiguous, validated reading for every second.
    static func trace(start: Date, rates: [Double]) -> [Self] {
        stride(from: 0, to: rates.count, by: 30).map { i in
            let slice = rates[i..<min(i + 30, rates.count)]
            return Self(id: start.addingTimeInterval(Double(i)),
                        bpm: slice.reduce(0, +) / Double(slice.count))
        }
    }
}

private struct NightPulseChart: View {
    let night: SleepTimeline
    let points: [NightPulsePoint]
    let focus: SleepTimeline.Stage?
    @Binding var cursor: Date?

    var body: some View {
        let low = floor((points.map(\.bpm).min() ?? 0) / 5) * 5
        let high = ceil((points.map(\.bpm).max() ?? 0) / 5) * 5
        Chart {
            ForEach(points) { sample in
                LineMark(x: .value("Time", sample.id), y: .value("BPM", sample.bpm))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                    .foregroundStyle(Palette.sleep.opacity(focus == nil ? 0.95 : 0.32))
            }
            if let cursor {
                RuleMark(x: .value("Time", cursor)).lineStyle(.init(lineWidth: 1, dash: [3, 3]))
            }
        }
        .chartXScale(domain: night.window.start...night.window.end)
        .chartYScale(domain: (low - 4)...(high + 4))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                AxisValueLabel()
            }
        }
        .chartXAxis(.hidden)
        .chartPlotStyle { plot in
            plot.overlay {
                Canvas { context, size in
                    guard let focus else { return }
                    let scale = size.width / night.window.duration
                    var mask = Path()
                    for span in night.spans where span.stage == focus {
                        let x = span.interval.start.timeIntervalSince(night.window.start) * scale
                        mask.addRect(CGRect(x: x, y: 0, width: span.interval.duration * scale, height: size.height))
                    }
                    context.clip(to: mask)
                    context.fill(mask, with: .linearGradient(Gradient(colors: [focus.color.opacity(0.35), .clear]),
                                                             startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    var trace = Path()
                    for sample in points {
                        let x = sample.id.timeIntervalSince(night.window.start) * scale
                        let point = CGPoint(x: x, y: size.height * (high + 4 - sample.bpm) / (high - low + 8))
                        if trace.isEmpty { trace.move(to: point) } else { trace.addLine(to: point) }
                    }
                    context.stroke(trace, with: .color(focus.color), lineWidth: 1.8)
                }.allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .inspectTime($cursor)
        .frame(height: 108)
        .accessibilityLabel("Overnight heart rate, 30 second averages in beats per minute")
    }
}

private struct StagePlot: View {
    let night: SleepTimeline
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var breakdown = false
    var pulse: [NightPulsePoint] = []
    @State private var lanes = false
    @State private var focus: SleepTimeline.Stage?
    @ScaledMetric(relativeTo: .caption) private var plotHeight = 154.0
    @State private var cursor: Date?

    var body: some View {
        let window = night.window
        let selected = cursor.flatMap { night.span(at: $0) }
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(focus?.rawValue ?? "Overnight").lifeCaption()
                    .foregroundStyle(focus?.color ?? .primary)
                    .contentTransition(.opacity)
                Spacer()
                Text("\(window.clockTime(window.start)) – \(window.clockTime(window.end))")
                    .font(.caption.monospacedDigit()).foregroundStyle(Palette.secondaryText)
            }
            if !pulse.isEmpty {
                HStack {
                    Text(lanes ? "Sleep stages" : "Heart rate · bpm").font(.subheadline.bold())
                    Spacer()
                    Button { lanes.toggle() } label: {
                        Label(lanes ? "Heart rate" : "Stages", systemImage: lanes ? "waveform.path.ecg" : "chart.bar.xaxis")
                            .font(.footnote.bold()).frame(minHeight: 44).contentShape(Rectangle())
                    }
                }.padding(.vertical, -6)
            }
            if !pulse.isEmpty && !lanes {
                NightPulseChart(night: night, points: pulse, focus: focus, cursor: inspection)
                    .accessibilityIdentifier("sleep.timeline")
            } else {
                stageLanes
            }
            Group {
                if let focus {
                    Text("\(focus.rawValue) · \(NightWindow.displayTime(night.totals[focus] ?? 0)) across the night")
                        .foregroundStyle(focus.color)
                } else if let span = selected {
                    Text("\(span.stage.rawValue) · \(window.clockTime(span.interval.start)) – \(window.clockTime(span.interval.end)) · \(NightWindow.displayTime(span.interval.duration))")
                        .foregroundStyle(span.stage.color)
                } else if let cursor {
                    Text("\(window.clockTime(cursor)) · No stage recorded")
                } else {
                    Label(breakdown ? "Slide on the chart or tap a stage below" : "Tap or slide to see each stage", systemImage: "hand.draw")
                }
            }
            .font(.footnote.weight(.medium).monospacedDigit()).foregroundStyle(Palette.secondaryText)
            .contentTransition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected?.id)
            if night.missing > 0 {
                Label("\(NightWindow.displayTime(night.missing)) without a stage estimate", systemImage: "rectangle.dashed")
                    .font(.footnote).foregroundStyle(Palette.stress)
            }
            if breakdown {
                Divider()
                HStack {
                    Text(focus == nil ? "Share of the night" : "When stages occurred").lifeCaption().foregroundStyle(Palette.secondaryText)
                    Spacer()
                    Button { select(nil) } label: {
                        Label("All", systemImage: "arrow.uturn.backward")
                            .font(.footnote.bold()).frame(minWidth: 48, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(focus == nil && cursor == nil)
                    .accessibilityLabel("Show the whole night")
                }.padding(.vertical, -6)
                VStack(spacing: 0) {
                    ForEach([SleepTimeline.Stage.awake, .light, .deep, .rem], id: \.self) { stage in
                        stageButton(stage)
                    }
                }
            }
        }
    }

    private var inspection: Binding<Date?> {
        Binding(get: { cursor }, set: { time in
            if time != nil { focus = nil }
            cursor = time
        })
    }

    private var stageLanes: some View {
        let window = night.window
        let selected = cursor.flatMap { night.span(at: $0) }
        return Chart {
            ForEach(night.spans.indices, id: \.self) { index in
                let span = night.spans[index]
                let prior = index > 0 ? night.spans[index - 1] : nil
                let previousEnd = prior?.interval.end ?? window.start
                if previousEnd < span.interval.start {
                    gap(from: previousEnd, to: span.interval.start)
                }
                if let prior, prior.interval.end == span.interval.start {
                    RuleMark(x: .value("Change", span.interval.start),
                             yStart: .value("From", prior.stage.lane), yEnd: .value("To", span.stage.lane))
                        .foregroundStyle(span.stage.color.opacity(0.72))
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .accessibilityHidden(true)
                }
                let highlighted = focus == span.stage
                if highlighted {
                    RectangleMark(xStart: .value("Stage start", span.interval.start),
                                  xEnd: .value("Stage end", span.interval.end))
                        .foregroundStyle(span.stage.color.opacity(0.15))
                        .accessibilityHidden(true)
                }
                BarMark(xStart: .value("Start", span.interval.start), xEnd: .value("End", span.interval.end),
                        y: .value("Stage", span.stage.lane), height: .fixed(highlighted ? 32 : (focus == nil ? 24 : 8)))
                    .foregroundStyle(span.stage.color.gradient).cornerRadius(5)
                    .opacity(focus != nil ? (highlighted ? 1 : 0.32) : (cursor == nil || selected?.id == span.id ? 1 : 0.52))
                    .accessibilityLabel(span.stage.rawValue)
                    .accessibilityValue("\(window.clockTime(span.interval.start)) to \(window.clockTime(span.interval.end)), \(NightWindow.displayTime(span.interval.duration))")
            }
            if let end = night.spans.last?.interval.end, end < window.end {
                gap(from: end, to: window.end)
            }
            if let cursor {
                RuleMark(x: .value("Time", cursor)).foregroundStyle(Color.primary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .chartXScale(domain: window.start...window.end)
        .chartYScale(domain: 0.0...4.0)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0.5, 1.5, 2.5, 3.5]) { tick in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                AxisValueLabel {
                    if let stage = SleepTimeline.Stage.allCases.first(where: { $0.lane == tick.as(Double.self) }) {
                        Text(stage.rawValue).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                            .frame(minWidth: 44, alignment: .leading)
                    }
                }
            }
        }
        .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 2)) { AxisValueLabel(format: .dateTime.hour()) } }
        .inspectTime(inspection)
        .frame(height: plotHeight)
        .accessibilityIdentifier("sleep.timeline")
    }

    private func stageTrack(_ stage: SleepTimeline.Stage) -> some View {
        let spans = night.spans.filter { $0.stage == stage }
        let positions = spans.reduce(into: [TimeInterval(0)]) { offsets, span in
            offsets.append((offsets.last ?? 0) + span.interval.duration)
        }
        return GeometryReader { proxy in
            let scale = proxy.size.width / night.window.duration
            ZStack(alignment: .leading) {
                Canvas { context, size in
                    var path = Path()
                    for x in stride(from: CGFloat(0), through: size.width + size.height, by: 8) {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x - size.height, y: size.height))
                    }
                    context.stroke(path, with: .color(.secondary.opacity(0.25)), lineWidth: 3)
                }
                ForEach(spans.indices, id: \.self) { i in
                    let interval = spans[i].interval
                    let start = focus == nil ? positions[i] : interval.start.timeIntervalSince(night.window.start)
                    Rectangle()
                        .fill(focus == nil || focus == stage ? stage.color : Color.secondary.opacity(0.55))
                        .frame(width: interval.duration * scale)
                        .offset(x: start * scale)
                }
            }
            .background(.primary.opacity(0.04))
            .clipShape(.rect(cornerRadius: 4))
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }

    private func select(_ stage: SleepTimeline.Stage?) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.36)) {
            cursor = nil
            focus = focus == stage ? nil : stage
        }
    }

    private func stageButton(_ stage: SleepTimeline.Stage) -> some View {
        let duration = night.totals[stage] ?? 0
        let share = duration / night.window.duration
        let unknown = duration == 0 && night.missing > 0
        let active = focus == stage
        return Button { select(stage) } label: {
            VStack(spacing: 3) {
                HStack(spacing: 8) {
                    Image(systemName: active ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(active ? stage.color : Palette.secondaryText)
                        .accessibilityHidden(true)
                    Text(stage.rawValue).fontWeight(.semibold)
                    Text(unknown ? "—" : share.formatted(.percent.precision(.fractionLength(0))))
                        .font(.footnote.bold().monospacedDigit()).foregroundStyle(stage.color)
                    Spacer(minLength: 0)
                    Text(unknown ? "—" : NightWindow.displayTime(duration)).monospacedDigit().fontWeight(.semibold)
                }
                stageTrack(stage)
            }
            .padding(.vertical, 4).frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityHint(active ? "Show the whole night" : "Highlight this stage on the timeline")
        .disabled(duration == 0)
    }

    private func gap(from start: Date, to end: Date) -> some ChartContent {
        RectangleMark(xStart: .value("Start", start), xEnd: .value("End", end))
            .foregroundStyle(Palette.stress.opacity(0.16))
            .accessibilityLabel("Unclassified")
            .accessibilityValue("\(night.window.clockTime(start)) to \(night.window.clockTime(end))")
    }
}

private struct SleepContinuity: View {
    let night: SleepTimeline

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Continuity").font(.headline)
            if let sleep = night.asleep, let count = night.interruptions {
                LabeledContent("Sleep efficiency", value: (sleep / night.window.duration).formatted(.percent.precision(.fractionLength(1))))
                Text("\(NightWindow.displayTime(sleep)) asleep out of \(NightWindow.displayTime(night.window.duration)) in bed.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
                LabeledContent("Interruptions", value: String(count))
                Text("Each stretch of wakefulness between periods of sleep counts once.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
                if let rem = night.totals[.rem], let deep = night.totals[.deep], let total = night.restorative {
                    Divider()
                    LabeledContent("Restorative sleep", value: NightWindow.displayTime(total))
                    Text("\(NightWindow.displayTime(rem)) REM + \(NightWindow.displayTime(deep)) deep")
                        .foregroundStyle(Palette.sleep)
                }
            } else {
                Text("Gaps in your recording make it hard to tell how often you woke up or how much of the night you slept.")
                    .foregroundStyle(Palette.secondaryText)
            }
        }.font(.subheadline.monospacedDigit()).precisionPanel()
    }
}

/// Values supplied by the sleep analysis provider, independent of the diary and HR coverage.
struct SleepReport {
    struct Night: Identifiable {
        let id: Date
        let asleep: TimeInterval?
        let need: TimeInterval?
        let debt: TimeInterval?
    }
    struct Stress: Identifiable {
        let id: Date
        let value: Double?
    }
    var stages: SleepTimeline?
    var week: [Night] = []
    var stress: [Stress] = []
    var performance: Int?
    var consistency: Int?
    var other: DateInterval?

    #if DEBUG && targetEnvironment(simulator)
    @MainActor
    static func example(_ context: FeatureContext) -> Self {
        guard context.sample, let night = context.stages else { return Self() }
        let times = [425, 403, 470, 458, 382, 434, 445]
        let week = times.indices.compactMap { index -> Night? in
            guard let day = Calendar.current.date(byAdding: .day, value: index - 6, to: context.day) else { return nil }
            let gap = context.gaps && (index == 2 || index == 6)
            return Night(id: day, asleep: gap ? nil : Double(times[index] * 60),
                         need: Double([465,480,485,450,450,490,480][index] * 60),
                         debt: gap ? nil : Double([45,71,62,54,82,91,105][index] * 60))
        }
        let stress = (0..<32).map { index in
            Stress(id: night.window.start.addingTimeInterval(Double(index * 900)),
                   value: context.gaps && (14...17).contains(index) ? nil :
                        [0.55,0.48,0.39,0.46,0.28,0.35,0.32,0.48][index % 8] + (index == 14 ? 1.7 : 0))
        }
        return Self(stages: night, week: week, stress: stress, performance: context.gaps ? nil : 82,
                    consistency: context.calibration(now: .now).progress(.sleepConsistency).canShowResult ? 88 : nil,
                    other: DateInterval(start: night.window.end.addingTimeInterval(-1200), duration: 3600))
    }
    #endif
}

extension EnvironmentValues {
    @Entry var sleepPlan: Binding<BedtimePlan>?
}

struct SleepFeatures: View {
    @Environment(\.sleepPlan) private var plan
    let context: FeatureContext
    var report = SleepReport()

    var body: some View {
        #if DEBUG && targetEnvironment(simulator)
        let input = context.sample ? SleepReport.example(context) : report
        #else
        let input = report
        #endif
        VStack(alignment: .leading, spacing: 3) {
            Text("Night review").lifeCaption().foregroundStyle(Palette.sleep)
            FeatureRow(34, "Detected sleep", "bed.double.fill", "Check timing and adjust your night") {
                FeaturePage("Detected sleep", context: context) { SleepCorrection(context: context) }
            }
            FeatureRow(36, "Compare sessions", "rectangle.split.2x1", "Review overlapping records") {
                FeaturePage("Compare sessions", context: context) { SleepMerge(report: input) }
            }
            FeatureRow(38, "Sleep stages", "chart.bar.xaxis", "Continuity and restorative sleep") {
                SleepStagesPage(context: context, timeline: input.stages)
            }
            FeatureRow(43, "Performance factors", "moon.stars", "Duration, consistency, efficiency and stress") {
                FeaturePage("Performance factors", context: context) { PerformanceFactors(report: input) }
            }
            FeatureRow(41, "Sleep need & debt", "chart.bar", "Compare the last seven nights") {
                FeaturePage("Sleep need & debt", context: context) { SleepNeed(report: input) }
            }
            FeatureRow(42, "Overnight stress", "waveform.path.ecg", "Compare stress with sleep stages") {
                FeaturePage("Overnight stress", context: context) { NightStress(report: input) }
            }
            if let plan {
                Divider()
                Text("Next sleep plan").lifeCaption().foregroundStyle(Palette.sleep)
                FeatureRow(44, "Bedtime reminder", "bell.badge", "Choose when to start winding down") {
                    SleepAlertPage(context: context, plan: plan, kind: .bedtime)
                }
                FeatureRow(45, "Wake alarm", "alarm", "Preview wake modes and iPhone backup steps") {
                    SleepAlertPage(context: context, plan: plan, kind: .wake)
                }
            }
        }
    }
}

private struct SleepCorrection: View {
    let context: FeatureContext

    var body: some View {
        #if DEBUG && targetEnvironment(simulator)
        if let replay = context.calibration(now: .now).replay {
            if let night = replay.sleep {
                SleepReplayReview(night: night, eligible: replay.sleepEvidence == .available).id(night.window)
            } else {
                ContentUnavailableView("No detected night", systemImage: "moon",
                    description: Text(replay.sleepEvidence == .missingSignal ? "A gap breaks the overnight sample." : "No complete overnight sample by this date."))
            }
        } else {
            unavailable
        }
        #else
        unavailable
        #endif
    }

    private var unavailable: some View {
        ContentUnavailableView("No sleep to edit", systemImage: "moon", description: Text("Froop didn’t detect sleep for this night. You can log your times in Bedtimes & naps."))
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct SleepReplayReview: View {
    let night: SleepDetection
    let eligible: Bool
    @State private var start: Date?
    @State private var end: Date?
    @State private var review = false

    var body: some View {
        let window = night.window
        VStack(alignment: .leading, spacing: 12) {
            Label("Detected window", systemImage: "moon.fill").foregroundStyle(Palette.sleep)
            Text("\(window.clockTime(window.start)) – \(window.clockTime(window.end))")
                .font(.title2.weight(.semibold).monospacedDigit())
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Palette.sleep)
                    ForEach(night.awake, id: \.start) { span in
                        Rectangle().fill(Palette.stress)
                            .frame(width: proxy.size.width * span.duration / window.duration)
                            .offset(x: proxy.size.width * span.start.timeIntervalSince(window.start) / window.duration)
                    }
                }.clipShape(Capsule())
            }.frame(height: 10).accessibilityHidden(true)
            LabeledContent("Time asleep", value: NightWindow.displayTime(night.asleepSeconds))
            LabeledContent("Awake", value: NightWindow.displayTime(window.duration - night.asleepSeconds))
            ForEach(night.awake, id: \.start) { span in
                Label("\(window.clockTime(span.start)) – \(window.clockTime(span.end))", systemImage: "sun.horizon")
                    .foregroundStyle(Palette.stress).font(.subheadline).accessibilityLabel("Awake from \(window.clockTime(span.start)) to \(window.clockTime(span.end))")
            }
            Divider()
            Text(night.partialDay ? "Partial day · Only the recorded hours were analyzed." : "Full day · Noon to noon")
            Text(eligible ? "This sample estimates sleep and wake times only." : "Unverified sample · This night earns no calibration credit.").foregroundStyle(Palette.secondaryText)
        }.font(.subheadline).precisionPanel()
        let bed = start ?? window.start
        let rise = end ?? window.end
        DatePicker("Start", selection: Binding(get: { bed }, set: { start = $0; review = false }), in: window.start...window.end)
        DatePicker("End", selection: Binding(get: { rise }, set: { end = $0; review = false }), in: window.start...window.end)
        if bed < rise {
            Button("Review changes") { review = true }.buttonStyle(.bordered)
            if review {
                Text("Proposed window · \(NightWindow.displayTime(rise.timeIntervalSince(bed))). Changes need a new analysis. The original result and calibration stay unchanged.")
                    .font(.subheadline)
            }
        } else { Text("Choose an end after the start.").foregroundStyle(Palette.stress) }
    }
}
#endif

private struct SleepMerge: View {
    let report: SleepReport
    @State private var merge = false

    var body: some View {
        if let night = report.stages, let other = report.other, let shared = night.window.intersection(with: other),
           shared.duration > 0 {
            let full = DateInterval(start: min(night.window.start, other.start), end: max(night.window.end, other.end))
            Chart {
                BarMark(xStart: .value("From", night.window.start), xEnd: .value("To", night.window.end), y: .value("Source", "Original"))
                    .foregroundStyle(Palette.sleep).cornerRadius(4)
                BarMark(xStart: .value("From", other.start), xEnd: .value("To", other.end), y: .value("Source", "Second"))
                    .foregroundStyle(Palette.activity).cornerRadius(4)
                RectangleMark(xStart: .value("Overlap", shared.start), xEnd: .value("End", shared.end))
                    .foregroundStyle(Palette.stress.opacity(0.5))
            }.frame(height: 122).precisionPanel()
            LabeledContent("Overlap", value: NightWindow.displayTime(shared.duration))
            Toggle("Preview as one window", isOn: $merge)
            if merge {
                Text("\(full.clockTime(full.start)) – \(full.clockTime(full.end))").font(.title2.bold())
                Text("Combined window · \(NightWindow.displayTime(full.duration)). Shared minutes count once. This duration includes any gaps.")
                if night.missing > 0 {
                    Text("\(NightWindow.displayTime(night.missing)) unclassified in the original. Compare the signals before resolving gaps.").foregroundStyle(Palette.stress)
                }
            }
        } else {
            ContentUnavailableView("No overlapping nights", systemImage: "rectangle.on.rectangle",
                                   description: Text("When two recordings cover the same time, compare their sources and resolve overlaps here."))
        }
    }
}

private struct PerformanceFactors: View {
    let report: SleepReport

    var body: some View {
        HStack(spacing: 20) {
            if let value = report.performance, report.stages?.asleep != nil {
                ScoreRing(value: value, tint: Palette.sleep)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Sleep performance").font(.headline)
                Text(report.performance == nil ? "Waiting for a fully assessed night." : "Based on four overnight factors.")
                    .font(.subheadline).foregroundStyle(Palette.secondaryText)
            }
        }.precisionPanel()
        VStack(spacing: 16) {
            LabeledContent("Time asleep", value: report.stages?.asleep.map(NightWindow.displayTime) ?? "—")
            LabeledContent("Sleep need", value: report.week.last?.need.map(NightWindow.displayTime) ?? "—")
            Divider()
            LabeledContent("Consistency", value: report.consistency.map { "\($0)%" } ?? "—")
            if let night = report.stages, let asleep = night.asleep {
                LabeledContent("Efficiency", value: (asleep / night.window.duration).formatted(.percent.precision(.fractionLength(1))))
            } else { LabeledContent("Efficiency", value: "—") }
            LabeledContent("Stress coverage", value: report.stress.isEmpty ? "—" : "\(report.stress.compactMap(\.value).count) of \(report.stress.count) blocks")
        }.font(.subheadline.monospacedDigit()).precisionPanel()
    }
}

private struct SleepNeed: View {
    let report: SleepReport
    @State private var selection: Date?

    var body: some View {
        if let first = report.week.first, let last = report.week.last,
           let end = Calendar.current.dateInterval(of: .day, for: last.id)?.end, first.id < end {
            let domain = Calendar.current.startOfDay(for: first.id)...end
            let night = report.week.first { entry in selection.map { Calendar.current.isDate(entry.id, inSameDayAs: $0) } ?? false } ?? last
            VStack(alignment: .leading, spacing: 12) {
                Text(night.id, format: .dateTime.weekday(.wide).day().month()).font(.headline)
                LabeledContent("Asleep", value: night.asleep.map(NightWindow.displayTime) ?? "—").foregroundStyle(Palette.sleep)
                LabeledContent("Needed", value: night.need.map(NightWindow.displayTime) ?? "—").foregroundStyle(Palette.activity)
                Chart(report.week) { item in
                    if let value = item.asleep {
                        BarMark(x: .value("Night", item.id, unit: .day), y: .value("Hours", value / 3600), width: .ratio(0.56))
                            .foregroundStyle(Palette.sleep).cornerRadius(4)
                    }
                    if let need = item.need {
                        PointMark(x: .value("Night", item.id, unit: .day), y: .value("Needed", need / 3600))
                            .foregroundStyle(Palette.activity)
                    }
                }
                .chartXScale(domain: domain)
                .chartXSelection(value: $selection)
                .chartXAxis { AxisMarks(values: .stride(by: .day)) { AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
                .frame(height: 164)
            }.precisionPanel()
            VStack(alignment: .leading, spacing: 10) {
                LabeledContent("Sleep debt", value: night.debt.map(NightWindow.displayTime) ?? "—").font(.headline)
                Chart(report.week) { item in
                    if let debt = item.debt {
                        BarMark(x: .value("Night", item.id, unit: .day), y: .value("Minutes", debt / 60))
                            .foregroundStyle(Palette.stress).cornerRadius(3)
                    }
                }
                .chartXScale(domain: domain)
                .chartXSelection(value: $selection)
                .chartXAxis { AxisMarks(values: .stride(by: .day)) { AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
                .frame(height: 110)
                Text("Debt tracks unmet sleep need over time. Missing nights stay blank.").font(.footnote)
            }.precisionPanel()
        } else {
            ContentUnavailableView("No sleep comparison", systemImage: "chart.bar", description: Text("Sleep need depends on your baseline, recent activity, missed sleep and naps. A diary entry alone can’t establish it."))
        }
    }
}

private struct NightStress: View {
    let report: SleepReport
    var body: some View {
        if let night = report.stages, !report.stress.isEmpty {
            StagePlot(night: night).precisionPanel()
            VStack(alignment: .leading, spacing: 12) {
                Label("Overnight stress", systemImage: "waveform.path.ecg").font(.headline).foregroundStyle(Palette.stress)
                Chart(report.stress) { block in
                    if let value = block.value {
                        RectangleMark(xStart: .value("Start", block.id), xEnd: .value("End", block.id.addingTimeInterval(900)),
                                      yStart: .value("Low", 0), yEnd: .value("Level", value))
                            .foregroundStyle(Palette.stress).cornerRadius(2)
                    }
                }
                .chartXScale(domain: night.window.start...night.window.end).chartYScale(domain: 0...3)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, 1, 2, 3]) { tick in
                        AxisGridLine()
                        AxisValueLabel { Text("\(tick.as(Int.self) ?? 0)").frame(width: 42, alignment: .leading) }
                    }
                }
                .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 2)) { AxisValueLabel(format: .dateTime.hour()) } }
                .frame(height: 124)
                Text("\(report.stress.compactMap(\.value).count) of \(report.stress.count) quarter hours assessed. Unreliable beat timing leaves a gap.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            }.precisionPanel()
        } else {
            ContentUnavailableView("No overnight stress result", systemImage: "waveform.path.ecg", description: Text("To estimate overnight stress, Froop needs to know when you slept and how much time passed between heartbeats."))
        }
    }
}

struct SleepAlertPage: View {
    enum Kind { case bedtime, wake }
    let context: FeatureContext
    @Binding var plan: BedtimePlan
    let kind: Kind
    @Environment(\.timeZone) private var local
    @Environment(\.dynamicTypeSize) private var type

    private var target: Date { kind == .bedtime ? plan.reminder : plan.wake }
    private var tint: Color { kind == .bedtime ? Palette.sleep : Palette.stress }
    private var wakeLabel: String { plan.wakeMode == .exact ? "Wake at" : "Wake by" }

    var body: some View {
        FeaturePage(kind == .bedtime ? "Bedtime reminder" : "Wake alarm", context: context,
                    calibration: kind == .bedtime ? .sleepPlanner : .wakeAlarm) {
            let layout = type.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(spacing: 20))
            layout {
                AlarmClock(time: target, zone: plan.zone, tint: tint)
                VStack(alignment: .leading, spacing: 5) {
                    Label(kind == .bedtime ? "Wind down" : wakeLabel,
                          systemImage: kind == .bedtime ? "moon.stars.fill" : "sunrise.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(tint)
                    PrecisionValue(value: target.formatted(clock), unit: "", size: 38)
                    Text("\(target.formatted(date)) · \(plan.zone.abbreviation(for: target) ?? plan.zone.identifier)").font(.subheadline).foregroundStyle(Palette.secondaryText)
                }.accessibilityElement(children: .combine)
            }
            Text(kind == .bedtime ? "Preview only. Froop won’t send a notification."
                 : "Preview only. Your band won’t wake you.")
                .font(.subheadline.weight(.medium))
            VStack(alignment: .leading, spacing: 10) {
                if kind == .bedtime {
                    Picker("Before bedtime", selection: $plan.windDownMinutes) {
                        ForEach([15, 30, 45, 60], id: \.self) { minutes in Text("\(minutes) min").tag(minutes) }
                    }
                    .pickerStyle(.segmented)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("sleep.reminder.lead")
                    Text("Reminder · \(plan.windDownMinutes) min before bed")
                } else {
                    LabeledContent("Wake mode") {
                        Picker("Wake mode", selection: $plan.wakeMode) {
                            ForEach(BedtimePlan.WakeMode.allCases, id: \.self) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .labelsHidden().frame(minHeight: 44)
                        .accessibilityIdentifier("sleep.wake.mode")
                    }
                    if plan.wakeMode == .sleep {
                        Text("Share of sleep need").font(.subheadline)
                        Picker("Share of sleep need", selection: $plan.sleepGoalPercent) {
                            ForEach([70, 85, 100], id: \.self) { percent in Text("\(percent)%").tag(percent) }
                        }.pickerStyle(.segmented).frame(minHeight: 44)
                    }
                    if let start = plan.wakeWindowStart {
                        Text("Window opens · \(plan.time(start, in: plan.zone))")
                            .font(.subheadline.weight(.medium)).foregroundStyle(tint)
                        Text(plan.wakeMode == .sleep
                             ? "This mode aims to wake you when you reach your sleep goal or by your wake-up time."
                             : "This mode aims to wake you when you reach green recovery or by your wake-up time.")
                        Text("You can preview this mode, but Froop can’t set it on your band.").foregroundStyle(Palette.secondaryText)
                    }
                }
                Divider()
                DatePicker(wakeLabel, selection: $plan.wake, in: min(plan.wake, .now)...)
                    .environment(\.timeZone, plan.zone)
                LabeledContent("Bedtime", value: plan.time(plan.bedtime, in: plan.zone))
                Text("\(NightWindow.duration(Double(plan.minutes * 60))) in bed · Adjust your goal and time zone in Tonight’s plan.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
                if DateInterval(start: plan.reminder, end: plan.wake).spansClockChange(in: plan.zone) {
                    Text("The clocks change during this plan. Durations use elapsed time.").foregroundStyle(Palette.stress)
                }
            }.font(.subheadline).monospacedDigit().precisionPanel()
            if kind == .wake {
                PracticeCountdown(kind: .wake)
                Text("No sound or vibration.").font(.footnote).foregroundStyle(Palette.secondaryText)
            }
            TimelineView(.everyMinute) { clock in
                if target <= clock.date {
                    Label("This time has passed. Choose a later wake time.", systemImage: "clock.badge.exclamationmark")
                        .foregroundStyle(Palette.stress)
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        Label(kind == .bedtime ? "Set a reminder on iPhone" : "Set an iPhone backup",
                              systemImage: kind == .bedtime ? "list.bullet" : "alarm.fill")
                            .font(.headline)
                        Text(plan.time(target, in: local)).font(.headline.monospacedDigit()).foregroundStyle(tint)
                        Text(kind == .bedtime
                             ? "In Reminders, add “Wind down” for this date and time."
                             : "Clock uses the next occurrence of this time. Set it the evening before and check the date.")
                        if plan.zone != local {
                            Text("The time above uses this iPhone’s time zone. Check it again after travel.")
                                .foregroundStyle(Palette.secondaryText)
                        }
                    }
                }
            }.font(.subheadline)
        }
        .tint(Palette.sleep)
    }

    private var clock: Date.FormatStyle {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = plan.zone
        return style
    }

    private var date: Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.weekday().month().day()
        style.timeZone = plan.zone
        return style
    }
}

private struct AlarmClock: View {
    let time: Date
    let zone: TimeZone
    let tint: Color

    var body: some View {
        let parts = Calendar.current.dateComponents(in: zone, from: time)
        let minutes = Double(parts.minute ?? 0)
        let hours = Double((parts.hour ?? 0) % 12) + minutes / 60
        Canvas { context, size in
            let radius = size.width / 2
            context.translateBy(x: radius, y: radius)
            for tick in 0..<60 {
                let major = tick.isMultiple(of: 5)
                let mark = CGRect(x: major ? -1.5 : -0.5, y: 7 - radius, width: major ? 3 : 1, height: major ? 7 : 3)
                context.fill(Path(mark), with: .color(major ? tint : Palette.secondaryText))
                context.rotate(by: .degrees(6))
            }
            func hand(_ degrees: Double, _ length: CGFloat, _ width: CGFloat, _ color: Color) {
                var hand = context
                hand.rotate(by: .degrees(degrees))
                let arm = CGRect(x: -width / 2, y: -length, width: width, height: length + width / 2)
                hand.fill(Path(roundedRect: arm, cornerRadius: width / 2), with: .color(color))
            }
            hand(hours * 30, radius * 0.48, 6, .primary)
            hand(minutes * 6, radius * 0.72, 4, tint)
        }
        .frame(width: 118, height: 118)
        .background(Circle().fill(Palette.forest))
        .overlay(Circle().strokeBorder(tint, lineWidth: 3))
        .accessibilityHidden(true)
    }
}
