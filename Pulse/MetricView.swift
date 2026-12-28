import SwiftUI

enum DailyMetric: String, CaseIterable, Identifiable {
    case sleep = "Sleep", recovery = "Recovery", strain = "Strain"
    var id: String { rawValue }
    var tint: Color {
        switch self {
        case .sleep: Palette.sleep
        case .recovery: Palette.pulse
        case .strain: Palette.activity
        }
    }
    func source(compact: Bool) -> String { compact ? "compact.\(id)" : id }
    var milestone: Milestone {
        switch self {
        case .sleep: .sleep
        case .recovery: .recovery
        case .strain: .strain
        }
    }
    var notice: String {
        switch self {
        case .sleep: "Wear your band overnight to track heart rate. Froop needs to know when you slept to score your night."
        case .recovery: "Your recovery score depends on how you slept and how your heartbeat varied compared with a typical night."
        case .strain: "Your strain target depends on your recovery and recent activity."
        }
    }
    var trends: [String] {
        switch self {
        case .sleep: ["Sleep Performance", "Hours vs. Needed (Hours)", "Sleep Consistency", "Sleep Efficiency", "Sleep Stress"]
        case .recovery: ["Recovery", "Heart Rate Variability", "Resting Heart Rate", "Respiratory Rate"]
        case .strain: ["Strain"]
        }
    }
}

struct MetricDial: View {
    let metric: DailyMetric
    let summary: WindowCoverage.Summary?
    var scores: NightEstimate?
    var large = false
    var showsLabels = true
    var alignScores = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title2) private var scoreSize: CGFloat = 24
    @State private var revealed = false

    private var estimate: Double? { metric == .strain ? summary?.loadProfile?.recordedStrain : metric.percent(scores).map(Double.init) }
    private var symbol: String {
        switch metric {
        case .sleep: "moon.stars.fill"
        case .recovery: "heart.fill"
        case .strain: "bolt.fill"
        }
    }
    private var caption: String {
        if estimate != nil { return "Experimental" }
        if metric == .strain, let summary, summary.seconds >= 60 { return "Review load" }
        return "No score yet"
    }
    var body: some View {
        VStack(spacing: large ? 9 : 5) {
            if let estimate {
                dial(estimate)
                    .onAppear { revealed = true }
            } else {
                Image(systemName: symbol)
                    .font(large ? .largeTitle : .title2)
                    .foregroundStyle(metric.tint)
                    .frame(width: 50, height: 50)
                    .background(metric.tint.opacity(0.1), in: Circle())
                    .overlay(Circle().strokeBorder(metric.tint.opacity(0.28)))
                    .frame(maxWidth: alignScores ? 108 : 50)
                    .aspectRatio(1, contentMode: .fit)
            }
            if showsLabels && (!large || estimate == nil) {
                HStack(spacing: 4) {
                    if estimate != nil {
                        Image(systemName: symbol).font(.caption2).foregroundStyle(metric.tint)
                    }
                    Text(metric.rawValue).font(.subheadline.weight(.semibold))
                }
                if large || estimate == nil {
                    Text(caption).font(.caption).foregroundStyle(estimate == nil ? Palette.secondaryText : metric.tint)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func dial(_ score: Double) -> some View {
        let progress = min(1, max(0, score / (metric == .strain ? 21 : 100)))
        let stroke: CGFloat = large ? 13 : 7
        let label = metric == .strain ? score.formatted(.number.precision(.fractionLength(1))) : "\(Int(score))"
        let fraction = reduceMotion || revealed ? progress : 0
        return ZStack {
            Circle()
                .fill(RadialGradient(colors: [Palette.night.opacity(0.86), metric.tint.opacity(0.11)],
                                     center: .center, startRadius: 6, endRadius: large ? 114 : 52))
            Canvas { context, size in
                let radius = min(size.width, size.height) / 2
                let count = metric == .strain ? 21 : 50
                context.translateBy(x: size.width / 2, y: size.height / 2)
                for tick in 0..<count {
                    let major = tick.isMultiple(of: metric == .strain ? 7 : 5)
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: -radius + 1))
                    path.addLine(to: CGPoint(x: 0, y: -radius + (major ? 6 : 3.5)))
                    context.stroke(path, with: .color(metric.tint.opacity(major ? 0.92 : 0.5)), lineWidth: major ? 1.4 : 0.8)
                    context.rotate(by: .degrees(360 / Double(count)))
                }
            }.accessibilityHidden(true)
            ZStack {
                Circle().stroke(metric.tint.opacity(0.16), lineWidth: stroke)
                if progress > 0 {
                    Circle().trim(from: 0, to: fraction)
                        .stroke(AngularGradient(colors: [metric.tint.opacity(0.56), metric.tint, metric.tint],
                                                center: .center, startAngle: .zero, endAngle: .degrees(360 * progress)),
                                style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.55), value: fraction)
                }
            }.padding(8 + stroke / 2)
            VStack(spacing: 5) {
                if large {
                    Image(systemName: symbol).font(.title3).foregroundStyle(metric.tint).accessibilityHidden(true)
                }
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(label)
                        .font(.system(size: scoreSize * (large ? 2.4 : 1), weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(reduceMotion ? .identity : .numericText(value: score))
                        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: score)
                    if metric != .strain {
                        Text("%").font(large ? .headline : .footnote.weight(.semibold)).foregroundStyle(metric.tint)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.55).padding(.horizontal, large ? 21 : 16)
                if large {
                    Text(metric.rawValue).lifeCaption().foregroundStyle(metric.tint)
                        .lineLimit(1).minimumScaleFactor(0.65).padding(.horizontal, 24)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: large ? 228 : 108)
    }
}

struct MetricStrip: View {
    let space: Namespace.ID
    var night: WindowCoverage.Summary?
    var day: WindowCoverage.Summary?
    var scores: NightEstimate?
    var compact = false
    var obscured = false
    let select: (DailyMetric) -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let stacked = type.isAccessibilitySize && !compact
        let hasScores = scores?.sleep != nil || scores?.recovery != nil || day?.loadProfile?.recordedStrain != nil
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            ForEach(DailyMetric.allCases) { metric in
                let summary = metric == .strain ? day : night
                Button { select(metric) } label: {
                    if compact {
                        Text(metric.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(metric.tint)
                            .lineLimit(1).minimumScaleFactor(0.72).frame(maxWidth: .infinity, minHeight: 44)
                    } else {
                        MetricDial(metric: metric, summary: summary, scores: scores, alignScores: hasScores)
                            .contentShape(Rectangle())
                    }
                }
                .pulseSource(metric.source(compact: compact), in: space)
                .accessibilityLabel(metric.rawValue)
                .accessibilityValue(compact ? "" : value(metric, summary))
                .accessibilityIdentifier(obscured ? "obscured.\(metric.rawValue)" : "metric.\(metric.rawValue)")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, compact ? 12 : 0)
    }

    private func value(_ metric: DailyMetric, _ summary: WindowCoverage.Summary?) -> String {
        if let percent = metric.percent(scores) { return "Experimental estimate, \(percent) percent" }
        if metric == .strain, let score = summary?.loadProfile?.recordedStrain {
            return "Experimental strain for recorded time, \(score.formatted(.number.precision(.fractionLength(1)))) out of 21"
        }
        let time = metric == .recovery ? summary?.checkedIntervalSeconds : summary?.seconds
        guard let time, time > 0 else { return "Score unavailable" }
        return "\(NightWindow.duration(time)) of \(metric == .recovery ? "beat intervals" : "heart rate") recorded. Score unavailable"
    }
}

struct MetricView: View {
    let metric: DailyMetric
    let receiver: Receiver
    let navigate: (PulseTab) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @State private var night: Date?
    @State private var overnight = false
    @State private var milestone: Milestone?
    @State private var detail: Explanation?
    @State private var journal = false
    @State private var zones = false
    @State private var loadWindow: LoadReview.Day?
    @State private var revision = 0
    @State private var day: LoadReview.Day?
    @State private var scores: NightEstimate?
    @State private var breathing: BreathingNight?
    @State private var signal: WindowCoverage.Summary?
    @State private var strength: TimeInterval?
    @State private var failed = false
    @State private var date: Date

    init(metric: DailyMetric, receiver: Receiver, offset: Int, navigate: @escaping (PulseTab) -> Void) {
        self.metric = metric
        self.receiver = receiver
        self.navigate = navigate
        _date = State(initialValue: Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now)
    }

    private struct Explanation: Identifiable {
        let id: String
        let text: String
        let calibration: CalibrationTimeline.Feature?
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44)
                }
                .pulseGlass(in: Circle(), interactive: true)
                .accessibilityLabel("Back")
                Text(metric.rawValue).font(.title2.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.65).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { milestone = metric.milestone } label: {
                    Image(systemName: "info.circle").font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel("About this score")
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.horizontal, 20).padding(.vertical, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    scoreHeader
                    factors.precisionPanel(tint: metric.tint)
                    if metric == .sleep, let scores {
                        SleepTimingWeek(score: scores)
                            .padding(.top, PrecisionLayout.sectionGap)
                    } else if metric != .sleep, !receiver.relaying, !FeatureContext(day: date).sample {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Strain & Recovery").lifeCaption().accessibilityAddTraits(.isHeader)
                            ScoreWeekChart(day: date)
                        }
                        .precisionPanel(tint: metric.tint)
                        .padding(.top, PrecisionLayout.sectionGap)
                    }
                    readout
                    switch metric {
                    case .sleep: sleepReview
                    case .recovery:
                        NavigationLink {
                            RecoveryReview(context: FeatureContext(day: date), data: .init(), calendarFirst: true)
                                .toolbar(.visible, for: .navigationBar)
                        } label: {
                            Label("Recovery calendar", systemImage: "calendar")
                                .font(.headline).foregroundStyle(Palette.pulse).frame(minHeight: 52)
                        }
                        behavior
                    case .strain: load
                    }
                    weekly
                }
                .padding(.horizontal, 20).padding(.bottom, 28)
            }
            if metric == .strain { coach }
        }
        .buttonStyle(.plain)
        .background(Palette.night)
        .task(id: phase == .active ? [revision, receiver.strainMaximum ?? 0, receiver.archiveRevision, receiver.relaying ? 1 : 0] : nil) {
            scores = nil
            breathing = nil
            guard phase == .active else {
                signal = nil
                day = nil
                strength = nil
                return
            }
            repeat {
                if metric == .strain {
                    await readDay()
                } else {
                    let now = Date.now
                    let calendar = Calendar.current
                    let shift = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                                        to: calendar.startOfDay(for: date))
                    guard let offset = shift.day, let window = NightWindow(offset: offset, through: now) else {
                        signal = nil
                        failed = true
                        return
                    }
                    let database = receiver.recorder.database
                    guard !receiver.relaying, !FeatureContext(day: date).sample else {
                        signal = nil
                        failed = false
                        return
                    }
                    let result = try? await database.overnightCoverage(in: window.observed)
                    var reading = BreathingNight.phone(result)
                    if metric == .recovery, reading == nil {
                        reading = try? await database.bandBreathing(in: window.observed)
                    }
                    guard !Task.isCancelled else { return }
                    let experiment = await database.nightEstimate(window, summary: result)
                    guard !Task.isCancelled, phase == .active else { return }
                    breathing = reading
                    scores = experiment
                    signal = result
                    failed = result == nil
                    if window.observed.end == window.period.end { return }
                }
                guard !Task.isCancelled, Calendar.current.isDateInToday(date) else { return }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            } while !Task.isCancelled
        }
        .opacity(phase == .active ? 1 : 0)
        .accessibilityHidden(phase != .active)
        .privacySensitive()
        .sheet(item: $milestone) { CalibrationDetail(feature: $0.feature, day: date) }
        .sheet(item: $detail) { item in
            VStack(spacing: 0) {
                LifeHeader(title: item.id, close: { detail = nil })
                ScrollView {
                    Text(item.text).font(.body).frame(maxWidth: .infinity, alignment: .leading).padding(20)
                    if let feature = item.calibration {
                        CalibrationLink(feature: feature, day: date)
                    }
                }
            }
            .padding(.top, 12).background { LifeBackdrop() }
            .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $journal) { HabitExamples(date: date) }
        .sheet(isPresented: $overnight) {
            if phase == .active {
                OvernightView(receiver: receiver, offset: $night.dayOffset) {
                    overnight = false
                    leave(for: .band)
                }
                .privacySensitive()
            }
        }
        .sheet(isPresented: $zones, onDismiss: { revision += 1 }) { HeartZoneEditor(log: RunLog()) }
        .sheet(item: $loadWindow) { window in
            LoadReview(subject: .day(window), database: receiver.recorder.database)
        }
    }

    private func leave(for destination: PulseTab) {
        dismiss()
        navigate(destination)
    }

    private func readDay() async {
        guard !receiver.relaying, !FeatureContext(day: date).sample else {
            day = nil
            strength = nil
            failed = false
            return
        }
        guard metric == .strain, phase == .active,
              let interval = Calendar.current.dateInterval(of: .day, for: date), interval.start < Date.now else { return }
        let window = BandReceiptPeriod.observed(interval, through: .now)
        let log = RunLog()
        let activity = try? ActivityDay(date: date, records: log.read())
        let limits: HeartZones?
        var issue = activity == nil
        do { limits = try log.zones() } catch {
            limits = nil
            issue = true
        }
        let summary = try? await receiver.recorder.database.dailyCoverage(in: window, zones: limits, maximum: receiver.strainMaximum)
        guard !Task.isCancelled, phase == .active else { return }
        strength = activity?.strengthCoverage
        day = summary.map { LoadReview.Day(window: window, ongoing: window.end < interval.end, coverage: $0) }
        failed = issue || summary == nil
    }

    private var scoreHeader: some View {
        let summary = metric == .strain ? day?.coverage : signal
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                              : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: 14))
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                Text("Experimental").lifeCaption()
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(date, format: .dateTime.month().day().year()).font(.caption)
            }
            .foregroundStyle(Palette.secondaryText)
            MetricDial(metric: metric, summary: summary, scores: scores, large: true)
            Group {
                if metric != .strain {
                    nightExplanation
                } else if let profile = summary?.loadProfile, profile.recordedStrain != nil {
                    let hard = profile.secondsByWeight.suffix(2).reduce(0, +)
                    Text("Of \(duration(profile.secondsByWeight.reduce(0, +))) recorded, \(duration(hard)) was at or above 80% of your maximum heart rate. Strain uses a 0–21 scale.")
                } else {
                    Text("To see strain, record your heart rate for at least a minute and set your maximum heart rate.")
                }
            }
            .font(.subheadline).foregroundStyle(Palette.secondaryText)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
        }
        .padding(.vertical, 16)
    }

    private var readout: some View {
        let summary = metric == .strain ? day?.coverage : signal
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                              : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: 14))
        return VStack(alignment: .leading, spacing: 12) {
            if metric == .recovery, scores?.current.fromBand == true {
                Text("From saved band history · Overnight pulse and beat timing")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            } else if let summary, summary.seconds > 0 {
                layout {
                    VStack(alignment: .leading, spacing: 4) {
                        PrecisionValue(value: NightWindow.displayTime(summary.seconds), unit: "", size: 38)
                        Text("Heart rate recorded").font(.caption).foregroundStyle(Palette.secondaryText)
                        if metric == .strain, summary.storedSeconds > 0 {
                            Text("Includes \(NightWindow.displayTime(summary.storedSeconds)) from band history")
                                .font(.caption).foregroundStyle(Palette.secondaryText)
                        }
                    }
                    if let average = summary.average {
                        if !type.isAccessibilitySize { Spacer(minLength: 0) }
                        VStack(alignment: .leading, spacing: 4) {
                            PrecisionValue(value: Int(average.rounded()).formatted(), unit: "bpm", size: 24)
                            Text("Average heart rate").font(.caption).foregroundStyle(Palette.secondaryText)
                        }
                    }
                }
                if metric == .recovery, let fields = summary.checkedIntervalSeconds {
                    intervalCoverage(summary, fields: fields)
                } else if summary.partial {
                    Text("Heart rate readings are missing for \(NightWindow.displayTime(summary.missing)).")
                        .font(.subheadline).foregroundStyle(Palette.secondaryText)
                }
            } else if metric == .sleep, scores?.current.asleep != nil {
                Text("From your band’s saved history").font(.caption)
            } else if failed && metric != .strain {
                Button("Couldn’t read recordings. Try again") { revision += 1 }
                    .foregroundStyle(metric.tint).frame(minHeight: 44)
            } else if summary == nil && !failed && !receiver.relaying && !FeatureContext(day: date).sample {
                ProgressView("Checking recordings…")
            } else if !failed {
                Text("No continuous readings").font(.title3.weight(.semibold))
            }
            if metric == .strain { Text(metric.notice).font(.subheadline).foregroundStyle(Palette.secondaryText) }
            if metric != .strain {
                Button("Bedtimes and heart rate", systemImage: "moon.stars") {
                    night = date
                    overnight = true
                }
                    .font(.subheadline.bold()).foregroundStyle(Palette.sleep).frame(minHeight: 44)
            }
        }
        .precisionPanel(tint: metric.tint)
        .padding(.vertical, 12)
    }

    private func intervalCoverage(_ summary: WindowCoverage.Summary, fields: TimeInterval) -> some View {
        let duration = summary.seconds + summary.missing
        return Button {
            explain("Time between beats", "The second bar counts time between readings that both included beat intervals. A gap or an identical set of intervals starts a new stretch. We also check how long your band confirmed skin contact during these readings. This still can’t tell us whether every beat was captured.")
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Overnight recording").lifeCaption()
                    Spacer()
                    Image(systemName: "info.circle").foregroundStyle(Palette.secondaryText)
                }
                coverageRow("Heart rate", seconds: summary.seconds, total: duration, tint: Palette.heart)
                coverageRow("With beat timing", seconds: fields, total: duration, tint: Palette.sleep)
                if let ms = summary.experimentalRMSSD {
                    LabeledContent("Experimental HRV", value: "\(Int(ms.rounded())) ms")
                    Text("From \(summary.rmssdBlocks) screened one-minute blocks. These may include time awake.")
                        .font(.footnote).foregroundStyle(Palette.secondaryText)
                } else {
                    BeatStretchNote(summary: summary)
                    Text("These bars cover \(NightWindow.displayTime(duration)). More reliable beat timing is needed for HRV.")
                        .font(.footnote).foregroundStyle(Palette.secondaryText)
                }
            }
            .multilineTextAlignment(.leading)
            .precisionPanel(tint: Palette.pulse)
        }
        .accessibilityIdentifier("recovery.coverage")
    }

    private func coverageRow(_ label: String, seconds: TimeInterval, total: TimeInterval, tint: Color) -> some View {
        VStack(spacing: 5) {
            LabeledContent(label) {
                Text(NightWindow.displayTime(seconds)).fontWeight(.semibold).foregroundStyle(tint)
            }
            .font(.subheadline.monospacedDigit())
            ProgressView(value: seconds, total: total).tint(tint).accessibilityHidden(true)
        }
    }

    @ViewBuilder private var nightExplanation: some View {
        if metric == .sleep {
            if let scores, scores.sleep != nil, let asleep = scores.current.asleep, let span = scores.current.span {
                if span - asleep >= 60 {
                    Text("You spent \(duration(span - asleep)) awake during your sleep period. Your score reflects both sleep duration and how much of that period you slept.")
                } else {
                    Text("Your band marked nearly the full sleep period as asleep. Your score also reflects how long you slept.")
                }
            } else if let scores, scores.current.continuity != nil {
                Text("Your band flagged \(duration(scores.current.asleep)) of sleep. We have \(scores.sleepNights) of 3 earlier nights for comparison.")
            } else {
                Text("Sleep needs a saved stretch with a clear start and end between 10 PM and 8 AM. Heart rate alone can’t tell us when you slept.")
            }
        } else if let scores, scores.recovery != nil, let low = scores.current.lowBPM,
                  let usualLow = scores.usualBPM, let hrv = scores.current.variability, let usualHRV = scores.usualVariability {
            let pulseChange = Int(low.rounded()) - Int(usualLow.rounded())
            let hrvChange = Int(hrv.rounded()) - Int(usualHRV.rounded())
            Text("Compared with \(scores.pulseNights) earlier nights in the past week, your overnight low was \(difference(pulseChange, unit: "bpm")) and your HRV was \(difference(hrvChange, unit: "ms")).")
        } else if let scores, scores.current.hasPulse {
            Text("We have \(scores.pulseNights) of 3 earlier nights from the same source. Keep recording overnight.")
        } else {
            Text("For a recovery estimate, record at least two hours of heart rate with five clear minutes of beat timing. The overnight window closes at 8 AM.")
        }
    }

    private func difference(_ change: Int, unit: String) -> String {
        change == 0 ? "unchanged" : "\(abs(change)) \(unit) \(change > 0 ? "higher" : "lower")"
    }

    private var factors: some View {
        VStack(spacing: 0) {
            Text(metric == .strain ? "Activity breakdown" : metric == .sleep ? "Sleep performance" : "Overnight signals")
                .lifeCaption().frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14).accessibilityAddTraits(.isHeader)
            switch metric {
            case .sleep:
                factor("Estimated sleep", "moon.fill", duration(scores?.current.asleep),
                       comparison: scores?.usualSleep.map { "Usual \(duration($0))" }) { explain("Estimated sleep", "We count time your band marked as sleep between two waking periods. This experimental reading cannot identify stages.", calibration: .sleepDetection) }
                Divider()
                if let scores, scores.sleep != nil, let asleep = scores.current.asleep, let reference = scores.durationReference {
                    Button(action: explainReference) {
                        SleepDurationComparison(asleep: asleep, reference: reference)
                            .padding(.vertical, 14).contentShape(Rectangle())
                    }
                    .multilineTextAlignment(.leading)
                    .accessibilityHint("How Froop sets your sleep reference")
                } else {
                    factor("Sleep reference", "moon.zzz", duration(scores?.durationReference), action: explainReference)
                }
                Divider()
                factor("Sleep timing variation", "moon.stars", scores?.midpointDeviationMinutes.map { "\($0) min" } ?? "--") {
                    explain("Sleep timing variation", "We compare the halfway point between falling asleep and waking up across this night and at least three earlier nights in the past week. A smaller spread means more consistent timing.", calibration: .sleepConsistency)
                }
                Divider()
                factor("Sleep continuity", "bed.double", scores?.current.continuity.map { "\(Int(($0 * 100).rounded()))%" } ?? "--") { explain("Sleep continuity", "The share of your detected sleep period marked asleep. This does not measure total time in bed.", calibration: .sleepDetection) }
                Divider()
                factor("High sleep stress", "gauge.with.dots.needle.33percent") { explainSleep("Sleep Stress") }
            case .recovery:
                factor("Experimental HRV", "waveform.path.ecg", (scores?.current.variability ?? signal?.experimentalRMSSD).map { "\(Int($0.rounded())) ms" } ?? "--", color: Palette.action,
                       comparison: scores?.recovery == nil ? nil : scores?.usualVariability.map { "Usual \(Int($0.rounded())) ms" }) {
                    explain("Heart Rate Variability", "Froop estimates RMSSD from clear minutes of beat timing. Saved band intervals are read as milliseconds and live intervals as 1,024 ticks per second. Each comparison uses one source and may include awake time.", calibration: .hrv)
                }
                Divider()
                factor("Overnight low", "heart.fill", (scores?.current.lowBPM ?? signal?.lowest?.average).map { "\(Int($0.rounded())) bpm" } ?? "--", color: Palette.heart,
                       comparison: scores?.recovery == nil ? nil : scores?.usualBPM.map { "Usual \(Int($0.rounded())) bpm" }) {
                    explain("Resting Heart Rate", "This is the lowest 15-minute average. Froop needs to know when you were asleep. Your lowest heart rate of the night can happen while you’re awake.", calibration: .restingHeartRate)
                }
                Divider()
                factor("Breathing estimate", "lungs.fill", breathing.map { "\($0.rate.formatted(.number.precision(.fractionLength(1)))) br/min" } ?? "--", color: Palette.activity) {
                    explain("Respiratory Rate", breathing.map { $0.source + " · " + $0.explanation }
                            ?? "We need at least three agreeing minutes of overnight beat timing.", calibration: .respiratoryRate)
                }
                Divider()
                factor("Sleep estimate", "moon.fill", scores?.sleep.map { "\($0)%" } ?? "--", color: Palette.sleep) { milestone = .sleep }
            case .strain:
                factor("Heart rate zones 1–3", "heart.text.square", duration(day?.coverage.zoneGroups?.lower)) { zones = true }
                Divider()
                factor("Heart rate zones 4–5", "heart", duration(day?.coverage.zoneGroups?.upper)) { zones = true }
                Divider()
                factor("Strength activity", "dumbbell", duration(strength)) { leave(for: .activity) }
                Divider()
                BandStepLink(day: date)
            }
        }
    }

    private func factor(_ label: String, _ icon: String, _ value: String = "--", color: Color? = nil, comparison: String? = nil,
                        action: @escaping () -> Void) -> some View {
        let stacked = type.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
        return Button(action: action) {
            HStack(spacing: 10) {
                if !stacked {
                    Image(systemName: icon).foregroundStyle(color ?? metric.tint).frame(width: 22)
                }
                layout {
                    Text(label).font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if value != "--" {
                        VStack(alignment: stacked ? .leading : .trailing, spacing: 2) {
                            PrecisionValue(value: value, unit: "", size: 18)
                            if let comparison {
                                Text(comparison).font(.caption.monospacedDigit()).foregroundStyle(Palette.secondaryText)
                            }
                        }
                    } else { Text("Unavailable").font(.caption).foregroundStyle(Palette.secondaryText) }
                }
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Palette.secondaryText)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 10).frame(minHeight: 52).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityValue(value == "--" ? "Unavailable" : [value, comparison].compactMap { $0 }.joined(separator: ", "))
    }

    private func duration(_ seconds: TimeInterval?) -> String {
        guard let seconds else { return "--" }
        return NightWindow.duration(seconds)
    }

    private func explain(_ title: String, _ message: String, calibration: CalibrationTimeline.Feature? = nil) {
        detail = Explanation(id: title, text: message, calibration: calibration)
    }

    private func explainReference() {
        explain("Sleep reference", "We use the median of at least three nights from the past week, with a seven-hour minimum for adults. This is a comparison, not a personalized sleep prescription.", calibration: .sleepNeed)
    }

    private func explainSleep(_ title: String) {
        let (description, feature): (String, CalibrationTimeline.Feature) = switch title {
        case "Hours of Sleep": ("This counts only the time you spent asleep.", .sleepDetection)
        case "Hours vs. Needed": ("This compares time asleep with your estimated sleep need.", .sleepNeed)
        case "Sleep Consistency": ("Consistency compares your sleep and wake times across nights.", .sleepConsistency)
        case "Sleep Efficiency": ("Efficiency is the share of your time in bed spent asleep.", .sleepEfficiency)
        default: ("Sleep stress tracks periods of elevated stress during sleep.", .sleepStress)
        }
        explain(title, description + " This comparison needs sleep times from your band. Your diary entries stay separate.",
                calibration: feature)
    }

    private var sleepReview: some View {
        Text("Only stretches with a clear start and end count. Your diary entries are kept separate.")
            .font(.footnote).foregroundStyle(Palette.secondaryText).padding(.vertical, 12)
    }

    private var behavior: some View {
        Button { journal = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "book.closed").foregroundStyle(Palette.pulse)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Explore habits").font(.headline)
                    Text("Log your habits in the Journal to compare them with your recovery scores.")
                        .font(.subheadline).foregroundStyle(Palette.secondaryText)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Palette.secondaryText)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 14)
        }
    }

    private var load: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Your saved limits define each heart rate zone. Recorded strength training counts toward the day you started the workout.")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
            if failed {
                Button("Some records couldn’t be read. Try again") { revision += 1 }
            }
            if let day, day.coverage.seconds > 0 {
                if let zones = day.coverage.zones, let times = day.coverage.zoneTimes,
                   let groups = day.coverage.zoneGroups, groups.upper + groups.lower > 0 {
                    DisclosureGroup("Time in each zone") {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Percentages cover only the time recorded with these limits.").font(.footnote)
                            ZoneDurations(zones: zones, times: times, total: groups.upper + groups.lower)
                        }.foregroundStyle(.primary).padding(.vertical, 12)
                    }
                }
                Text("Includes readings through \(day.window.end.workoutTime(showDate: false))")
                    .font(.caption).foregroundStyle(Palette.secondaryText)
            }
            NavigationLink {
                FeaturePage("Strain target", context: FeatureContext(day: date), calibration: .strainTarget) { TargetReview(target: nil) }
                    .toolbar(.visible, for: .navigationBar)
            } label: {
                Label("Strain target", systemImage: "scope").frame(minHeight: 44)
            }.accessibilityIdentifier("strain.target")
            Button("View activities", systemImage: "figure.run") { leave(for: .activity) }
                .frame(minHeight: 44)
        }
        .foregroundStyle(Palette.activity).padding(.vertical, 12)
    }

    private var coach: some View {
        let canReview = (day?.coverage.seconds ?? 0) >= 60
        return Button {
            if canReview { loadWindow = day } else { zones = true }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: canReview ? "heart.text.square" : "slider.horizontal.3").foregroundStyle(Palette.activity)
                Text(canReview ? (day?.coverage.loadProfile?.recordedStrain == nil ? "Calculate recorded strain" : "Review strain calculation") : "Set heart rate zones")
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.up").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 48)
            .precisionSurface(tint: Palette.activity)
        }
        .padding(.horizontal, 20).padding(.vertical, 5)
    }

    private var weekly: some View {
        let start = Calendar.current.date(byAdding: .day, value: -6, to: date) ?? date
        let range = start.formatted(.dateTime.month().day()) + " – " + date.formatted(.dateTime.month().day())
        return VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text("Weekly trends").lifeCaption().accessibilityAddTraits(.isHeader)
            Text(range).font(.subheadline).foregroundStyle(Palette.secondaryText)
            if !receiver.relaying, !FeatureContext(day: date).sample {
                WeekHeartRanges(database: receiver.recorder.database, ending: date, overnight: metric != .strain)
                    .id(receiver.recorder.recoveryRevision)
            }
            if let percent = metric.percent(scores) {
                Text("Selected night · \(percent)% estimated").font(.subheadline).foregroundStyle(metric.tint)
            } else if metric == .strain, let strain = day?.coverage.loadProfile?.recordedStrain {
                Text("Recorded strain · \(strain.formatted(.number.precision(.fractionLength(1))))").font(.subheadline).foregroundStyle(metric.tint)
            }
            ForEach(metric.trends, id: \.self) { label in
                Button {
                    explain(label, "\(range)\n\n" + metric.milestone.explanation)
                } label: {
                    HStack {
                        Text(label).font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "info.circle").foregroundStyle(Palette.secondaryText)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("About weekly \(label)")
            }
        }
        .padding(.top, 12)
    }
}

private struct HabitExamples: View {
    let date: Date
    @Environment(\.dismiss) private var dismiss
    @State private var logging = false

    var body: some View {
        VStack(spacing: 0) {
            LifeHeader(title: "Habits and recovery", close: { dismiss() })
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Habits to explore").font(.title2.bold())
                    Text("Log whether you did each habit. You’ll need recovery scores for days with and without it to compare them.")
                        .foregroundStyle(.secondary)
                    ForEach(BehaviorJournal().questions) { question in
                        Label(question.prompt, systemImage: "circle.dashed")
                    }
                    Button("Open Journal", systemImage: "book.closed") { logging = true }
                        .buttonStyle(.bordered).frame(minHeight: 44)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
        }
        .padding(.top, 10).background { LifeBackdrop() }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .sheet(isPresented: $logging) { BehaviorJournalView(log: RunLog(), initialDate: date) }
    }
}

private struct WeekHeartRanges: View {
    let database: LiveDatabase
    let ending: Date
    let overnight: Bool
    @Environment(\.scenePhase) private var phase
    @State private var trend: RateTrend?
    @State private var compareBeats = false
    @State private var cutoff = Date.distantPast
    @State private var failed = false
    @State private var retry = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let trend, !trend.days.isEmpty {
                Text(overnight ? "Overnight heart rate" : "Daily heart rate").font(.headline)
                Text(overnight
                     ? "Each date shows the range from 10 PM the night before to 8 AM that morning. This includes time awake."
                     : "Each bar shows your lowest and highest saved readings that day.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
                RateChart(windows: trend.days, period: trend.period, through: cutoff,
                          daily: true, initialDay: Calendar.current.startOfDay(for: ending), overnight: overnight)
                Text("Readings on \(trend.days.count) of 7 \(overnight ? "nights" : "days"). Gaps mean no readings were saved.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
                if overnight {
                    DisclosureGroup("Compare beat timing", isExpanded: $compareBeats) {
                        if compareBeats {
                            WeeklyBeatTiming(database: database, ending: ending)
                                .padding(.vertical, 10)
                        }
                    }
                    .accessibilityIdentifier("weekly.beatTiming")
                }
            } else if failed {
                Button("Couldn’t load heart rate. Try again") { retry.toggle() }.frame(minHeight: 44)
            } else if trend == nil {
                ProgressView("Checking the week…")
            } else {
                Text(overnight ? "No overnight readings saved this week." : "No heart rate saved this week.")
                    .font(.subheadline).foregroundStyle(Palette.secondaryText)
            }
        }
        .task(id: phase == .active ? retry : nil) {
            guard phase == .active else { trend = nil; return }
            let calendar = Calendar.current
            guard let period = RateTrend.Span.week.interval(through: ending, calendar: calendar) else { failed = true; return }
            failed = false
            let start = calendar.startOfDay(for: ending)
            let previous = DateInterval(start: period.start, end: start)
            let selected = DateInterval(start: start, end: period.end)
            let stop = overnight ? RateWindow.overnight(endingOn: ending, calendar: calendar)?.end : period.end
            do {
                let prior = try await RateTrend.read(from: database, period: previous, through: .now, overnight: overnight)
                repeat {
                    let now = Date.now
                    let last = try await RateTrend.read(from: database, period: selected, through: now, overnight: overnight)
                    try Task.checkCancellation()
                    let finished = now >= (stop ?? period.end)
                    cutoff = finished ? period.end : now
                    trend = RateTrend(period: period, days: prior.days + last.days, dayCount: 7, quarters: [])
                    if finished { return }
                    try await Task.sleep(for: .seconds(60))
                } while !Task.isCancelled
            } catch {
                guard !Task.isCancelled else { return }
                trend = nil
                failed = true
            }
        }
    }
}

private struct WeeklyBeatTiming: View {
    let database: LiveDatabase
    let ending: Date
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @State private var confirmedOnly = false
    @State private var nights: [NightRecording] = []
    @State private var selection: Date?
    @State private var failed = false
    @State private var retry = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if failed {
                Button("Couldn’t read the week. Try again") { retry.toggle() }.frame(minHeight: 44)
            } else if let selected = nights.first(where: { $0.id == selection }) ?? nights.last {
                Toggle("Longest stretch with skin contact", isOn: $confirmedOnly)
                    .font(.subheadline.weight(.medium)).tint(Palette.action)
                Text(confirmedOnly
                     ? "The bright bar shows the longest stretch of changing beat intervals with confirmed skin contact. A dash means we couldn’t verify a stretch."
                     : "Each bar shows how long your MG recorded heart rate. The brighter part shows time with beat intervals.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
                let scale = nights.compactMap { $0.signal?.seconds }.max() ?? 0
                ForEach(nights) { night in
                    row(night, selected: selected.id == night.id, scale: max(1, scale))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(selected.id, format: .dateTime.weekday(.wide).month().day()).font(.headline)
                    if let signal = selected.signal, signal.seconds > 0 {
                        LabeledContent("Heart rate", value: NightWindow.duration(signal.seconds))
                        LabeledContent("With beat intervals", value: signal.checkedIntervalSeconds.map(NightWindow.duration) ?? "Unavailable")
                        BeatStretchNote(summary: signal)
                        if let gap = signal.longestGap {
                            LabeledContent("Longest gap", value: NightWindow.duration(gap.duration))
                            Text("\(gap.start.formatted(date: .omitted, time: .standard)) – \(gap.end.formatted(date: .omitted, time: .standard))")
                                .font(.footnote).foregroundStyle(Palette.secondaryText)
                        }
                    } else {
                        Text(selected.signal == nil ? "Recording unavailable" : "No continuous heart rate readings")
                    }
                }
                .font(.subheadline).monospacedDigit().precisionPanel()
                Text("A break or repeated beat intervals can shorten a stretch. Recording time alone can’t tell us your HRV.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            } else {
                ProgressView("Checking beat timing…")
            }
        }
        .task(id: phase == .active ? retry : nil) {
            // A recording may have been deleted while another tab was visible.
            nights = []
            guard phase == .active else { return }
            failed = false
            do {
                repeat {
                    let result = try await NightRecording.week(ending: ending, through: .now, database: database, previous: nights)
                    try Task.checkCancellation()
                    nights = result
                    guard let end = RateWindow.overnight(endingOn: ending)?.end,
                          let last = result.last, last.observed.end < end else { return }
                    try await Task.sleep(for: .seconds(60))
                } while !Task.isCancelled
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
    }

    private func row(_ night: NightRecording, selected: Bool, scale: TimeInterval) -> some View {
        let signal = night.signal
        let fields = confirmedOnly ? signal?.longestBeatStretch?.duration : signal?.checkedIntervalSeconds
        let amount = fields.map(NightWindow.displayTime) ?? "—"
        let label = confirmedOnly ? "longest stretch with skin contact" : "beat intervals"
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                              : AnyLayout(HStackLayout(spacing: 10))
        return Button { selection = night.id } label: {
            layout {
                Text(night.id, format: .dateTime.weekday(.abbreviated).day()).fontWeight(.medium)
                    .frame(width: type.isAccessibilitySize ? nil : 68, alignment: .leading)
                if let signal, signal.seconds > 0 {
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.sleep.opacity(0.45))
                                .frame(width: geometry.size.width * signal.seconds / scale)
                            if let fields {
                                Capsule().fill(Palette.action)
                                    .frame(width: geometry.size.width * fields / scale)
                            }
                        }
                    }.frame(height: 10)
                } else if !type.isAccessibilitySize { Spacer() }
                Text(amount).monospacedDigit().frame(width: type.isAccessibilitySize ? nil : 68, alignment: .trailing)
            }
            .font(.subheadline).foregroundStyle(.primary)
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(selected ? Palette.upper : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(night.id.formatted(date: .complete, time: .omitted))
        .accessibilityValue(signal.map { "Heart rate \(NightWindow.duration($0.seconds)), \(label) \(fields.map(NightWindow.duration) ?? "unavailable")" } ?? "Recording unavailable")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension LiveDatabase {
    private func nightInputs(_ period: DateInterval, phone: WindowCoverage.Summary?,
                             sleep: StoredSleep?, includeBand: Bool) throws -> (phone: NightEstimate.Input, band: NightEstimate.Input) {
        var live = NightEstimate.Input(period: period, asleep: sleep?.asleep, span: sleep?.inBed.duration,
                                       onset: sleep?.inBed.start)
        var band = live
        band.fromBand = true
        if let phone, !phone.overlap, phone.completeQuarters >= 8, phone.rmssdBlocks >= 5 {
            live.lowBPM = phone.lowest?.average
            live.variability = phone.experimentalRMSSD
        }
        if includeBand, let saved = try storedRecovery(in: period) {
            band.lowBPM = saved.lowBPM
            band.variability = saved.variability
        }
        return (live, band)
    }

    func nightEstimate(_ night: NightWindow, summary: WindowCoverage.Summary?, sleepOnly: Bool = false) async -> NightEstimate? {
        guard night.observed == night.period, !Task.isCancelled else { return nil }
        guard let current = try? nightInputs(night.period, phone: summary, sleep: storedSleep(in: night.period),
                                  includeBand: !sleepOnly) else { return nil }
        var phonePrior = [NightEstimate.Input](), bandPrior = [NightEstimate.Input]()
        let useSleep = current.phone.continuity != nil
        if useSleep || current.phone.hasPulse || current.band.hasPulse {
            for days in 1...7 {
                await Task.yield()
                guard !Task.isCancelled, let morning = Calendar.current.date(byAdding: .day, value: -days, to: night.period.end),
                      let period = RateWindow.overnight(endingOn: morning) else { return nil }
                guard let prior = try? nightInputs(period, phone: current.phone.hasPulse ? overnightCoverage(in: period) : nil,
                                        sleep: useSleep ? storedSleep(in: period) : nil,
                                        includeBand: current.band.hasPulse) else { return nil }
                phonePrior.append(prior.phone)
                bandPrior.append(prior.band)
            }
        }
        return .preferred(phone: .init(current: current.phone, history: phonePrior),
                          band: .init(current: current.band, history: bandPrior))
    }

    // Read each wake date once for the visible days and their seven-day baselines.
    func recoveryHistory(endingOn day: Date, days: Int, through now: Date, forCalibration: Bool = false) async throws -> [Date: NightEstimate] {
        guard (1...28).contains(days) else { return [:] }
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: day)
        var result = [Date: NightEstimate]()
        var phone = [NightEstimate.Input](), band = [NightEstimate.Input]()
        for offset in (-days - 6)...0 {
            await Task.yield()
            try Task.checkCancellation()
            guard let date = calendar.date(byAdding: .day, value: offset, to: end),
                  let period = RateWindow.overnight(endingOn: date) else { continue }
            let closed = BandReceiptPeriod.observed(period, through: now) == period
            guard closed || (forCalibration && offset == 0) else { continue }
            let inputs = try nightInputs(period, phone: closed ? overnightCoverage(in: period) : nil,
                                         sleep: forCalibration && closed ? storedSleep(in: period) : nil, includeBand: closed)
            if offset > -days {
                result[date] = .preferred(phone: .init(current: inputs.phone, history: phone, calendar: calendar),
                                          band: .init(current: inputs.band, history: band, calendar: calendar))
            }
            phone.append(inputs.phone)
            band.append(inputs.band)
        }
        return result
    }
}

private extension DailyMetric {
    func percent(_ night: NightEstimate?) -> Int? {
        switch self {
        case .sleep: night?.sleep
        case .recovery: night?.recovery
        case .strain: nil
        }
    }
}
