import SwiftUI
import Charts

struct HealthOverview: View {
    enum Page: Hashable {
        case monitor(Int), healthspan, trends, bandTrends
        case heartRate(Int), recovery(Int), stress(Int)
        case vital(Vital, Int), group(HealthGroup)
    }
    let receiver: Receiver
    @Binding var tab: PulseTab
    @Binding var path: [Page]
    @State private var learn: Milestone?
    @State private var monitorNight: Date?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var cards

    private var active: Bool { tab == .health && phase == .active }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if !receiver.relaying, !FeatureContext(day: .now).sample {
                        RecordedWeek(database: receiver.recorder.database, visible: active && path.isEmpty)
                            .id(receiver.archiveRevision)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Button { tab = .live } label: {
                            LivePulse(receiver: receiver, visible: active && path.isEmpty)
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                        }
                        .accessibilityHint("Open Live")
                        Divider()
                        NavigationLink(value: Page.monitor(0)) {
                            HStack(spacing: 13) {
                                Image(systemName: "moon.stars.fill").foregroundStyle(Palette.sleep)
                                    .frame(width: 24).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Health Monitor").font(.headline)
                                    Text(FeatureContext(day: .now).sample ? "Review sample ranges" : "Review overnight vitals")
                                        .font(.subheadline).foregroundStyle(Palette.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 13).contentShape(Rectangle())
                            .pulseSource(Page.monitor(0), in: cards)
                        }
                        .accessibilityIdentifier("Health Monitor")
                        Divider()
                        NavigationLink(value: Page.heartRate(0)) {
                            HStack(spacing: 13) {
                                Image(systemName: "heart.fill").foregroundStyle(Palette.heart)
                                    .frame(width: 24).accessibilityHidden(true)
                                Text("Daily heart rate").font(.headline)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 52).contentShape(Rectangle())
                        }
                    }
                    .padding(.horizontal, PrecisionLayout.panelInset)
                    .precisionSurface()
                    TimelineView(.periodic(from: .now, by: 60)) { clock in
                        StressCard(receiver: receiver, date: clock.date, active: active && path.isEmpty) { path.append(.stress(0)) }
                            .id(receiver.archiveRevision)
                    }
                    NavigationLink(value: Page.healthspan) {
                        HStack(spacing: 14) {
                            if !type.isAccessibilitySize {
                                AgeOrb(emerald: true).frame(width: 58, height: 58)
                            }
                            VStack(alignment: .leading, spacing: 7) {
                                heading("Healthspan")
                                Text("Explore health age and pace of aging.")
                                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(15)
                        .precisionSurface()
                        .pulseSource(Page.healthspan, in: cards)
                    }
                    .accessibilityIdentifier("Healthspan")
                    FeatureLink(.health, "Vitals, stress, heart checks and reports")
                    TimelineView(.periodic(from: .now, by: 60)) { clock in
                        RecoveryWeek(receiver: receiver, visible: active && path.isEmpty, now: clock.date)
                    }
                    Text("Explore health").font(.title3.bold()).padding(.top, 8).accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) {
                        ForEach(HealthGroup.allCases, id: \.self) { group in
                            if group != .heart { Divider() }
                            NavigationLink(value: Page.group(group)) {
                                HStack(spacing: 14) {
                                    Image(systemName: group.symbol).foregroundStyle(group.tint)
                                        .frame(width: 24).accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(group.rawValue).font(.headline)
                                        Text(group.summary).font(.footnote).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 14).contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("health.group.\(group.rawValue)")
                        }
                    }
                    .padding(.horizontal, 16).precisionSurface()
                    Button { learn = .vo2 } label: { heading("VO₂ Max").padding(17) }
                        .precisionSurface()
                    Button { tab = .band } label: { heading("Band data").padding(17) }
                        .precisionSurface()
                }
                .buttonStyle(.plain).multilineTextAlignment(.leading).lineLimit(nil).padding(16)
            }
            .background { LifeBackdrop() }
            .navigationTitle("Health")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Live", systemImage: "waveform.path.ecg") { tab = .live }
                        .accessibilityLabel("Open Live")
                }
            }
            .navigationDestination(for: Page.self) { page in
                // A second Home selection can replace the destination while Health stays mounted.
                Group {
                    switch page {
                    case let .monitor(offset):
                        let context = healthContext(offset)
                        let data = HealthFeatureInputs.display(for: context)
                        Group {
                            if data.nights.isEmpty {
                                VitalSigns(receiver: receiver, offset: offset, visible: active && path.last == page, selectedNight: $monitorNight) { tab = .live }
                            } else {
                                MonitorReview(context: context, data: data)
                            }
                        }.pulseDetail(page, in: cards, reduceMotion: reduceMotion)
                    case .healthspan:
                        HealthspanView(receiver: receiver, visible: active && path.last == page)
                            .pulseDetail(page, in: cards, reduceMotion: reduceMotion)
                    case .trends, .bandTrends:
                        BandTrends(receiver: receiver, focusedBand: page == .bandTrends)
                            .environment(\.scenePhase, active ? phase : .inactive)
                    case let .heartRate(offset):
                        HealthPulseDay(receiver: receiver, visible: active && path.last == page, offset: offset) { tab = $0 }
                    case let .stress(offset):
                        let context = healthContext(offset)
                        StressReview(context: context, data: .display(for: context), summaryFirst: false)
                    case let .recovery(offset):
                        let context = healthContext(offset)
                        let data = HealthFeatureInputs.display(for: context)
                        if data.nights.isEmpty {
                            MetricView(metric: .recovery, receiver: receiver, offset: offset) { tab = $0 }
                                .toolbar(.hidden, for: .navigationBar)
                        } else {
                            RecoveryReview(context: context, data: data, calendarFirst: false)
                        }
                    case let .vital(vital, offset):
                        VitalDetail(receiver: receiver, visible: active && path.last == page, vital: vital, offset: offset, selectedNight: $monitorNight)
                    case let .group(group):
                        HealthGroupView(group: group)
                    }
                }
                .id(page)
            }
            .onChange(of: path.first) { monitorNight = nil }
            .sheet(item: $learn) { CalibrationDetail(feature: $0.feature, day: .now) }
        }
    }

    private func healthContext(_ offset: Int) -> FeatureContext {
        FeatureContext(day: Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now)
    }

    private func heading(_ title: String) -> some View {
        HStack {
            Text(title).lifeCaption()
            Spacer()
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
        }
    }
}

private struct LivePulse: View {
    enum Style { case summary, monitor, day }
    let receiver: Receiver
    let visible: Bool
    var style: Style = .summary
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.5, paused: !visible || !receiver.session.hasNotifications)) { _ in
            let now = ContinuousClock.now
            let bpm = visible && receiver.active && !receiver.relaying ? receiver.session.current(at: now)?.bpm : nil
            if let bpm {
                VStack(alignment: .leading, spacing: 10) {
                    let stack = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                        : AnyLayout(HStackLayout(spacing: 8))
                    stack {
                        if style == .day {
                            VStack(alignment: .leading, spacing: 4) {
                                Label {
                                    Text("Live · MG").lifeCaption()
                                } icon: {
                                    Image(systemName: "heart.fill").foregroundStyle(Palette.heart)
                                }
                                PrecisionValue(value: String(bpm), unit: "bpm", size: 68)
                                    .fontWidth(.condensed)
                                    .accessibilityLabel("\(bpm) beats per minute")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            let points = receiver.session.trend.filter { now - $0.time <= .seconds(60) }
                            if points.count > 1, let peak = points.map(\.bpm).max() {
                                VStack(alignment: type >= .xxLarge ? .leading : .trailing, spacing: 4) {
                                    Text("60s peak").lifeCaption().foregroundStyle(Palette.secondaryText)
                                    PrecisionValue(value: String(peak), unit: "bpm", size: 30)
                                        .foregroundStyle(Palette.heart).fontWidth(.condensed)
                                }
                            }
                        } else {
                            PrecisionValue(value: String(bpm), unit: "bpm", size: style == .monitor ? 52 : 36)
                                .foregroundStyle(Palette.action)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: type >= .xxLarge ? .leading : .trailing, spacing: 3) {
                                Label("Heart rate", systemImage: "heart.fill").font(.subheadline.bold())
                                Text("Live · MG").font(.footnote).foregroundStyle(Palette.secondaryText)
                            }
                        }
                    }
                    HeartRateTrace(session: receiver.session, now: now)
                }
            } else {
                HStack(spacing: 13) {
                    Image(systemName: style == .day ? "heart.fill" : "waveform.path.ecg")
                        .font(.title2.weight(.medium)).foregroundStyle(style == .day ? Palette.heart : Palette.action)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Live heart rate").font(.headline)
                        Text(receiver.active ? "Waiting for a fresh MG reading." : "Open Live to connect your MG.")
                            .font(.subheadline).foregroundStyle(Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if style != .summary {
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Palette.secondaryText)
                    }
                }
                .frame(minHeight: 52).contentShape(Rectangle())
            }
        }
    }
}

private struct HealthPulseDay: View {
    let receiver: Receiver
    let visible: Bool
    let navigate: (PulseTab) -> Void
    @State private var date: Date
    @Environment(\.dynamicTypeSize) private var type

    init(receiver: Receiver, visible: Bool, offset: Int, navigate: @escaping (PulseTab) -> Void) {
        self.receiver = receiver
        self.visible = visible
        self.navigate = navigate
        _date = State(initialValue: Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                let picker = DatePicker("Day", selection: $date, in: ...max(date, .now), displayedComponents: .date)
                if type.isAccessibilitySize {
                    picker.labelsHidden().accessibilityLabel("Day")
                } else {
                    picker
                }
                if visible, let day = Calendar.current.dateInterval(of: .day, for: date) {
                    if Calendar.current.isDateInToday(date) {
                        TimelineView(.periodic(from: .now, by: 60)) { clock in
                            if clock.date < day.end {
                                Button { navigate(.live) } label: {
                                    LivePulse(receiver: receiver, visible: visible, style: .day)
                                        .precisionPanel()
                                }
                                .multilineTextAlignment(.leading).buttonStyle(.plain).accessibilityHint("Open Live")
                            }
                            recorded(day, through: clock.date < day.end ? clock.date : nil)
                        }
                    } else {
                        recorded(day, through: nil)
                    }
                }
                Divider()
                NavigationLink(value: HealthOverview.Page.trends) {
                    Label("Heart rate trends", systemImage: "chart.xyaxis.line").frame(minHeight: 44)
                }
                Text("Only recorded MG readings appear in your history. Gaps mean Froop has no readings for that time.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .navigationTitle("Heart rate").navigationBarTitleDisplayMode(.inline)
        .background(Palette.night)
    }

    private func recorded(_ day: DateInterval, through date: Date?) -> some View {
        DailyHeartRate(database: receiver.recorder.database, day: day, refresh: date, showEmpty: true,
                       showStored: !receiver.relaying && !FeatureContext(day: day.start).sample) { navigate(.band) }
            .id(day.start).id(receiver.archiveRevision)
    }
}

private struct RecoveryWeek: View {
    let receiver: Receiver
    let visible: Bool
    let now: Date
    private struct Request: Equatable {
        let day: Date
        let complete: Bool
        let revision: Int
        let retry: Int
    }
    @State private var loaded: (key: Request, nights: [Date: NightEstimate])?
    @State private var failed: Request?
    @State private var retry = 0
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let context = FeatureContext(day: now)
        let today = Calendar.current.startOfDay(for: now)
        let request = visible && !receiver.relaying && !context.sample
            ? Request(day: today, complete: RateWindow.overnight(endingOn: now).map { BandReceiptPeriod.observed($0, through: now) == $0 } ?? false,
                      revision: receiver.archiveRevision, retry: retry) : nil
        let nights = loaded?.key == request ? loaded?.nights : nil
        return VStack(alignment: .leading, spacing: 12) {
            let data = HealthFeatureInputs.display(for: context)
            Text(context.sample ? "Recovery · Sample data" : "Recovery").lifeCaption()
            let layout = type.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 0))
            layout {
                ForEach(-6...0, id: \.self) { offset in
                    if let day = Calendar.current.date(byAdding: .day, value: offset, to: today) {
                        let score = (context.sample ? data.night(day)?.score : nights?[day]?.recovery).map { "\($0)%" }
                        NavigationLink(value: HealthOverview.Page.recovery(offset)) {
                            Group {
                                if type.isAccessibilitySize {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(day, format: .dateTime.weekday().month().day()).font(.headline)
                                        Text(score ?? "No score").font(.footnote).foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
                                } else {
                                    VStack(spacing: 5) {
                                        Text(day, format: .dateTime.weekday(.narrow))
                                            .font(.caption).foregroundStyle(.secondary)
                                        Text(day, format: .dateTime.day()).font(.subheadline.bold().monospacedDigit())
                                        Text(score ?? "–").font(.caption.monospacedDigit()).foregroundStyle(Palette.pulse)
                                    }
                                }
                            }
                            .padding(.vertical, 7).frame(maxWidth: .infinity)
                            .background(offset == 0 ? Palette.action.opacity(0.16) : .clear,
                                        in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Recovery for \(day.formatted(date: .complete, time: .omitted))")
                        .accessibilityValue(score ?? "No score")
                    }
                }
            }
            if let request, failed == request {
                Button("Couldn’t load Recovery. Try again") { retry += 1 }.frame(minHeight: 44)
            } else if request != nil && nights == nil {
                ProgressView("Checking your nights…")
            } else {
                Text(context.sample ? "Choose a day to inspect its sample measurements." : "Experimental · Choose a day to review the readings behind your score.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .privacySensitive()
        .task(id: request) {
            loaded = nil
            failed = nil
            guard let request else { return }
            do {
                let result = try await receiver.recorder.database.recoveryHistory(endingOn: today, days: 7, through: now)
                if !Task.isCancelled { loaded = (request, result) }
            } catch {
                if !Task.isCancelled { failed = request }
            }
        }
        .padding(.vertical, 16).padding(.horizontal, 12)
        .background(Palette.forest, in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct RecordedWeek: View {
    let database: LiveDatabase
    let visible: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phone: RateTrend?
    @State private var band: RateTrend?
    @State private var conflicts = 0
    @State private var selectedBand: Bool?
    private var usesBand: Bool {
        selectedBand ?? ((band?.days.count ?? 0) > (phone?.days.count ?? 0))
    }
    private var trend: RateTrend? { usesBand ? band : phone }
    @State private var failed = false
    @State private var through = Date.now

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            if let phone, let band, !phone.days.isEmpty, !band.days.isEmpty {
                Picker("Weekly heart rate source", selection: Binding(get: { usesBand }, set: { selectedBand = $0 })) {
                    Text("iPhone recording").tag(false)
                    Text("Band history").tag(true)
                }
                .pickerStyle(.segmented)
            }
            NavigationLink(value: usesBand ? HealthOverview.Page.bandTrends : .trends) {
                if let trend {
                    let bins = RateBins(windows: trend.days, period: trend.period, daily: true, through: through).bins
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("Last 7 days", systemImage: "heart.fill")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.heart)
                            Spacer()
                            Label("Trends", systemImage: "chart.xyaxis.line")
                                .font(.footnote.weight(.medium)).foregroundStyle(Palette.secondaryText)
                        }
                        if let low = trend.days.map(\.low).min(), let high = trend.days.map(\.high).max() {
                            let stack = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                         : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                            stack {
                                PrecisionValue(value: low == high ? "\(low)" : "\(low)–\(high)", unit: "bpm", size: 34)
                                if type < .xxLarge { Spacer() }
                                Text("\(trend.days.count) of 7 days")
                                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.secondaryText)
                            }
                            WeeklyPulseRange(bins: bins, low: low, high: high)
                                .id(usesBand)
                                .transition(.opacity)
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: usesBand)
                            let source = usesBand ? "Band history" : "iPhone recording"
                            Text("\(source) · Through \(through.formatted(date: .omitted, time: .shortened))")
                                .font(.footnote).foregroundStyle(Palette.secondaryText)
                        } else {
                            Text("No usable readings in the last 7 days").font(.headline)
                            Text("Start recording in Live to see your weekly range.")
                                .font(.subheadline).foregroundStyle(Palette.secondaryText)
                        }
                        if conflicts > 0 && (usesBand || band?.days.isEmpty == true) {
                            Text("Conflicting band readings were left out.").font(.footnote).foregroundStyle(.secondary)
                        }
                        if failed {
                            Text("One source was unavailable. Open Trends to retry.").font(.footnote)
                        }
                    }
                    .precisionPanel(tint: Palette.heart)
                } else if failed {
                    Text("Can’t read this week. Open trends to retry.").foregroundStyle(.secondary).padding(.vertical)
                } else {
                    ProgressView("Reading saved days…")
                }
            }
            .accessibilityHint("Open heart rate trends")
            .task(id: visible ? clock.date : nil) {
                guard visible else {
                    if phase != .active { phone = nil; band = nil }
                    return
                }
                let cutoff = Date.now
                guard let period = RateTrend.Span.week.interval(through: cutoff) else { return }
                let week = try? await RateTrend.read(from: database, period: period, through: cutoff)
                guard !Task.isCancelled else { return }
                let saved = try? await database.storedTrend(in: period, through: cutoff)
                guard !Task.isCancelled else { return }
                through = cutoff
                phone = week
                band = saved?.trend
                conflicts = saved?.conflicts ?? 0
                failed = week == nil || saved == nil
                if week?.days.isEmpty != false || band?.days.isEmpty != false {
                    selectedBand = week == nil ? true : nil
                }
            }
        }
    }
}

private struct WeeklyPulseRange: View {
    let bins: [RateBins.Bin]
    let low, high: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(bins) { bin in
                VStack(spacing: 7) {
                    GeometryReader { proxy in
                        let height = proxy.size.height
                        let scale = (height - 8) / CGFloat(max(high - low, 1))
                        ZStack {
                            Capsule().fill(Color.primary.opacity(0.06)).frame(width: 8)
                            if let value = bin.value {
                                let length = CGFloat(value.high - value.low) * scale
                                let top = low == high ? (height - 8) / 2 : CGFloat(high - value.high) * scale
                                Capsule()
                                    .fill(LinearGradient(colors: [Palette.heart, Palette.heart.opacity(0.54)],
                                                         startPoint: .top, endPoint: .bottom))
                                    .frame(width: 8, height: length + 8)
                                    .overlay(alignment: .top) {
                                        Circle().fill(Palette.heart).frame(width: 8, height: 8)
                                    }
                                    .frame(height: height, alignment: .top)
                                    .offset(y: top)
                            }
                        }.frame(maxWidth: .infinity)
                    }
                    .frame(height: 70)
                    Text(bin.start, format: .dateTime.weekday(.narrow))
                        .font(.caption.weight(.medium)).foregroundStyle(Palette.secondaryText)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(bin.start.formatted(.dateTime.weekday(.wide)))
                .accessibilityValue(bin.value.map { "\($0.low) to \($0.high) beats per minute" } ?? "No readings")
            }
        }
    }
}

struct Vital: Hashable {
    let feature: CalibrationTimeline.Feature
    let name: String
    let symbol: String
    let tint: Color
    let unit: String
    let requirement: String
    let needs: String
    let reason: String

    static let overnight: [Self] = [
        Vital(feature: .restingHeartRate, name: "Resting heart rate", symbol: "heart.fill", tint: Palette.heart, unit: "bpm",
              requirement: "No sleep reading",
              needs: "Heart rate recorded while you’re asleep.",
              reason: "Froop can’t confirm which readings came from sleep yet."),
        Vital(feature: .hrv, name: "Heart rate variability", symbol: "waveform.path.ecg", tint: Palette.action, unit: "ms",
              requirement: "No overnight HRV",
              needs: "The time between heartbeats while you sleep.",
              reason: "Froop needs to know when you slept and how much time passed between heartbeats."),
        Vital(feature: .respiratoryRate, name: "Respiratory rate", symbol: "lungs.fill", tint: Palette.sleep, unit: "br/min",
              requirement: "No breathing rate",
              needs: "At least three minutes of beat intervals with a consistent rhythm overnight.",
              reason: "Wear your band overnight to collect a longer stretch of beat timing."),
        Vital(feature: .bloodOxygen, name: "Blood oxygen", symbol: "drop.fill", tint: Palette.activity, unit: "%",
              requirement: "No overnight reading",
              needs: "Saved overnight band reports with enough usable readings.",
              reason: "No qualifying report for this night. Oxygen estimates are experimental."),
        Vital(feature: .skinTemperature, name: "Skin temperature", symbol: "thermometer.medium", tint: Palette.stress, unit: "°F",
              requirement: "No overnight reading",
              needs: "Several nights of readings with the band in the same place on your wrist.",
              reason: "Froop can’t measure your usual overnight skin temperature yet.")
    ]
}

private extension Vital {
    struct Estimate {
        let value, unit, source, explanation: String
    }

    var usesPhone: Bool { feature == .hrv || feature == .respiratoryRate }

    func estimate(band: LiveDatabase.NightCoverage?, phone: WindowCoverage.Summary?) -> Estimate? {
        let number: Double?
        let detail: String
        switch feature {
        case .hrv:
            if let band, let ms = band.storedRMSSD, (phone?.rmssdBlocks ?? 0) < 5 {
                return Estimate(value: ms.formatted(.number.precision(.fractionLength(0))), unit: unit,
                                source: "Experimental · Band",
                                explanation: "Estimated from \(band.storedRMSSDMinutes) clear minutes in saved band history. Froop reads the intervals as milliseconds. These minutes may include time awake.")
            }
            number = phone?.experimentalRMSSD
            detail = "Based on \(phone?.rmssdBlocks ?? 0) one-minute blocks recorded on iPhone. This RMSSD estimate assumes 1,024 ticks per second and can include awake time."
        case .respiratoryRate:
            guard let reading = BreathingNight.reading(phone: phone, band: band) else { return nil }
            return Estimate(value: reading.rate.formatted(.number.precision(.fractionLength(1))), unit: unit,
                            source: "Experimental · " + reading.source, explanation: reading.explanation)
        case .skinTemperature:
            number = band?.skinCelsius.map(SkinTemperature.fahrenheit)
            detail = "The middle reading across five-minute averages from your band. We skip flat stretches. Fit and room temperature can affect the result."
        case .restingHeartRate:
            number = band?.restingBPM
            detail = "The middle of your steady five-minute heart rate averages while the band indicated sleep."
        case .bloodOxygen:
            guard let band, band.oxygenReports > 0 else { return nil }
            if let estimate = band.oxygenEstimate {
                return Estimate(value: estimate.percent.formatted(.number.precision(.fractionLength(1))), unit: "%",
                                source: "Experimental · Unverified",
                                explanation: "Based on \(estimate.seconds) seconds in \(estimate.reports) qualifying windows. The band field is unconfirmed. Don’t use this estimate for medical decisions.")
            }
            let count = band.oxygenComparison?.reports ?? 0
            return Estimate(value: count.formatted(), unit: count == 1 ? "report" : "reports",
                            source: "SpO₂ unavailable",
                            explanation: "\(count) of \(band.oxygenReports) saved reports passed the overnight checks. Froop can compare the band’s codes, but can’t confirm a blood oxygen percentage.")
        default: return nil
        }
        guard let number, number.isFinite else { return nil }
        let digits = feature == .skinTemperature ? 1 : 0
        return Estimate(value: number.formatted(.number.precision(.fractionLength(digits))), unit: unit,
                        source: usesPhone ? "Experimental · iPhone" : "Experimental · Band", explanation: detail)
    }
}

extension SkinTemperature.Reference {
    func caption(for current: Double?) -> String {
        guard celsius != nil else { return "Learning · \(count) of 3 prior nights" }
        guard let current, let delta = change(from: current) else { return "Baseline from \(count) nights" }
        let amount = (abs(delta) * 10).rounded() / 10
        if amount == 0 { return "At your baseline" }
        return amount.formatted(.number.precision(.fractionLength(1))) + " °F " + (delta > 0 ? "above" : "below") + " your baseline"
    }
}

private struct VitalSigns: View {
    let receiver: Receiver
    let offset: Int
    let visible: Bool
    @Binding var selectedNight: Date?
    let openLive: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    private struct Request: Equatable {
        let interval: DateInterval?
        let revision: Int
        let retry: Bool
    }
    @State private var loaded: (request: Request, coverage: LiveDatabase.NightCoverage?, phone: WindowCoverage.Summary?,
                                reference: SkinTemperature.Reference?)?
    @State private var retry = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            let date = selectedNight ?? Calendar.current.date(byAdding: .day, value: offset, to: clock.date) ?? clock.date
            let eligible = visible && !receiver.relaying && !FeatureContext(day: date).sample
            let interval = eligible ? BandReceiptPeriod.interval(day: date, now: clock.date, overnight: true) : nil
            let request = Request(interval: interval, revision: receiver.archiveRevision, retry: retry)
            content(date: date, request: request)
                .task(id: request) {
                    loaded = nil
                    guard let interval else { return }
                    let saved = try? await receiver.recorder.database.nightCoverage(in: interval)
                    guard !Task.isCancelled else { return }
                    let phone = try? await receiver.recorder.database.overnightCoverage(in: interval)
                    guard !Task.isCancelled else { return }
                    loaded = (request, saved, phone, nil)
                    guard saved != nil else { return }
                    let reference = try? await receiver.recorder.database.skinReference(endingOn: date)
                    guard !Task.isCancelled else { return }
                    loaded = (request, saved, phone, reference)
                }
        }
    }

    private func content(date: Date, request: Request) -> some View {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now),
                                           to: calendar.startOfDay(for: date)).day ?? offset
        let current = loaded?.request == request ? loaded : nil
        return ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                if days == 0 {
                    Button(action: openLive) {
                        LivePulse(receiver: receiver, visible: visible, style: .monitor).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain).accessibilityHint("Open Live")
                    Divider()
                }
                Text("Overnight vitals").lifeCaption()
                    .accessibilityIdentifier("Overnight vitals").accessibilityAddTraits(.isHeader)
                DatePicker("Night ending", selection: Binding(get: { date }, set: { selectedNight = $0 }),
                           in: ...Date.now, displayedComponents: .date)
                if let interval = request.interval {
                    if current == nil {
                        ProgressView("Checking band history…")
                    } else if let saved = current?.coverage {
                        if Vital.overnight.contains(where: { availability($0, in: saved) != nil }) {
                            Text("Overnight · \(interval.start, format: .dateTime.hour().minute()) – \(interval.end, format: .dateTime.hour().minute())")
                                .font(.subheadline.weight(.medium)).foregroundStyle(Palette.secondaryText)
                        } else {
                            Text("No complete band recordings for this night.")
                                .font(.subheadline).foregroundStyle(Palette.secondaryText)
                        }
                    } else {
                        Button("Couldn’t load band history. Try again") { retry.toggle() }
                    }
                }
                VStack(spacing: 0) {
                    ForEach(Vital.overnight, id: \.self) { vital in
                        let estimate = vital.estimate(band: current?.coverage, phone: current?.phone)
                        let comparison = vital.feature == .skinTemperature
                            ? current?.reference?.caption(for: current?.coverage?.skinCelsius) : nil
                        let recording = [estimate?.source ?? availability(vital, in: current?.coverage), comparison]
                            .compactMap { $0 }.joined(separator: " · ")
                        let caption = recording.isEmpty ? vital.requirement : recording
                        NavigationLink(value: HealthOverview.Page.vital(vital, offset)) {
                            vitalRow(vital, recording: recording.isEmpty ? nil : recording, estimate: estimate)
                        }
                        .accessibilityLabel(vital.name)
                        .accessibilityValue(estimate.map { "\(caption), \($0.value) \($0.unit)" } ?? caption)
                        .accessibilityHint("Review this night’s recordings and measurement requirements")
                        Divider()
                    }
                }
                .buttonStyle(.plain)
                .precisionPanel().privacySensitive()
                RecordedBandInputs(feature: .healthMonitor, context: FeatureContext(day: date))
                Text("Experimental readings don’t trigger health alerts. Don’t use them for medical decisions.")
                    .font(.subheadline).foregroundStyle(Palette.secondaryText)
                CalibrationLink(feature: .healthMonitor, day: date)
                NavigationLink("Preview ranges and alerts") {
                    MonitorReview(context: FeatureContext(day: date), data: .init())
                }.frame(minHeight: 44)
                VStack(spacing: 0) {
                    link("Daily heart rate", "heart.fill", .heartRate(days))
                    link("Review recorded heart rate", "chart.xyaxis.line", .trends)
                    link("Heart checks", "heart.text.square", .group(.heart))
                }
            }
            .padding(.horizontal, 21).padding(.top, 12).padding(.bottom, 22)
        }
        .background(Palette.night)
        .navigationTitle("Health Monitor").navigationBarTitleDisplayMode(.inline)
    }

    private func availability(_ vital: Vital, in saved: LiveDatabase.NightCoverage?) -> String? {
        guard let saved else { return nil }
        switch vital.feature {
        case .restingHeartRate:
            return saved.pulseMinutes > 0 ? "\(saved.pulseMinutes) min of heart rate" : nil
        case .hrv:
            return saved.beatMinutes > 0 ? "\(saved.beatMinutes) min of beat timing" : nil
        case .respiratoryRate:
            return saved.storedRMSSDMinutes > 0 ? "No reliable estimate yet" : nil
        case .bloodOxygen:
            guard saved.oxygenReports > 0 else { return nil }
            return saved.oxygenReports == 1 ? "1 saved report" : "\(saved.oxygenReports) saved reports"
        case .skinTemperature:
            return saved.temperatureMinutes > 0 ? "\(saved.temperatureMinutes) min of experimental data" : nil
        default: return nil
        }
    }

    private func link(_ title: String, _ symbol: String, _ page: HealthOverview.Page) -> some View {
        NavigationLink(value: page) {
            HStack(spacing: 11) {
                Image(systemName: symbol).frame(width: 22).accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "arrow.right").font(.footnote.weight(.semibold))
            }
            .frame(minHeight: 46).contentShape(Rectangle())
        }
    }

    private func vitalRow(_ vital: Vital, recording: String?, estimate: Vital.Estimate?) -> some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return HStack(spacing: 11) {
            Image(systemName: vital.symbol).font(.callout.weight(.semibold))
                .foregroundStyle(vital.tint).frame(minWidth: 22)
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(vital.name).font(.subheadline.weight(.semibold))
                    Text(recording ?? vital.requirement).font(.caption)
                        .foregroundStyle(recording == nil ? Palette.secondaryText : vital.tint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                PrecisionValue(value: estimate?.value ?? "–", unit: estimate?.unit ?? vital.unit, size: 18)
            }
            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(Palette.secondaryText)
        }
        .multilineTextAlignment(.leading).padding(.vertical, 13).contentShape(Rectangle())
    }
}

private struct VitalDetail: View {
    let receiver: Receiver
    let visible: Bool
    private struct Request: Equatable {
        let interval: DateInterval?
        let revision: Int
    }
    @State private var breathing: (request: Request, week: BreathingNight.Week?)?
    @State private var result: (request: Request, estimate: Vital.Estimate?, skin: Double?, reference: SkinTemperature.Reference?)?
    let vital: Vital
    let offset: Int
    @Binding var selectedNight: Date?
    @State private var span = RateTrend.Span.week
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let day = selectedNight ?? Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now
        let allowed = visible && !receiver.relaying && !FeatureContext(day: day).sample
        let request = Request(interval: allowed ? BandReceiptPeriod.interval(day: day, now: .now, overnight: true) : nil,
                              revision: receiver.archiveRevision)
        let current = result?.request == request ? result : nil
        let estimate = current?.estimate
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                let readout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 12))
                readout {
                    if let estimate {
                        PrecisionValue(value: estimate.value, unit: estimate.unit, size: 52)
                    } else {
                        PrecisionValue(value: "–", unit: vital.unit, size: 52)
                            .accessibilityLabel("No measurement in \(vital.unit)")
                    }
                    VStack(alignment: type >= .xxLarge ? .leading : .trailing, spacing: 4) {
                        Label {
                            Text("Overnight").font(.headline)
                        } icon: {
                            Image(systemName: vital.symbol).foregroundStyle(vital.tint)
                        }
                        Text(estimate?.source ?? vital.requirement).font(.footnote).foregroundStyle(Palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: type >= .xxLarge ? .leading : .trailing)
                }
                .padding(.vertical, 8)
                DatePicker("Night ending", selection: Binding(get: { day }, set: { selectedNight = $0 }),
                           in: ...Date.now, displayedComponents: .date)
                if vital.feature == .skinTemperature, let current {
                    if let reference = current.reference {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(reference.caption(for: current.skin)).font(.headline)
                            if let value = reference.celsius {
                                Text("Your experimental baseline is \(SkinTemperature.fahrenheit(value), specifier: "%.1f") °F, the middle reading from \(reference.count) of the previous 7 nights.")
                            } else {
                                Text("Wear your band overnight. We compare this reading with at least 3 of the previous 7 nights.")
                            }
                        }
                        .font(.subheadline).foregroundStyle(Palette.secondaryText)
                    } else {
                        Text("Couldn’t load your earlier nights.").font(.subheadline)
                    }
                }
                if let estimate {
                    Text(estimate.explanation)
                        .font(.subheadline).foregroundStyle(Palette.secondaryText)
                }
                if vital.feature == .respiratoryRate, request.interval != nil {
                    if breathing?.request != request {
                        ProgressView("Checking previous nights…")
                    } else if let week = breathing?.week {
                        BreathingComparison(week: week, day: day)
                    } else {
                        Text("Couldn’t read your previous nights.")
                    }
                }
                FeatureExplanation(feature: vital.feature)
                RecordedBandInputs(feature: vital.feature, context: FeatureContext(day: day))
                CalibrationLink(feature: vital.feature, day: day)
                Divider()
                if vital.feature != .skinTemperature && vital.feature != .respiratoryRate && vital.feature != .bloodOxygen {
                    Text("What changed?").lifeCaption().accessibilityAddTraits(.isHeader)
                    let picker = Picker("Time range", selection: $span) {
                        Text("7D").tag(RateTrend.Span.week).accessibilityLabel("7 days")
                        Text("30D").tag(RateTrend.Span.month).accessibilityLabel("30 days")
                        Text("6M").tag(RateTrend.Span.halfYear).accessibilityLabel("6 months")
                        Text("1Y").tag(RateTrend.Span.year).accessibilityLabel("1 year")
                    }
                    if type >= .xxLarge { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
                    VStack(alignment: .leading, spacing: 8) {
                        let now = day
                        if let period = span.interval(through: now) {
                            Text("\(period.start.formatted(date: .abbreviated, time: .omitted)) – \(now.formatted(date: .abbreviated, time: .omitted))")
                                .font(.footnote.weight(.medium)).foregroundStyle(Palette.secondaryText)
                        }
                        Text(estimate == nil ? "No overnight measurements" : "No personal range yet").font(.headline)
                        Text(vital.feature.measurementRoute?.explanation ?? vital.reason)
                            .font(.subheadline).foregroundStyle(Palette.secondaryText)
                    }
                    Divider()
                }
                VStack(spacing: 0) {
                    explanation("How it’s measured", vital.needs)
                    Divider()
                }
                if vital.feature == .hrv || vital.feature == .restingHeartRate {
                    let calendar = Calendar.current
                    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now),
                                                       to: calendar.startOfDay(for: day)).day ?? offset
                    NavigationLink(value: HealthOverview.Page.heartRate(days)) {
                        Label("View recorded heart rate", systemImage: "heart.fill")
                            .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }
                }
            }
            .padding(.horizontal, 21).padding(.top, 12).padding(.bottom, PrecisionLayout.dockClearance)
        }
        .background(Palette.night)
        .navigationTitle(vital.name).navigationBarTitleDisplayMode(.inline)
        .task(id: request) {
            result = nil
            guard let interval = request.interval else { return }
            let database = receiver.recorder.database
            let phone = vital.usesPhone ? try? await database.overnightCoverage(in: interval) : nil
            let needBand = !vital.usesPhone || (vital.feature == .hrv && (phone?.rmssdBlocks ?? 0) < 5)
                || (vital.feature == .respiratoryRate && phone?.experimentalBreaths == nil)
            let band = needBand ? try? await database.nightCoverage(in: interval) : nil
            guard !Task.isCancelled else { return }
            let reference = vital.feature == .skinTemperature && band != nil
                ? try? await database.skinReference(endingOn: day) : nil
            guard !Task.isCancelled else { return }
            result = (request, vital.estimate(band: band, phone: phone), band?.skinCelsius, reference)
            if vital.feature == .respiratoryRate {
                let reading = BreathingNight.reading(phone: phone, band: band)
                let week = try? await database.breathingWeek(endingOn: day, current: reading)
                if !Task.isCancelled { breathing = (request, week) }
            }
        }
    }

    private func explanation(_ title: String, _ text: String) -> some View {
        DisclosureGroup {
            Text(text).font(.subheadline).foregroundStyle(Palette.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 14)
        } label: {
            Text(title).font(.subheadline.weight(.semibold)).frame(minHeight: 50)
        }
    }
}

enum HealthGroup: String, CaseIterable {
    case heart = "Heart checks"
    case personal = "Personal health"
    case reports = "Trends & reports"
    case care = "Labs & care"

    var symbol: String {
        switch self {
        case .heart: "waveform.path.ecg"
        case .personal: "person.crop.circle"
        case .reports: "chart.xyaxis.line"
        case .care: "cross.case"
        }
    }

    var tint: Color {
        switch self {
        case .heart: Palette.heart
        case .personal: Palette.sleep
        case .reports: Palette.activity
        case .care: Palette.action
        }
    }

    var summary: String {
        switch self {
        case .heart: "ECG, rhythm and blood pressure"
        case .personal: "Cycle health, pregnancy and programs"
        case .reports: "Heart rate, habits and summaries"
        case .care: "Lab results, records and consultations"
        }
    }
}

private struct HealthGroupView: View {
    let group: HealthGroup
    @State private var journal = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                let tools = HealthFeatures(context: FeatureContext(day: .now))
                if group == .reports {
                    NavigationLink(value: HealthOverview.Page.trends) {
                        Label("Heart rate trends", systemImage: "chart.bar").frame(minHeight: 44)
                    }
                    Button("Open habit journal", systemImage: "book.closed") { journal = true }
                        .frame(minHeight: 44)
                    NavigationLink("Open Stress Monitor", value: HealthOverview.Page.stress(0)).frame(minHeight: 44)
                } else if group == .heart {
                    NavigationLink("View heart rate", value: HealthOverview.Page.heartRate(0)).frame(minHeight: 44)
                }
                Text("Preview tools").lifeCaption().foregroundStyle(group.tint)
                VStack(alignment: .leading, spacing: 6) {
                    tools.reviews(group)
                    if group == .reports { tools.stressSummary }
                }.tint(group.tint).precisionPanel()
                DisclosureGroup("Availability and requirements") {
                    requirements
                }.padding(.vertical, 10)
            }
            .padding(16)
        }
        .background { LifeBackdrop() }
        .navigationTitle(group.rawValue).navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $journal) { BehaviorJournalView(log: RunLog(), initialDate: .now) }
    }

    @ViewBuilder private var requirements: some View {
        switch group {
        case .heart:
            item("ECG", "Experimental", "Review saved signals on the ECG page. Live recording requires a research build.")
            item("AFib screening", "Screening unavailable", "Froop can’t screen for AFib. You won’t see a rhythm result here.")
            item("Irregular rhythm notifications", "Monitoring unavailable", "Froop isn’t monitoring for irregular rhythms. Having no alerts doesn’t tell you whether your rhythm is regular.")
            item("Blood pressure", "No estimate yet", "Froop can’t estimate your blood pressure yet. Your heart rate alone isn’t enough.")
        case .personal:
            item("Cycle & symptoms", "Tracking unavailable", "A private calendar needs your opt-in and dated entries. Froop doesn’t infer cycle phases or predict symptoms from missing days.")
            item("Pregnancy & postpartum", "Timeline unavailable", "This timeline requires your separate opt-in and dates you provide. Froop doesn’t infer a pregnancy or stage.")
            item("GLP-1 companion", "Program unavailable", "Private goals for movement, strength, hydration and protein require enrollment. Froop doesn’t infer medication use.")
        case .reports:
            item("Behavior insights", "No comparisons", "To compare a habit with your Recovery, Froop needs scores for days you logged both yes and no. Skipped answers stay out of the comparison.")
            item("Month in Review", "Current month incomplete", "Monthly comparisons need similar coverage across both months. Review individual days in heart rate trends.")
            item("Stress summary", "Duration unknown", "Unobserved time can’t count toward any stress level. Evening reminders are unavailable.")
            item("Health report", "Private preview only", "The report uses the selected averages, dates and coverage. Sharing is unavailable.")
        case .care:
            item("Advanced Labs", "No provider panel", "Results need a collection date, units and reference ranges from the original provider. Ordering tests is unavailable.")
            item("Existing lab results", "Upload unavailable", "A report needs your review of its provider, collection date, values and units before import.")
            item("Health records", "No connected provider", "Record access requires a separate provider connection and authorization. Froop isn’t retrieving or uploading records.")
            item("Clinician consultations", "Booking unavailable", "Froop can’t confirm regional eligibility, a provider or cost. No appointment has been requested.")
        }
    }

    private func item(_ title: String, _ status: String, _ detail: String) -> some View {
        DisclosureGroup {
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(status).font(.footnote).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
        }
        .padding(16).background(Palette.forest, in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct HealthspanView: View {
    let receiver: Receiver
    @State private var sleeps: [TimeInterval]?
    private struct Request: Equatable {
        let nights: [NightWindow]
        let revision: Int
    }
    let visible: Bool
    @Environment(\.scenePhase) private var phase
    @State private var example = false
    @State private var coverage: (total: TimeInterval, strength: TimeInterval)?
    @State private var readFailed = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                AgeOrb(emerald: true)
                    .aspectRatio(1, contentMode: .fit).frame(maxWidth: 262)
                    .overlay {
                        VStack(spacing: 6) {
                            Text("--").font(.largeTitle.bold())
                            Text("Health age").lifeCaption()
                            Text("No estimate").font(.caption.weight(.medium))
                        }
                        .foregroundStyle(.white)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }
                AgePaceScale(pace: nil).padding(.horizontal, 12)
                VStack(alignment: .leading, spacing: 10) {
                    Text("What shapes your estimate?").font(.headline)
                    Text("Review sleep and activity below. These alone can’t establish your health age or pace of aging.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    CalibrationLink(feature: .healthspan, day: .now)
                    Button { example = true } label: {
                        Label("How Healthspan works", systemImage: "info.circle")
                            .font(.subheadline.bold()).frame(minHeight: 44)
                    }
                }
                .padding(.horizontal, 17).padding(.top, 17).padding(.bottom, 6)
                .background(Palette.forest, in: RoundedRectangle(cornerRadius: 16))
                if visible {
                    TimelineView(.periodic(from: .now, by: 60)) { clock in
                        contributors(through: clock.date)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Label("Lab context", systemImage: "cross.case").font(.headline)
                    Text("No dated lab results are available. Froop needs the original report and collection date to show how recent each result is.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    NavigationLink("Labs & care", value: HealthOverview.Page.group(.care)).frame(minHeight: 44)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16).background(Palette.forest, in: RoundedRectangle(cornerRadius: 16))
            }
            .padding(16)
        }
        .background(LinearGradient(colors: [Palette.night, Palette.forest], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .navigationTitle("Healthspan").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $example) { HealthspanInfo() }
    }

    nonisolated private static func totals(in window: DateInterval) async throws -> (total: TimeInterval, strength: TimeInterval) {
        ActivityDay.workoutCoverage(in: window, records: try RunLog().read())
    }

    @ViewBuilder private func contributors(through now: Date) -> some View {
        let calendar = Calendar.current
        if let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) {
            let nights = NightWindow.week(through: now).filter { $0.observed == $0.period }
            VStack(alignment: .leading, spacing: 13) {
                Text("Your last 7 days").font(.title3.bold())
                Text("\(start.formatted(.dateTime.month().day())) – \(now.formatted(.dateTime.month().day()))")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let sleeps, !sleeps.isEmpty {
                    LabeledContent("Average sleep", value: NightWindow.duration(sleeps.reduce(0, +) / Double(sleeps.count)))
                    Text("Experimental · \(sleeps.count) of 7 nights with saved band sleep. Missing nights are excluded.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Divider()
                }
                if let (covered, strength) = coverage {
                    LabeledContent("Workout coverage", value: covered > 0 ? NightWindow.duration(covered) : "--")
                    Divider()
                    LabeledContent("Strength coverage", value: strength > 0 ? NightWindow.duration(strength) : "--")
                    Text(covered > 0 ? "Only time with consecutive MG readings counts. Workouts appear on their start date."
                         : "There’s no recorded workout time with consecutive MG readings this week.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if readFailed {
                    Text("Can’t read saved workouts. Unlock your phone and reopen Healthspan.")
                } else {
                    ProgressView("Reading workouts…")
                }
            }
            .padding(16).background(Palette.forest, in: RoundedRectangle(cornerRadius: 16))
            .task(id: phase == .active && !receiver.relaying && !FeatureContext(day: now).sample
                  ? Request(nights: nights, revision: receiver.archiveRevision)
                  : nil) {
                sleeps = nil
                guard phase == .active, !receiver.relaying, !FeatureContext(day: now).sample else { return }
                var durations = [TimeInterval]()
                for night in nights {
                    guard !Task.isCancelled else { return }
                    if let sleep = try? await receiver.recorder.database.storedSleep(in: night.period) {
                        durations.append(sleep.asleep)
                    }
                }
                if !Task.isCancelled { sleeps = durations }
            }
            .task(id: phase == .active ? start : nil) {
                coverage = nil
                readFailed = false
                guard phase == .active else { return }
                let totals = try? await Self.totals(in: DateInterval(start: start, end: now))
                guard !Task.isCancelled else { return }
                coverage = totals
                readFailed = totals == nil
            }
        }
    }
}

extension BreathingNight {
    static func reading(phone summary: WindowCoverage.Summary?, band: LiveDatabase.NightCoverage?) -> Self? {
        phone(summary) ?? Self(rate: band?.experimentalBreaths, blocks: band?.breathBlocks ?? 0, fromBand: true)
    }

    static func phone(_ summary: WindowCoverage.Summary?) -> Self? {
        Self(rate: summary?.experimentalBreaths, blocks: summary?.breathBlocks ?? 0, fromBand: false)
    }

    var explanation: String {
        "Estimated from repeating changes in beat timing across \(blocks) agreeing minutes. The recording may include time awake. Movement and other rhythms can resemble breathing."
    }
}

extension LiveDatabase {
    func bandBreathing(in interval: DateInterval) throws -> BreathingNight? {
        guard let saved = try storedBreathing(in: interval) else { return nil }
        return BreathingNight(rate: saved.rate, blocks: saved.blocks, fromBand: true)
    }

    func breathingWeek(endingOn day: Date, current: BreathingNight?) async throws -> BreathingNight.Week {
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: day)
        var history = [Date: [BreathingNight]]()
        for offset in 1...7 {
            await Task.yield()
            try Task.checkCancellation()
            guard let date = calendar.date(byAdding: .day, value: -offset, to: end),
                  let period = RateWindow.overnight(endingOn: date, calendar: calendar) else { continue }
            if current?.fromBand != true, let phone = BreathingNight.phone(try overnightCoverage(in: period)) {
                history[date, default: []].append(phone)
            }
            if current?.fromBand != false, let band = try bandBreathing(in: period) {
                history[date, default: []].append(band)
            }
        }
        return .init(current: current, history: history, endingOn: day, calendar: calendar)
    }
}

private struct BreathingComparison: View {
    let week: BreathingNight.Week
    let day: Date

    var body: some View {
        let end = Calendar.current.startOfDay(for: day)
        let start = Calendar.current.date(byAdding: .day, value: -7, to: end) ?? end
        VStack(alignment: .leading, spacing: 10) {
            if let baseline = week.baseline {
                Text("Your baseline is \(baseline, specifier: "%.1f") br/min").font(.headline)
                if let rate = week.current?.rate {
                    let change = rate - baseline
                    Text(change == 0 ? "At your usual rate" :
                         abs(change).formatted(.number.precision(.fractionLength(1))) + " br/min " + (change > 0 ? "above usual" : "below usual"))
                }
            } else {
                Text("Learning · \(week.prior.count) of 3 prior nights").font(.headline)
            }
            if !week.prior.isEmpty {
                Chart {
                    if let baseline = week.baseline {
                        RuleMark(y: .value("Baseline", baseline))
                            .foregroundStyle(Palette.secondaryText).lineStyle(StrokeStyle(dash: [4, 4]))
                    }
                    ForEach(week.prior.keys.sorted(), id: \.self) { date in
                        if let rate = week.prior[date] {
                            PointMark(x: .value("Night ending", date), y: .value("Breaths per minute", rate))
                                .foregroundStyle(Palette.sleep)
                                .accessibilityLabel(Text(date, format: .dateTime.month().day()))
                                .accessibilityValue("\(rate, specifier: "%.1f") breaths per minute")
                        }
                    }
                    if let current = week.current {
                        PointMark(x: .value("Selected", end), y: .value("Breaths per minute", current.rate))
                            .symbol(.diamond).symbolSize(85).foregroundStyle(Palette.action)
                            .accessibilityLabel("Selected night")
                            .accessibilityValue("\(current.rate, specifier: "%.1f") breaths per minute")
                    }
                }
                .chartXScale(domain: start...end)
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 125)
                Text(week.fromBand ? "Band history · Previous 7 nights" : "iPhone recordings · Previous 7 nights")
                    .font(.caption.bold())
            }
            Text("We use the middle rate from at least three of the previous seven nights recorded the same way. The selected night is kept separate.")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading).precisionPanel()
    }
}
