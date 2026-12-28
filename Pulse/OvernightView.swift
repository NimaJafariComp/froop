import Charts
import SwiftUI

struct LastNightCard: View {
    let title: String
    let coverage: TimeInterval?
    let diary: RestWindow?
    let scores: NightEstimate?
    let open: () -> Void
    init(title: String = "Last night", coverage: TimeInterval?, diary: RestWindow? = nil, scores: NightEstimate? = nil, open: @escaping () -> Void) {
        self.title = title
        self.coverage = coverage
        self.diary = diary
        self.scores = scores
        self.open = open
    }

    private var recording: String {
        guard let coverage else { return "iPhone recording coverage unavailable" }
        return "\(NightWindow.displayTime(coverage)) of MG heart rate recorded on iPhone"
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "moon.fill").foregroundStyle(Palette.sleep)
                    Text(title).lifeCaption().foregroundStyle(Palette.secondaryText)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.secondaryText)
                }
                if let asleep = scores?.current.asleep {
                    PrecisionValue(value: NightWindow.displayTime(asleep), unit: "", size: 28)
                    Text("Estimated sleep · Band history").font(.subheadline).foregroundStyle(Palette.sleep)
                    Text(recording).font(.footnote).foregroundStyle(Palette.secondaryText)
                } else if let sleep = diary?.estimatedSleep {
                    PrecisionValue(value: NightWindow.displayTime(sleep), unit: "", size: 28)
                    Text("Time asleep · Diary estimate").font(.subheadline).foregroundStyle(Palette.sleep)
                    Text(recording).font(.footnote).foregroundStyle(Palette.secondaryText)
                } else if let coverage, coverage > 0 {
                    PrecisionValue(value: NightWindow.displayTime(coverage), unit: "", size: 26)
                    Text("MG heart rate recorded on iPhone. Sleep time and score are unavailable.")
                        .font(.footnote).foregroundStyle(Palette.secondaryText)
                } else {
                    Text(coverage == nil ? "Review overnight recordings" : "No overnight iPhone recording")
                        .font(.headline)
                    Text("Open Sleep to review the night or log your bedtime.")
                        .font(.footnote).foregroundStyle(Palette.secondaryText)
                }
            }
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(scores?.current.asleep.map { "\(NightWindow.duration($0)) estimated sleep from band history. \(recording)." }
                             ?? diary?.estimatedSleep.map { "\(NightWindow.duration($0)) asleep by diary estimate. \(recording)." }
                             ?? "\(recording). Sleep duration, score and stages unavailable until sleep is verified.")
        .accessibilityHint("Review overnight recordings and bedtimes")
    }

}

struct SleepOverview: View {
    let receiver: Receiver
    @Binding var tab: PulseTab
    @Binding var offset: Int
    @State private var plan = BedtimePlan()

    var body: some View {
        if tab == .sleep {
            OvernightView(receiver: receiver, offset: $offset, plan: $plan) { tab = .band }
                .id(receiver.recorder.recoveryRevision)
                .privacySensitive()
        }
    }
}

private struct BedtimePlanner: View {
    let context: FeatureContext
    @Binding var plan: BedtimePlan
    @Environment(\.timeZone) private var local
    @State private var search = ""

    var body: some View {
        Form {
            Section("Your schedule") {
                DatePicker("Wake time", selection: $plan.wake, in: min(plan.wake, Date.now)...)
                    .environment(\.timeZone, plan.zone)
                Stepper(value: $plan.minutes, in: 15...1440, step: 15) {
                    Text("Time in bed").font(.subheadline)
                    Text(NightWindow.duration(Double(plan.minutes * 60))).font(.title3.bold().monospacedDigit())
                }
                VStack(alignment: .leading, spacing: 6) {
                    Label("Suggested bedtime", systemImage: "moon.stars.fill").font(.subheadline)
                    Text(plan.time(plan.bedtime, in: plan.zone)).font(.headline).foregroundStyle(Palette.sleep)
                    Text("Based on your time in bed goal. Froop hasn’t estimated your sleep need or debt.")
                        .font(.footnote).foregroundStyle(Palette.secondaryText)
                    if plan.bedtime < .now {
                        Text("This bedtime has passed. Choose a later wake time or a shorter goal.").font(.footnote)
                    }
                    if DateInterval(start: plan.bedtime, end: plan.wake).spansClockChange(in: plan.zone) {
                        Text("The clocks change overnight. Your goal uses elapsed time.").font(.footnote)
                    }
                }
                .padding(.vertical, 6)
            }
            Section("Travel") {
                NavigationLink {
                    zonePicker
                } label: {
                    LabeledContent("Time zone", value: plan.zone.identifier.replacingOccurrences(of: "_", with: " "))
                }
                timetable("Selected zone", zone: plan.zone)
                if plan.zone != local { timetable("This iPhone", zone: local) }
                Text("Changing zones keeps the same moment. Adjust wake time for your destination. Past recordings stay unchanged.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            }
            Section("Reminders & alarms") {
                NavigationLink {
                    SleepAlertPage(context: context, plan: $plan, kind: .bedtime)
                } label: {
                    Label("Bedtime reminder", systemImage: "bell.badge")
                }
                NavigationLink {
                    SleepAlertPage(context: context, plan: $plan, kind: .wake)
                } label: {
                    Label("Wake alarm", systemImage: "alarm")
                }
                Text("This plan lasts for this session. Froop won’t send a reminder or set a band alarm.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            }
        }
        .navigationTitle("Tonight’s plan")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Palette.sleep)
    }

    private func timetable(_ label: String, zone: TimeZone) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).lifeCaption().foregroundStyle(Palette.secondaryText)
            LabeledContent("Bed", value: plan.time(plan.bedtime, in: zone))
            LabeledContent("Wake", value: plan.time(plan.wake, in: zone))
        }
        .font(.subheadline.monospacedDigit())
    }

    private var zonePicker: some View {
        List {
            Button("Use iPhone time zone") { plan.zone = local }
            ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { id in
                let name = id.replacingOccurrences(of: "_", with: " ")
                if search.isEmpty || name.localizedCaseInsensitiveContains(search), let zone = TimeZone(identifier: id) {
                    Button { plan.zone = zone } label: {
                        HStack {
                            Text(name)
                            Spacer()
                            if zone == plan.zone { Image(systemName: "checkmark") }
                        }
                    }
                    .accessibilityAddTraits(zone == plan.zone ? .isSelected : [])
                }
            }
        }
        .searchable(text: $search, prompt: "Find a city or region")
        .navigationTitle("Travel time zone")
    }
}

private struct DiaryWeek: View {
    let week: [NightWindow]
    let entries: [RestWindow]

    // Position each entry around midnight on its saved wake date, not in today's time zone.
    private struct Bar: Identifiable {
        let id: Int
        let entry: RestWindow
        let midnight: Date
        var bed: Double { midnight.timeIntervalSince(entry.start) / 3600 }
        var rise: Double { midnight.timeIntervalSince(entry.end) / 3600 }
    }

    var body: some View {
        let bars = week.compactMap { night -> Bar? in
            guard let entry = night.mainRest(in: entries),
                  let zone = TimeZone(identifier: entry.zoneID) else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            return Bar(id: night.offset, entry: entry, midnight: calendar.startOfDay(for: entry.end))
        }
        if !bars.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Diary schedule").font(.headline)
                Chart(bars) { bar in
                    RectangleMark(xStart: .value("Left", Double(bar.id) - 0.27),
                                  xEnd: .value("Right", Double(bar.id) + 0.27),
                                  yStart: .value("Rise", bar.rise), yEnd: .value("Bed", bar.bed))
                        .foregroundStyle(Palette.sleep).cornerRadius(4)
                        .accessibilityLabel(bar.entry.end.formatted(date: .abbreviated, time: .omitted))
                        .accessibilityValue("\(NightWindow.duration(bar.entry.interval.duration)) in bed")
                }
                .chartXScale(domain: (Double(week.first?.offset ?? -6) - 0.5)...(Double(week.last?.offset ?? 0) + 0.5))
                .chartXAxis {
                    AxisMarks(values: week.map { Double($0.offset) }) { tick in
                        if let x = tick.as(Double.self), let day = week.first(where: { Double($0.offset) == x }) {
                            AxisValueLabel { Text(day.period.end, format: .dateTime.weekday(.narrow)) }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .stride(by: 4)) { tick in
                        AxisGridLine()
                        if let y = tick.as(Double.self) {
                            AxisValueLabel { Text("\((24 - Int(y) % 24) % 24):00") }
                        }
                    }
                }
                .frame(height: 150)
                Text("\(bars.count) of 7 nights logged. Bars show time in bed relative to local midnight.")
                let saved = bars.map(\.entry)
                if let schedule = RestSchedule(saved) {
                    Text("Across \(schedule.pairs) consecutive night pairs, bedtime shifted by \(schedule.bedMinutes) min and rise time by \(schedule.riseMinutes) min on average.")
                }
                if Set(saved.map(\.zoneID)).count > 1 || saved.contains(where: {
                    $0.interval.spansClockChange(in: TimeZone(identifier: $0.zoneID) ?? .current)
                }) {
                    Text("Time zones or clocks changed. Bar lengths show elapsed time.").foregroundStyle(Palette.sleep)
                }
            }
            .font(.footnote)
            .padding(16).background(Palette.forest, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

struct SleepDurationComparison: View {
    let asleep: TimeInterval
    let reference: TimeInterval

    var body: some View {
        let delta = Int(asleep / 60) - Int(reference / 60)
        VStack(alignment: .leading, spacing: 7) {
            let scale = max(asleep, reference)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Hours asleep").foregroundStyle(Palette.secondaryText)
                    Spacer()
                    Text((asleep / reference).formatted(.percent.precision(.fractionLength(0))))
                        .foregroundStyle(Palette.sleep).bold()
                    Text(NightWindow.displayTime(asleep)).bold()
                }
                GeometryReader { proxy in
                    Capsule().fill(LinearGradient(colors: [Palette.sleep.opacity(0.4), Palette.sleep],
                                                  startPoint: .leading, endPoint: .trailing))
                        .frame(width: proxy.size.width * asleep / scale)
                }.frame(height: 10).accessibilityHidden(true)
                GeometryReader { proxy in
                    Capsule().fill(Palette.secondaryText.opacity(0.5))
                        .frame(width: proxy.size.width * reference / scale)
                }.frame(height: 10).accessibilityHidden(true)
                HStack {
                    Text("Sleep reference").foregroundStyle(Palette.secondaryText)
                    Spacer()
                    Text(NightWindow.displayTime(reference)).bold()
                }
            }.monospacedDigit()
            if delta == 0 {
                Text("You matched your sleep reference.")
            } else {
                let difference = NightWindow.duration(Double(abs(delta)) * 60)
                Text(delta < 0 ? "You slept \(difference) less than the reference." : "You slept \(difference) more than the reference.")
            }
        }
        .font(.footnote)
        .accessibilityElement(children: .combine)
    }
}

struct SleepTimingWeek: View {
    let score: NightEstimate

    private struct Bar: Identifiable {
        let id: Int
        let start: Date
        let end: Date
        let midnight: Date
        var bed: Double { midnight.timeIntervalSince(start) / 3600 }
        var rise: Double { midnight.timeIntervalSince(end) / 3600 }
    }

    private var bars: [Bar] {
        let calendar = Calendar.current
        let anchor = calendar.startOfDay(for: score.current.period.end)
        return (score.priorSleep + [score.current]).compactMap { input in
            let midnight = calendar.startOfDay(for: input.period.end)
            guard let index = calendar.dateComponents([.day], from: anchor, to: midnight).day,
                  (-6...0).contains(index), input.continuity != nil,
                  let start = input.onset, let span = input.span,
                  start >= input.period.start, start.addingTimeInterval(span) <= input.period.end else { return nil }
            return Bar(id: index, start: start, end: start.addingTimeInterval(span), midnight: midnight)
        }
    }

    var body: some View {
        let readings = bars
        if readings.count > 1, readings.contains(where: { $0.id == 0 }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label { Text("Sleep timing").lifeCaption() } icon: { Image(systemName: "moon.stars.fill") }
                        .foregroundStyle(Palette.sleep)
                    Spacer()
                    Text("\(readings.count) of 7 nights").font(.caption).foregroundStyle(Palette.secondaryText)
                }
                let prior = readings.filter { $0.id < 0 }
                Chart {
                    if prior.count >= 3 {
                        ForEach([prior.map(\.bed), prior.map(\.rise)], id: \.self) { times in
                            let sorted = times.sorted()
                            let usual = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
                            RuleMark(y: .value("Usual time", usual))
                                .foregroundStyle(Palette.sleep.opacity(0.9))
                                .lineStyle(.init(lineWidth: 1, dash: [4, 4]))
                        }
                    }
                    ForEach(readings) { bar in
                        RectangleMark(xStart: .value("Start", Double(bar.id) - 0.28),
                                      xEnd: .value("End", Double(bar.id) + 0.28),
                                      yStart: .value("Wake", bar.rise), yEnd: .value("Onset", bar.bed))
                            .foregroundStyle((bar.id == 0 ? Palette.sleep : Palette.secondaryText.opacity(0.5)).gradient)
                            .cornerRadius(5)
                            .accessibilityLabel(bar.midnight.formatted(date: .abbreviated, time: .omitted))
                            .accessibilityValue("\(bar.start, format: .dateTime.hour().minute()) to \(bar.end, format: .dateTime.hour().minute())")
                    }
                }
                .chartXScale(domain: -6.5...0.5)
                .chartYScale(domain: -9.0...3.0)
                .chartXAxis {
                    AxisMarks(values: (-6...0).map { Double($0) }) { mark in
                        if let value = mark.as(Double.self),
                           let day = Calendar.current.date(byAdding: .day, value: Int(value), to: score.current.period.end) {
                            AxisValueLabel { Text(day, format: .dateTime.weekday(.narrow)) }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: [-8.0, -4.0, 0.0, 2.0]) { mark in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 4]))
                        if let hour = mark.as(Double.self) {
                            AxisValueLabel { Text("\((24 - Int(hour)) % 24):00") }
                        }
                    }
                }
                .frame(height: 145)
                if prior.count >= 3 {
                    Text("Dashed lines show your usual sleep and wake times across the previous \(prior.count) recorded nights.")
                        .font(.caption).foregroundStyle(Palette.secondaryText)
                }
                if let minutes = score.midpointDeviationMinutes {
                    Text("Your sleep midpoint varied by about \(minutes) min across \(score.sleepNights + 1) nights.")
                        .font(.subheadline)
                }
                if readings.contains(where: { DateInterval(start: $0.start, end: $0.end).spansClockChange(in: .current) }) {
                    Text("Clocks changed. Bars show elapsed time from midnight.").font(.footnote).foregroundStyle(Palette.secondaryText)
                }
            }.precisionPanel(tint: Palette.sleep)
        }
    }
}

struct OvernightView: View {
    let receiver: Receiver
    private var database: LiveDatabase { receiver.recorder.database }
    @Binding var offset: Int
    var plan: Binding<BedtimePlan>? = nil
    let openBand: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var coverage: [DateInterval: (through: Date, summary: WindowCoverage.Summary?)] = [:]
    @State private var mainRest: [RestWindow]? = []
    @State private var performance = false
    @Environment(\.scenePhase) private var phase
    private struct ScoreRequest: Equatable {
        let period: DateInterval
        let revision: Int
    }
    @State private var loadedScore: (request: ScoreRequest, estimate: NightEstimate)?
    @State private var estimate: RestWindow?

    var body: some View {
        NavigationStack {
            ScrollView {
                TimelineView(.periodic(from: .now, by: 60)) { clock in
                    let week = NightWindow.week(through: clock.date, including: offset)
                    if let selected = week.first(where: { $0.offset == offset }) {
                        VStack(alignment: .leading, spacing: PrecisionLayout.sectionGap) {
                            nightSelector(selected)
                            bandNight(selected)
                            let night = selected.period
                            FeatureRow(38, "Sleep stages", "chart.bar.xaxis", "Awake, REM, light and deep sleep") {
                                SleepStagesPage(context: FeatureContext(day: night.end))
                            }
                            .tint(Palette.sleep)
                            if let request = scoreRequest(selected), loadedScore?.request == request,
                               let score = loadedScore?.estimate {
                                SleepTimingWeek(score: score).privacySensitive()
                            }
                            recap(selected).precisionPanel()
                            picker(week).precisionPanel()
                            DailyHeartRate(database: database, day: night,
                                           refresh: selected.observed.end < night.end ? selected.observed.end : nil,
                                           overnight: true,
                                           showStored: !receiver.relaying && !FeatureContext(day: night.end).sample,
                                           open: openBand)
                                .id(night).id(receiver.archiveRevision)
                            Divider()
                            if let plan {
                                analysis
                                FeatureLink(.sleep, "Continuity, sleep need, stress and alarms", day: night.end)
                                Divider()
                                NavigationLink {
                                    BedtimePlanner(context: FeatureContext(day: night.end), plan: plan)
                                } label: {
                                    link("Tonight’s plan", icon: "alarm", subtitle: "Bedtime, wake alarm and travel")
                                }
                                .accessibilityLabel("Tonight’s plan")
                                Divider()
                            }
                            NavigationLink {
                                RestJournalView(receiver: receiver, night: selected.observed, openBand: openBand)
                            } label: {
                                link("Bedtimes & naps", icon: "bed.double.fill", subtitle: "Add or edit your sleep diary")
                            }
                            .accessibilityLabel("Bedtimes & naps")
                            .accessibilityHint("Log your times for a sleep diary estimate and review MG recordings")
                            diary(for: selected)
                            if plan != nil, let mainRest, !mainRest.isEmpty {
                                DiaryWeek(week: week, entries: mainRest)
                            }
                        }
                        .padding(.horizontal, PrecisionLayout.margin)
                        .padding(.vertical, 12)
                        .task(id: week) { await refresh(week) }
                    }
                }
            }
            .onAppear {
                mainRest = try? RunLog().restWindows().filter { $0.kind == .main && $0.end <= .now }
            }
            .background(Palette.night)
            .navigationTitle("Sleep")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if offset < -6 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Today") { offset = 0 }
                            .accessibilityIdentifier("night.today")
                            .accessibilityLabel("Show the night ending today")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("View band data", systemImage: "chart.xyaxis.line", action: openBand)
                        .accessibilityLabel("View band data")
                }
                if plan == nil {
                    ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                }
            }
            .sheet(item: $estimate) { entry in
                DiaryBreakdown(entry: entry)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .fullScreenCover(isPresented: $performance) {
                MetricView(metric: .sleep, receiver: receiver, offset: offset) { _ in openBand() }
            }
        }
        .environment(\.sleepPlan, plan)
    }

    private func link(_ title: String, icon: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(Palette.sleep).frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(.primary)
                Text(subtitle).font(.footnote).foregroundStyle(Palette.secondaryText)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Palette.secondaryText)
        }
        .multilineTextAlignment(.leading)
        .frame(minHeight: 48).contentShape(Rectangle())
    }

    private var analysis: some View {
        VStack(spacing: 0) {
            Button { performance = true } label: {
                link("Sleep performance", icon: "moon.stars.fill", subtitle: "Review your band’s sleep estimate")
            }
            .accessibilityLabel("Sleep performance")
            .accessibilityValue("Review your band’s sleep estimate")
        }
        .tint(Palette.sleep)
    }

    private func nightSelector(_ night: NightWindow) -> some View {
        HStack(spacing: 4) {
            Button { offset -= 1 } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Previous night")
            Text(night.period.end, format: night.offset < -6 ? .dateTime.month().day().year() : .dateTime.weekday(.wide).month().day())
                .font(.subheadline.weight(.semibold))
                .contentTransition(.opacity)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: night.offset)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Night ending \(night.period.end.formatted(date: .complete, time: .omitted))")
            Button { offset += 1 } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Next night")
            .disabled(offset >= 0)
        }
        .tint(Palette.sleep)
        .precisionSurface(tint: Palette.sleep, radius: 15)
    }

    private func scoreRequest(_ night: NightWindow) -> ScoreRequest? {
        let enabled = phase == .active && !receiver.relaying && !FeatureContext(day: night.period.end).sample
        return enabled && night.observed == night.period
            ? ScoreRequest(period: night.period, revision: receiver.archiveRevision) : nil
    }

    private func bandNight(_ night: NightWindow) -> some View {
        let request = scoreRequest(night)
        return VStack {
            if let request, let loadedScore, loadedScore.request == request,
               let start = loadedScore.estimate.current.onset, let span = loadedScore.estimate.current.span,
               let asleep = loadedScore.estimate.current.asleep {
                let score = loadedScore.estimate
                Button { performance = true } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label { Text("Estimated sleep").lifeCaption() } icon: { Image(systemName: "moon.fill") }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }.foregroundStyle(Palette.sleep)
                        let layout = typeSize >= .xxLarge
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                            : AnyLayout(HStackLayout(spacing: 12))
                        layout {
                            VStack(alignment: .leading, spacing: 5) {
                                PrecisionValue(value: NightWindow.displayTime(asleep), unit: "", size: 38)
                                    .contentTransition(reduceMotion ? .identity : .numericText())
                                Text("\(start, format: .dateTime.hour().minute()) – \(start.addingTimeInterval(span), format: .dateTime.hour().minute())")
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(Palette.secondaryText)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if let percent = score.sleep {
                                if typeSize >= .xxLarge {
                                    Text("Sleep score \(percent)%").font(.headline).foregroundStyle(Palette.sleep)
                                } else {
                                    MetricDial(metric: .sleep, summary: nil, scores: score, showsLabels: false)
                                        .frame(width: 86)
                                        .accessibilityLabel("Sleep score \(percent) percent")
                                }
                            }
                        }
                        if let reference = score.durationReference {
                            SleepDurationComparison(asleep: asleep, reference: reference)
                        } else {
                            Text("\(score.sleepNights) of 3 earlier nights available for comparison")
                        }
                        Text("Experimental · Saved on your band").font(.caption).foregroundStyle(Palette.secondaryText)
                    }
                    .font(.subheadline).multilineTextAlignment(.leading)
                    .padding(PrecisionLayout.panelInset)
                    .background {
                        FroopAtmosphere(animated: false, colors: [Palette.sleep, Palette.activity, Palette.sleep])
                            .opacity(0.65)
                            .mask(LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .trailing))
                            .clipShape(.rect(cornerRadius: PrecisionLayout.panelRadius))
                    }
                    .precisionSurface(tint: Palette.sleep)
                }.buttonStyle(.plain).privacySensitive()
            }
        }
        .task(id: request) {
            loadedScore = nil
            guard let request, let value = await database.nightEstimate(night, summary: nil, sleepOnly: true), !Task.isCancelled else { return }
            loadedScore = (request, value)
        }
    }

    private func recap(_ night: NightWindow) -> some View {
        let window = night.observed
        let diary = night.mainRest(in: mainRest ?? [])
        return VStack(alignment: .leading, spacing: 10) {
            let columns = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                      : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: 8))
            if let diary, let sleep = diary.estimatedSleep, let efficiency = diary.estimatedEfficiency {
                Label { Text("Diary estimate").lifeCaption() } icon: { Image(systemName: "moon.fill") }
                    .foregroundStyle(Palette.sleep)
                Button { estimate = diary } label: {
                    columns {
                        VStack(alignment: .leading, spacing: 3) {
                            PrecisionValue(value: NightWindow.displayTime(sleep), unit: "", size: 40)
                            Text("Time asleep").foregroundStyle(Palette.secondaryText)
                        }
                        if !typeSize.isAccessibilitySize { Spacer() }
                        VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                            PrecisionValue(value: efficiency.formatted(.percent.precision(.fractionLength(0...1))), unit: "", size: 26)
                            HStack(spacing: 4) {
                                Text("Efficiency")
                                Image(systemName: "chevron.right").font(.caption.bold())
                            }
                            .foregroundStyle(Palette.secondaryText)
                        }
                    }
                    .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sleep.diaryEstimate")
                .accessibilityHint("See how Froop calculated your diary estimate")
                Divider().padding(.vertical, 4)
            }
            columns {
                Label { Text("Heart rate").lifeCaption() } icon: { Image(systemName: "waveform.path.ecg") }
                    .foregroundStyle(Palette.sleep)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text("\(night.period.clockTime(window.start)) – \(night.period.clockTime(window.end))")
                    .font(.caption.monospacedDigit()).foregroundStyle(Palette.secondaryText)
            }
            if let entry = current(night) {
                if let summary = entry.summary {
                    if summary.seconds > 0 {
                        columns {
                            duration("Recorded on iPhone", summary.seconds)
                            duration("Time missing", summary.missing)
                        }
                        Capsule().fill(Palette.sleep.opacity(0.13))
                            .overlay(alignment: .leading) {
                                GeometryReader { proxy in
                                    Capsule().fill(Palette.sleep.gradient)
                                        .frame(width: proxy.size.width * min(1, summary.seconds / max(1, window.duration)))
                                }
                            }
                            .frame(height: 8).accessibilityHidden(true)
                    } else {
                        Text("No continuous iPhone recording").font(.headline)
                    }
                    if summary.seconds == 0 || summary.overlap || summary.longestGap == nil {
                        Text(interpretation(summary)).font(.subheadline).foregroundStyle(Palette.secondaryText)
                    }
                    if let gap = summary.longestGap {
                        Text("Longest break · \(NightWindow.displayTime(gap.duration))")
                            .font(.footnote.weight(.medium)).foregroundStyle(Palette.sleep)
                    }
                } else {
                    Text("Coverage unavailable. Check the recording times in Band data.")
                }
            } else {
                ProgressView("Checking overnight readings…")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func duration(_ label: String, _ seconds: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(Palette.secondaryText)
            PrecisionValue(value: NightWindow.displayTime(seconds), unit: "", size: 28)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func interpretation(_ summary: WindowCoverage.Summary) -> String {
        if summary.seconds == 0 {
            return offset == 0 ? "Before bed, check that your iPhone is recording in Live."
                : "Review your diary below or add your bedtime."
        }
        if summary.overlap { return "Recordings overlap. Froop counts each stretch of time once." }
        if let low = summary.lowest {
            return "Your lowest complete 15-minute block started at \(low.start.workoutTime(showDate: false)) and averaged \(Int(low.average.rounded())) bpm."
        }
        return "No complete 15-minute block was available for comparison."
    }

    @ViewBuilder private func diary(for night: NightWindow) -> some View {
        if let mainRest {
            if let entry = night.mainRest(in: mainRest), entry.estimatedSleep != nil {
                Text("Your diary estimate comes from the times you entered. MG coverage alone can’t identify sleep or stages.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            } else {
                Text("Log when you fell asleep and minutes awake for a diary estimate.")
                    .font(.subheadline).foregroundStyle(Palette.secondaryText)
            }
        } else {
            Text("Sleep diary unavailable. Unlock your iPhone and reopen Sleep.")
                .font(.subheadline).foregroundStyle(Palette.secondaryText)
        }
    }

    private func current(_ night: NightWindow) -> (through: Date, summary: WindowCoverage.Summary?)? {
        guard let value = coverage[night.period], value.through == night.observed.end else { return nil }
        return value
    }

    private func refresh(_ week: [NightWindow]) async {
        let visible = Set(week.map(\.period))
        coverage = coverage.filter { visible.contains($0.key) }
        for night in week.reversed() where coverage[night.period]?.through != night.observed.end {
            guard !Task.isCancelled else { return }
            let value = try? await database.windowCoverage(in: night.observed, includeIntervals: false)
            guard !Task.isCancelled else { return }
            coverage[night.period] = (night.observed.end, value)
        }
    }

    private func picker(_ week: [NightWindow]) -> some View {
        let showLows = week.contains { current($0)?.summary?.lowest != nil }
        return VStack(alignment: .leading, spacing: 4) {
            Text("Overnight recordings").font(.headline)
            Text("On iPhone · 10 PM to 8 AM").font(.caption).foregroundStyle(Palette.secondaryText)
            nightButtons(week, showLows: showLows)
            if showLows && !typeSize.isAccessibilitySize {
                Text("Lowest 15-minute averages · bpm")
                    .font(.caption.weight(.medium)).foregroundStyle(Palette.sleep)
                    .accessibilityHidden(true)
            }
        }
    }

    private func nightButtons(_ week: [NightWindow], showLows: Bool) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 0))
        let scale = 76 / (week.map(\.period.duration).max() ?? 36000)
        return layout {
            ForEach(week, id: \.period) { night in
                let selected = offset == night.offset
                let date = night.period.end
                let entry = current(night)
                let time = entry?.summary?.seconds
                let loaded = entry != nil
                let low = entry?.summary?.lowest.map { String(Int($0.average.rounded())) }
                let detail = low.map { "Lowest 15-minute average · \($0) bpm" } ?? "No complete average"
                let value = time.map(NightWindow.duration) ?? (loaded ? "Unavailable" : "Loading")
                Button {
                    offset = night.offset
                } label: {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading) {
                            Text(date.formatted(.dateTime.weekday().month().day())).bold()
                            Text(value).foregroundStyle(Palette.secondaryText)
                            if showLows, time != nil {
                                Text(detail).foregroundStyle(Palette.sleep)
                            }
                        }
                        .padding(.trailing, 50)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(8)
                        .contentShape(Rectangle())
                        .overlay(alignment: .trailing) {
                            if selected { Image(systemName: "checkmark").padding(.trailing, 8) }
                        }
                    } else {
                        VStack(spacing: 6) {
                            ZStack(alignment: .bottom) {
                                Capsule().fill(Palette.upper).frame(height: night.observed.duration * scale)
                                if let time {
                                    Capsule().fill(selected ? Palette.sleep : Palette.sleep.opacity(0.60))
                                        .frame(height: time * scale)
                                } else if loaded {
                                    Image(systemName: "exclamationmark").font(.caption2).padding(.bottom, 4)
                                }
                            }
                            .frame(width: 14, height: 76, alignment: .bottom)
                            Text(date.formatted(.dateTime.weekday(.narrow)))
                                .font(.caption.weight(.medium)).foregroundStyle(Palette.secondaryText)
                            Text(date.formatted(.dateTime.day()))
                                .font(.subheadline.bold().monospacedDigit())
                                .foregroundStyle(selected ? Palette.night : Color.primary)
                                .frame(minWidth: 32, minHeight: 32)
                                .background(selected ? Palette.sleep : .clear, in: Circle())
                            if showLows {
                                Text(low ?? "—")
                                    .font(.subheadline.bold().monospacedDigit())
                                    .lineLimit(1).minimumScaleFactor(0.6)
                                    .foregroundStyle(low == nil ? Color.secondary : Palette.sleep)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Night ending \(date.formatted(.dateTime.weekday(.wide).month().day()))")
                .accessibilityIdentifier("night.\(night.offset)")
                .accessibilityValue(showLows && time != nil ? "\(value). \(detail)" : value)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityHint("Show recording details for this morning")
            }
        }
    }
}
