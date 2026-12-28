import Charts
import SwiftUI

struct HomeView: View {
    let receiver: Receiver
    @Binding var tab: PulseTab
    @Binding var healthPath: [HealthOverview.Page]
    @State private var showSleep = false
    @Binding var sleepOffset: Int
    @Binding var activityOffset: Int
    @Binding var showStrain: Bool
    @Binding var prepareWorkout: Bool
    @State private var coach = false
    @State private var calibration = false
    @State private var pinned = false
    @Namespace private var scores
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var journalDay: JournalDay?
    @State private var calendarOpen = false
    @State private var loggedDays: Set<Date>?
    @State private var timelineItem: ActivityDay.Event?
    @State private var overnight: (window: DateInterval, revision: Int, summary: WindowCoverage.Summary?, scores: NightEstimate?)?
    @State private var daytime: (window: DateInterval, revision: Int, maximum: Int?, summary: WindowCoverage.Summary)?

    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var offset: Int
    @State private var layout: HomeLayout?
    @State private var customizing = false
    @State private var history: [RunRecord] = []
    @State private var rests: [RestWindow]?
    @State private var failed = false
    @State private var editingZones = false
    @State private var zoneRevision = 0
    @State private var review: WorkoutReview?

    private struct JournalDay: Identifiable {
        let id: Date
    }

    private struct WorkoutReview: Identifiable {
        let interval: DateInterval
        let sport: WorkoutSport
        var id: Date { interval.start }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                TimelineView(.periodic(from: .now, by: 60)) { clock in
                    let date = Calendar.current.date(byAdding: .day, value: offset, to: clock.date) ?? clock.date
                    let day = ActivityDay(date: date, records: history)
                    let night = NightWindow(offset: offset, through: clock.date)
                    let window = BandReceiptPeriod.interval(day: date, now: clock.date, overnight: false)
                    let revision = receiver.archiveRevision
                    let active = phase == .active && tab == .today && layout?.hideMetrics == false
                    let showInputs = active && !receiver.relaying && !FeatureContext(day: date).sample
                    let maximum = receiver.strainMaximum
                    let daily = showInputs && daytime?.maximum == maximum && daytime?.window == window && daytime?.revision == revision ? daytime?.summary : nil
                    let loadedNight = showInputs && overnight?.window == night?.observed && overnight?.revision == revision ? overnight : nil
                    let nightly = loadedNight?.summary
                    VStack(alignment: .leading, spacing: PrecisionLayout.sectionGap) {
                        header(date, today: clock.date)
                        if layout?.hideMetrics == false {
                            overview(night: nightly, day: daily, scores: loadedNight?.scores)
                                .task(id: showInputs ? night?.observed : nil) {
                                    guard showInputs, let night else { overnight = nil; return }
                                    let summary = try? await receiver.recorder.database.overnightCoverage(in: night.observed)
                                    let scores = await receiver.recorder.database.nightEstimate(night, summary: summary)
                                    guard !Task.isCancelled else { return }
                                    overnight = (night.observed, revision, summary, scores)
                                }
                                .task(id: showInputs ? window : nil) {
                                    guard showInputs, let window else { daytime = nil; return }
                                    let summary = try? await receiver.recorder.database.dailyCoverage(
                                        in: window, zones: try? RunLog().zones(), reviewRises: true, maximum: maximum)
                                    guard !Task.isCancelled else { return }
                                    daytime = summary.map { (window, revision, maximum, $0) }
                                }
                                .id([revision, zoneRevision, maximum ?? 0])
                            if active, layout?.visible.contains(.activity) == true {
                                DailyActivityStrip(date: date, day: day, records: history, failed: failed, openActivity: openActivity, receiver: receiver)
                            }
                            if offset == 0, showInputs {
                                CoachTodayCard { coach = true }
                            }
                        } else if layout != nil {
                            Button { customizing = true } label: {
                                Label("Metrics hidden on Today", systemImage: "eye.slash")
                                    .font(.subheadline).frame(minHeight: 44)
                            }
                        } else if phase == .active {
                            Button("Can’t load dashboard settings. Try again", action: refresh)
                                .frame(minHeight: 44)
                        }
                        if receiver.recorder.failure != nil || layout?.hideMetrics != false {
                            connection()
                        }
                        if layout?.hideMetrics != false {
                            Button { showSleep = true } label: {
                                Label("Sleep", systemImage: "moon.fill")
                                    .font(.headline).foregroundStyle(Palette.sleep)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .precisionSurface(tint: Palette.sleep)
                            }
                            .accessibilityHint("Open bedtimes, naps and MG recordings")
                        }
                        if phase == .active, tab == .today, let layout,
                           let interval = Calendar.current.dateInterval(of: .day, for: date) {
                            ForEach(layout.visible, id: \.self) { card in
                                switch card {
                                case .summary: lastNight(night, seconds: nightly?.seconds, scores: loadedNight?.scores)
                                case .vitals: vitals(loadedNight?.scores)
                                case .activity: activity(day, date: date)
                                case .insights: insight(day, date: date)
                                case .stress:
                                    StressCard(receiver: receiver, date: date, active: showInputs) { health(.stress(offset)) }
                                        .id(revision)
                                case .balance:
                                    StrainRecoveryCard(today: clock.date, offset: $offset, daySignal: daily, nightSignal: nightly, scores: loadedNight?.scores)
                                case .heartRate:
                                    if offset == 0, receiver.recorder.failure == nil {
                                        connection(compact: !receiver.active && (daily?.seconds ?? 0) > 0)
                                    }
                                    DailyHeartRate(database: receiver.recorder.database, day: interval,
                                                   refresh: window?.end == interval.end ? nil : window?.end,
                                                   history: failed || receiver.run != nil ? nil : history,
                                                   review: { interval, sport in
                                                       review = WorkoutReview(interval: interval, sport: sport)
                                                   }, compact: true, showStored: showInputs, homeCoverage: daily) {
                                        health(.heartRate(offset))
                                    }
                                    .id(interval)
                                    .id([zoneRevision, revision])
                                case .shortcuts: shortcuts(date)
                                case .myDay: journal(day, date: date, signal: daily)
                                case .streak:
                                    if clock.date > interval.start {
                                        RecordingStreakCard(database: receiver.recorder.database, includeBand: showInputs,
                                                                cutoff: min(clock.date, interval.end))
                                            .id(interval)
                                            .id(showInputs)
                                            .id(revision)
                                    }
                                }
                            }
                        }
                        if layout?.hideMetrics == false {
                            FeatureLink(.today, "Check-ins, meals and weekly goals", day: date)
                            cardHeader
                        }
                    }
                    .padding(.horizontal, PrecisionLayout.margin)
                    .padding(.bottom, 28)
                }
            }
            .overlay(alignment: .top) {
                if pinned, layout?.hideMetrics == false, !typeSize.isAccessibilitySize {
                    MetricStrip(space: scores, compact: true, select: openMetric)
                        .pulseGlass(in: Capsule())
                        .padding(.horizontal, 12).padding(.vertical, 3)
                        .background {
                            LinearGradient(stops: [
                                .init(color: Palette.night, location: 0.54),
                                .init(color: .clear, location: 1)
                            ], startPoint: .top, endPoint: .bottom)
                            .ignoresSafeArea(edges: .top)
                        }
                        .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -12)))
                }
            }
            .background { LifeBackdrop() }
            .fullScreenCover(isPresented: $calibration) {
                CalibrationView(offset: offset) { tab = .health }
                    .pulseDetail("calibration", in: scores, reduceMotion: reduceMotion)
            }
            .sheet(isPresented: $coach) {
                CoachView()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $calendarOpen) {
                DashboardCalendar(offset: $offset, revision: receiver.archiveRevision,
                                  database: phase == .active && layout?.hideMetrics == false &&
                                  !receiver.relaying && !FeatureContext(day: .now).sample ? receiver.recorder.database : nil)
                    .presentationDetents([.height(710), .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $customizing, onDismiss: refresh) {
                HomeLayoutEditor(layout: layout) { layout = $0 }
            }
            .sheet(isPresented: $showSleep, onDismiss: refresh) {
                if phase == .active {
                    OvernightView(receiver: receiver, offset: $offset, openBand: openBand)
                        .id(receiver.recorder.recoveryRevision)
                        .privacySensitive()
                }
            }
            .sheet(isPresented: $editingZones, onDismiss: { zoneRevision += 1 }) { HeartZoneEditor(log: RunLog()) }
            .sheet(item: $journalDay, onDismiss: refresh) { day in
                BehaviorJournalView(log: RunLog(), initialDate: day.id)
            }
            .sheet(item: $timelineItem, onDismiss: refresh) { event in
                switch event {
                case .workout(let record):
                    WorkoutDetail(receiver: receiver, record: record)
                case .rest(let entry):
                    NavigationStack {
                        RestDetail(receiver: receiver, entry: rests?.first { $0.id == entry.id } ?? entry, openBand: {
                            timelineItem = nil
                            openBand()
                        }) { updated in
                            rests = updated
                            if !updated.contains(where: { $0.id == entry.id }) { timelineItem = nil }
                        }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Done") { timelineItem = nil } }
                        }
                    }
                    .privacySensitive()
                    .opacity(phase == .active ? 1 : 0)
                    .accessibilityHidden(phase != .active)
                }
            }
            .sheet(item: $review, onDismiss: refresh) { selection in
                RecordedRunView(receiver: receiver, log: RunLog(), sport: selection.sport,
                                initialInterval: selection.interval)
            }
        }
        .onAppear(perform: refresh)
        .onDisappear {
            layout = nil
            loggedDays = nil
            history = []
            rests = nil
            overnight = nil
            daytime = nil
        }
        .onChange(of: phase) { _, next in
            if next == .active && tab == .today { refresh() }
            if next == .background { timelineItem = nil }
            if next != .active {
                customizing = false
                calendarOpen = false
                loggedDays = nil
                layout = nil
                pinned = false
                showSleep = false
                overnight = nil
                daytime = nil
                editingZones = false
                review = nil
                history = []
                rests = nil
            }
        }
    }

    private func openBand() {
        showSleep = false
        tab = .band
    }

    private func refresh() {
        guard phase == .active else { return }
        layout = try? HomeLayout.read(from: RunLog())
        if layout?.visible.contains(.myDay) == true, let journal = try? RunLog().journal() {
            loggedDays = Set(journal.loggedDays)
        } else {
            loggedDays = nil
        }
        rests = try? RunLog().restWindows()
        do {
            history = try RunLog().read()
            failed = false
        } catch {
            history = []
            failed = true
        }
    }

    private func health(_ page: HealthOverview.Page) {
        healthPath = [page]
        tab = .health
    }

    private func openMetric(_ metric: DailyMetric) {
        switch metric {
        case .sleep:
            sleepOffset = offset
            tab = .sleep
        case .recovery:
            health(.recovery(offset))
        case .strain:
            activityOffset = offset
            showStrain = true
            tab = .activity
        }
    }

    private func openActivity() {
        activityOffset = offset
        tab = .activity
    }

    private func title(for date: Date) -> String {
        if offset == -1 { return "Yesterday" }
        if offset != 0 { return date.formatted(.dateTime.weekday(.wide)) }
        guard layout?.hideMetrics == false, let name = layout?.displayName, !name.isEmpty else { return "Today" }
        return "Hi, \(name)"
    }

    private func header(_ date: Date, today: Date) -> some View {
        let stack = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                : AnyLayout(HStackLayout(spacing: 0))
        return stack {
            Menu {
                ControlGroup {
                    Button("Previous day", systemImage: "chevron.left") { offset -= 1 }
                        .disabled(Calendar.current.startOfDay(for: date) <= .distantPast)
                    Button("Next day", systemImage: "chevron.right") { offset += 1 }.disabled(offset == 0)
                }
                Button("Open calendar", systemImage: "calendar") { calendarOpen = true }
                    .accessibilityIdentifier("home.calendar")
                if offset < -6 {
                    Button("Today", systemImage: "arrow.uturn.backward") { offset = 0 }
                        .accessibilityIdentifier("home.day.0")
                }
                ForEach(NightWindow.offsets(including: offset).reversed(), id: \.self) { value in
                    let day = Calendar.current.date(byAdding: .day, value: value, to: today) ?? today
                    let name = value == 0 ? "Today" : day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
                    Button { offset = value } label: {
                        if value == offset { Label(name, systemImage: "checkmark") } else { Text(name) }
                    }
                    .accessibilityIdentifier("home.day.\(value)")
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(title(for: date))
                            .font(.title.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
                        Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    Text(date, format: offset < -6 ? .dateTime.month().day().year() : .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .accessibilityLabel("Choose day").accessibilityValue(date.formatted(date: .complete, time: .omitted))
            HStack(spacing: 3) {
                Button { calendarOpen = true } label: {
                    Image(systemName: "calendar").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Review a date")
                .accessibilityIdentifier("home.reviewDate")
                Button { customizing = true } label: {
                    Image(systemName: "person.crop.circle").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Customize Today").accessibilityHint("Edit your profile, appearance and privacy")
                Menu {
                    Button("Activity", systemImage: "figure.run", action: openActivity)
                    Button("Heart rate zones", systemImage: "chart.bar.fill") { editingZones = true }
                    Button("Froop Coach", systemImage: "sparkles") { coach = true }
                    Button("Bedtimes and naps", systemImage: "moon") { showSleep = true }
                    Button("Journal", systemImage: "book.closed") { journalDay = JournalDay(id: date) }
                } label: {
                    Image(systemName: "plus").font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Log an activity or habit")
                TimelineView(.periodic(from: .now, by: 1)) { clock in
                    let visible = layout?.hideMetrics == false && offset == 0
                    let level = visible ? receiver.batterySource.recentLevel(at: clock.date) : nil
                    let fresh = receiver.active && !receiver.relaying && receiver.session.current(at: .now) != nil
                    let state = fresh ? "Live" : receiver.active ? "Waiting" : "Offline"
                    Button { tab = .live } label: {
                        VStack(spacing: 1) {
                            if let level {
                                Text("\(level)%").font(.caption.bold()).monospacedDigit()
                            } else {
                                Image(systemName: "sensor.tag.radiowaves.forward")
                            }
                            if visible {
                                Text(state).font(.caption2.weight(.medium))
                                    .foregroundStyle(fresh ? Palette.action : Color.secondary)
                            }
                        }
                        .lineLimit(1).minimumScaleFactor(0.74)
                        .frame(width: 51, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("MG connection")
                    .accessibilityValue(visible ? state + (level.map { ", battery \($0) percent" } ?? "") : "Open Live")
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(.horizontal, 3)
            .pulseGlass(in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 8).padding(.bottom, 6)
    }

    private func overview(night: WindowCoverage.Summary?, day: WindowCoverage.Summary?, scores: NightEstimate?) -> some View {
        let recorded = (night?.seconds ?? 0) > 0 || (day?.seconds ?? 0) > 0
        return VStack(spacing: 10) {
            MetricStrip(space: self.scores, night: recorded ? night : nil, day: recorded ? day : nil, scores: scores, obscured: pinned && !typeSize.isAccessibilitySize, select: openMetric)
                .accessibilityHidden(pinned && !typeSize.isAccessibilitySize)
                .onGeometryChange(for: Bool.self) { geometry in
                    geometry.frame(in: .scrollView).minY <= -8
                } action: { visible in
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { pinned = visible }
                }
            if day?.loadProfile?.recordedStrain != nil {
                Text((day?.storedSeconds ?? 0) > 0 ? "Experimental · Strain includes band history · 0–21" : "Experimental · Recorded strain · 0–21")
                    .font(.caption).foregroundStyle(Palette.secondaryText)
                    .multilineTextAlignment(.center)
            } else {
                if scores?.sleep != nil || scores?.recovery != nil {
                    Text("Experimental scores").font(.caption).foregroundStyle(Palette.secondaryText)
                }
                Button { calibration = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "circle.dashed")
                        Text("What unlocks my scores?")
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                    }.font(.footnote.weight(.medium)).foregroundStyle(Palette.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 6)
        .background { FroopAtmosphere(animated: tab == .today && !pinned).padding(.horizontal, -PrecisionLayout.margin) }
    }

    private var cardHeader: some View {
        HStack {
            Text("Dashboard").lifeCaption().foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { customizing = true } label: {
                Text("Customize").lifeCaption().foregroundStyle(Palette.activity).frame(minHeight: 44)
            }
            .accessibilityLabel("Edit dashboard cards")
        }
    }

    private func lastNight(_ night: NightWindow?, seconds: TimeInterval?, scores: NightEstimate?) -> some View {
        let diary = night.flatMap { $0.mainRest(in: rests ?? []) }
        return LastNightCard(title: offset == 0 ? "Last night" : "Overnight", coverage: seconds, diary: diary, scores: scores) { openMetric(.sleep) }
                .precisionPanel(tint: Palette.sleep)
                .accessibilityIdentifier("Night coverage")
    }

    private func comparison(_ title: String, icon: String, value: Double, typical: Double?, unit: String) -> some View {
        let current = Int(value.rounded())
        return HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 22).foregroundStyle(Palette.secondaryText)
            Text(title).font(.subheadline.weight(.medium))
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 4) {
                    Text("\(current) \(unit)").font(.headline)
                    if let typical {
                        let delta = current - Int(typical.rounded())
                        Image(systemName: delta == 0 ? "equal" : delta > 0 ? "arrow.up.right" : "arrow.down.right")
                            .font(.caption.bold()).foregroundStyle(Palette.activity).accessibilityHidden(true)
                    }
                }
                if let typical {
                    Text("Usual \(Int(typical.rounded())) \(unit)").font(.caption).foregroundStyle(Palette.secondaryText)
                }
            }.monospacedDigit()
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private func vitals(_ score: NightEstimate?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let score, score.current.hasPulse, let hrv = score.current.variability, let low = score.current.lowBPM {
                VStack(spacing: 8) {
                    comparison("Overnight HRV", icon: "waveform.path.ecg", value: hrv, typical: score.usualVariability, unit: "ms")
                    Divider()
                    comparison("Overnight low", icon: "heart", value: low, typical: score.usualBPM, unit: "bpm")
                    if score.usualBPM != nil {
                        Text("Experimental · Compared with your median across \(score.pulseNights) previous nights.")
                            .font(.caption).foregroundStyle(Palette.secondaryText).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.precisionPanel(tint: Palette.pulse).privacySensitive()
            }
            Button { health(.monitor(offset)) } label: {
                HStack(spacing: 14) {
                    Image(systemName: "heart.text.square").font(.title2).foregroundStyle(Palette.action)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Health Monitor").font(.headline)
                        Text(FeatureContext(day: .now).sample ? "Compare sample readings with personal ranges." : "See last night’s readings.")
                            .font(.subheadline).foregroundStyle(Palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Palette.secondaryText)
                }
                .multilineTextAlignment(.leading).padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("home.vitals")
        }
    }

    private func activity(_ day: ActivityDay, date: Date) -> some View {
        let meters = day.runs.compactMap { $0.route?.distanceMeters }.reduce(0, +)
        let active = day.runs.reduce(0) { $0 + $1.seconds }
        return VStack(alignment: .leading, spacing: 14) {
            Button(action: openActivity) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("Workout details", systemImage: "figure.walk").font(.headline)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    if failed {
                        Text("Open Activity to retry loading your workouts.").foregroundStyle(.secondary)
                    } else {
                        LabeledContent("Workout time", value: active > 0 ? NightWindow.duration(active) : "--")
                        LabeledContent("Heart rate recorded", value: day.seconds > 0 ? NightWindow.duration(day.seconds) : "--")
                        LabeledContent("Peak heart rate", value: day.peak.map { "\($0) bpm" } ?? "--")
                        LabeledContent("Phone GPS", value: meters > 0 ? Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road)) : "--")
                        Text("Workout totals include saved sessions only.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }.contentShape(Rectangle())
            }
            Divider()
            BandStepLink(day: date)
        }
        .font(.subheadline).monospacedDigit().multilineTextAlignment(.leading)
        .precisionPanel(tint: Palette.activity)
        .buttonStyle(.plain)
    }

    private func insight(_ day: ActivityDay, date: Date) -> some View {
        let active = day.runs.reduce(0) { $0 + $1.seconds }
        let reviewing = !failed && active > 0
        let evening = offset < 0 || Calendar.current.component(.hour, from: date) >= 18
        return VStack(alignment: .leading, spacing: 12) {
            if offset == 0, !failed, let week = ActivityDay.weekProgress(through: date, records: history) {
                VStack(alignment: .leading, spacing: 10) {
                    Button { customizing = true } label: {
                        HStack {
                            Text("My plan").font(.headline)
                            Spacer()
                            Text(layout?.weeklyWorkoutDays == nil ? "Set a goal" : "Edit")
                                .font(.subheadline.bold()).foregroundStyle(Palette.activity)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if let goal = layout?.weeklyWorkoutDays {
                        ProgressView(value: Double(min(week.days, goal)), total: Double(goal))
                            .tint(Palette.activity)
                            .accessibilityLabel("Weekly workout days").accessibilityValue("\(week.days) of \(goal)")
                        Text("\(week.days) of \(goal) workout days · \(week.daysLeft) days left including today")
                            .font(.subheadline.weight(.medium)).monospacedDigit()
                    }
                    Text("Each day with a saved workout counts once, even if you train twice.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .precisionPanel(tint: Palette.activity)
            }
            Button { if reviewing { openActivity() } else { tab = .band } } label: {
                HStack(alignment: .top, spacing: 12) {
                    PulseBadge()
                    VStack(alignment: .leading, spacing: 7) {
                        Text(evening ? "Day in review" : "Daily insight").lifeCaption().foregroundStyle(Palette.action)
                        if reviewing {
                            Text("Your band tracked your heart rate for \(NightWindow.duration(day.seconds)) of \(NightWindow.duration(active)) in your workouts. \(active - day.seconds >= 1 ? "Time without readings won’t count toward your zones." : "See your zones in Activity.")")
                        } else {
                            Text("See when your band recorded your heart rate and where there were gaps.")
                        }
                    }
                    .font(.subheadline).multilineTextAlignment(.leading)
                }
                .precisionPanel(tint: Palette.action)
            }
            .buttonStyle(.plain)
            if evening {
                Button("Reflect in your journal", systemImage: "book.closed") {
                    journalDay = JournalDay(id: date)
                }
                .frame(minHeight: 44)
            }
            CalibrationShortcut(day: date) { calibration = true }
                .pulseSource("calibration", in: scores)
            Button("Froop Coach", systemImage: "sparkles") { coach = true }
                .font(.footnote.bold()).frame(minHeight: 44)
        }
    }

    private func connection(compact: Bool = false) -> some View {
        let inline = compact && typeSize < .xxLarge
        let flow = inline ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 0))
        return flow {
            if inline {
                Button {
                    if !receiver.active { receiver.scan() }
                    tab = .live
                } label: {
                    Label("Find my MG", systemImage: "waveform.path.ecg")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.action)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityHint("Connect for live heart rate")
            }
            if layout?.hideMetrics == false, offset == 0 {
                HStack {
                    if !inline && !typeSize.isAccessibilitySize {
                        Label { Text("Heart rate").lifeCaption() } icon: { Image(systemName: "heart.fill").foregroundStyle(Palette.heart) }
                        Spacer()
                    }
                    Button { health(.trends) } label: {
                        Label(typeSize.isAccessibilitySize ? "Heart rate trends" : "Trends", systemImage: "chart.xyaxis.line")
                            .font(.caption.weight(.semibold)).foregroundStyle(Palette.secondaryText)
                            .frame(minHeight: 44)
                    }
                    .accessibilityLabel("Heart rate trends")
                }.layoutPriority(inline ? 1 : 0)
            }
            if !inline {
                TimelineView(.animation(minimumInterval: 0.5, paused: !receiver.session.hasNotifications)) { _ in
                    let now = ContinuousClock.now
                    let showDetails = layout?.hideMetrics == false && offset == 0 && !receiver.relaying
                    let status = showDetails ? "Open Live for device details" : "Open Live"
                    if receiver.recorder.failure != nil {
                        connectionButton("Recording stopped", detail: "Open Live to resume")
                    } else if !receiver.active {
                        connectionButton("Find my MG", detail: "Connect for live heart rate.")
                    } else if let sample = receiver.session.current(at: now) {
                        let title = receiver.recorder.recording ? "Recording from MG" : "Live session"
                        let detail = receiver.recorder.recording && showDetails ? "Saving readings on this iPhone" : status
                        connectionButton(title, detail: detail, bpm: showDetails ? sample.bpm : nil, now: now)
                    } else {
                        connectionButton(receiver.session.hasNotifications ? "Signal paused" : "Connecting to MG", detail: status)
                    }
                }
            }
        }
        .padding(.horizontal, PrecisionLayout.panelInset)
        .padding(.vertical, inline ? 2 : PrecisionLayout.panelInset)
        .precisionSurface(tint: inline ? Palette.action : Palette.heart)
    }

    private func connectionButton(_ title: String, detail: String, bpm: UInt16? = nil,
                                  now: ContinuousClock.Instant = .now) -> some View {
        let failed = receiver.recorder.failure != nil
        return Button {
            if bpm != nil {
                health(.heartRate(0))
            } else {
                if !receiver.active { receiver.scan() }
                tab = .live
            }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                if let bpm {
                    let stack = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                    stack {
                        PrecisionValue(value: String(bpm), unit: "bpm", size: 50)
                            .contentTransition(.numericText(value: Double(bpm)))
                            .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: bpm)
                            .accessibilityLabel("\(bpm) beats per minute")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 6) {
                            Text(receiver.recorder.recording ? "Recording" : "Live · MG")
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }
                        .font(.subheadline.weight(.medium)).foregroundStyle(Palette.secondaryText)
                    }
                    HeartRateTrace(session: receiver.session, now: now)
                } else {
                    HStack(spacing: 12) {
                        if !typeSize.isAccessibilitySize {
                            Image(systemName: failed ? "exclamationmark.triangle" : "waveform.path.ecg")
                                .font(.title3).foregroundStyle(failed ? Color.orange : Palette.action)
                                .frame(width: 42, height: 42)
                                .background(Color.primary.opacity(0.065), in: Circle())
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(title).font(.headline)
                            Text(detail).font(.footnote).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(title)
                    .accessibilityValue(detail)
                }
            }
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func shortcuts(_ date: Date) -> some View {
        let current = offset == 0 && layout?.hideMetrics == false
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button {
                prepareWorkout = current
                openActivity()
            } label: {
                HStack {
                    Label(!current ? "Activities" : receiver.run == nil ? "Start workout" : "View workout",
                          systemImage: "figure.run")
                    Spacer()
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
                .padding(.horizontal, 18).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(Palette.action)
                .background(LinearGradient(colors: [Palette.action.opacity(0.19), Palette.action.opacity(0.055)],
                                           startPoint: .leading, endPoint: .trailing), in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.action.opacity(0.32)))
            }
            .accessibilityIdentifier("home.workout")
            Button { journalDay = JournalDay(id: date) } label: {
                Image(systemName: "book.closed").font(.title3)
                    .frame(width: 52, height: 52)
                    .pulseGlass(in: Circle(), interactive: true)
            }
            .accessibilityLabel("Log journal")
        }
        .font(.headline).buttonStyle(.plain)
    }

    private func journal(_ day: ActivityDay, date: Date, signal: WindowCoverage.Summary?) -> some View {
        let entries = day.timeline(on: date, rests: rests ?? [], through: .now)
        let hasJournal = loggedDays?.contains(Calendar.current.startOfDay(for: date))
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("My day").font(.title2.bold())
                Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .font(.subheadline).foregroundStyle(Palette.secondaryText)
                Spacer()
                Button(action: openActivity) {
                    Image(systemName: "plus.circle.fill").font(.title2).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Open workout timer")
            }
            VStack(spacing: 0) {
                if failed || rests == nil || hasJournal == nil {
                    Button("Retry loading timeline", action: refresh).frame(minHeight: 44)
                }
                ForEach(Array(entries.enumerated()), id: \.element.id) { position, entry in
                    switch entry {
                    case .workout(let item):
                        Button { timelineItem = entry } label: {
                            row(item.sport.title, detail: "\(item.start.workoutTime(showDate: false)) · \(item.source == .timer ? "Timer" : "MG recording")",
                                icon: item.sport.symbol, color: Palette.activity, seconds: item.seconds)
                        }
                        .accessibilityIdentifier("home.record.workout.\(position)")
                    case .rest(let rest):
                        Button { timelineItem = entry } label: {
                            row(rest.kind == .main ? "Main rest" : "Nap",
                                detail: "Woke \(rest.end.workoutTime(showDate: false))",
                                icon: rest.kind == .main ? "moon.fill" : "sun.max.fill", color: Palette.sleep,
                                seconds: rest.estimatedSleep, diary: true)
                        }
                        .accessibilityIdentifier("home.record.\(rest.kind == .main ? "rest" : "nap").\(position)")
                    }
                    Divider()
                }
                if entries.isEmpty && !failed && rests != nil {
                    Text("No workouts or wake-up times logged for this day.")
                        .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 12)
                }
                if let signal, let peak = signal.peak {
                    Button { health(.heartRate(offset)) } label: {
                        let time = peak.start.workoutTime(showDate: false)
                        let rate = Int(peak.average.rounded())
                        if let change = signal.changeDescription {
                            row("Heart rate · " + change,
                                detail: "Last full 15 minutes compared with the first. Your highest 15-minute average was \(rate) bpm at \(time).",
                                icon: "heart.fill", color: Palette.heart, seconds: nil)
                        } else {
                            row("15-minute average", detail: "\(rate) bpm from \(time)",
                                icon: "heart.fill", color: Palette.heart, seconds: nil)
                        }
                    }
                    .accessibilityIdentifier("home.day.heartRate")
                    Divider()
                }
                // A journal entry has a civil date but no event time. Keep it out of the timed rows.
                Button { journalDay = JournalDay(id: date) } label: {
                    row("Journal", detail: hasJournal == true ? "Entry saved · Review answers" : "Daily habits and custom questions",
                        icon: hasJournal == true ? "checkmark.circle.fill" : "book.closed.fill", color: Palette.action, seconds: nil)
                }
                .accessibilityHint("Review or log behaviors for the selected date")
                .accessibilityIdentifier("home.journal")
                if offset == 0 {
                    Divider()
                    Button(action: openActivity) {
                        row(receiver.run == nil ? "Start activity" : "Return to workout",
                            detail: receiver.run?.sport.title ?? "Choose your workout",
                            icon: "plus", color: Palette.activity, seconds: nil)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .precisionSurface(tint: Palette.activity)

        }
    }

    private func row(_ title: String, detail: String, icon: String, color: Color, seconds: TimeInterval?, diary: Bool = false) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return HStack(spacing: 13) {
            Image(systemName: icon).font(.headline).foregroundStyle(color)
                .frame(minWidth: 34, minHeight: 34).background(color.opacity(0.12), in: Circle())
            layout {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                    if let seconds {
                        Text(Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], maximumUnitCount: 2)))
                            .font(.subheadline.weight(.medium).monospacedDigit())
                    }
                    if diary {
                        Text(seconds == nil ? "Diary" : "Diary estimate")
                            .font(.caption).foregroundStyle(Palette.sleep)
                    }
                }
            }
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
        }
        .padding(.vertical, 15)
        .contentShape(Rectangle())
    }
}

private struct DashboardCalendar: View {
    @Binding var offset: Int
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Date

    let revision: Int
    let database: LiveDatabase?
    @State private var days: Set<Date>?
    @State private var storedDays: Set<Date>?
    @State private var archiveFailed = false
    @State private var asOf = Date.now
    @State private var failed = false
    @State private var retry = false

    init(offset: Binding<Int>, revision: Int, database: LiveDatabase?) {
        self.revision = revision
        self.database = database
        _offset = offset
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        _selection = State(initialValue: calendar.date(byAdding: .day, value: offset.wrappedValue, to: today) ?? today)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                MarkedDayCalendar(day: selection, logged: database == nil ? [] : (days ?? []).union(storedDays ?? [])) { selection = $0 }
                    .tint(Palette.green)
                    .padding(.horizontal, PrecisionLayout.margin)
                if let database {
                    VStack(spacing: 8) {
                        if failed {
                            Button("Couldn’t load recordings. Try again") { retry.toggle() }
                        } else if let days {
                            Label("Days with saved MG heart rate", systemImage: "circle.fill")
                                .font(.caption).foregroundStyle(Palette.action)
                            Text(selection, format: .dateTime.weekday(.wide).month().day().year())
                                .font(.headline)
                            if days.contains(selection) || storedDays?.contains(selection) == true {
                                CalendarHeartPreview(database: database, day: selection, asOf: asOf,
                                                     phone: days.contains(selection), band: storedDays?.contains(selection) == true)
                                    .id(selection)
                            } else if storedDays != nil {
                                Text("No MG heart rate saved for this day.")
                            }
                            if storedDays == nil {
                                if archiveFailed {
                                    Button("Couldn’t load band history. Try again") { retry.toggle() }
                                } else { ProgressView("Checking band history…") }
                            }
                        } else {
                            ProgressView("Checking recordings…")
                        }
                    }
                    .font(.subheadline).privacySensitive()
                    .padding(.horizontal, PrecisionLayout.margin)
                    .task(id: retry) {
                        days = nil
                        storedDays = nil
                        failed = false
                        let now = Date.now
                        guard let today = BandReceiptPeriod.interval(day: now, now: now, overnight: false) else {
                            failed = true
                            return
                        }
                        archiveFailed = false
                        let result = try? await database.recordedDays(before: today.end)
                        guard !Task.isCancelled else { return }
                        asOf = now
                        days = result
                        failed = result == nil
                        let archive = try? await database.storedPulseDays(before: today.end)
                        guard !Task.isCancelled else { return }
                        storedDays = archive
                        archiveFailed = archive == nil
                    }
                    .id(revision)
                }
                Button("Return to today") {
                    offset = 0
                    dismiss()
                }.frame(minHeight: 44)
            }
            .background { LifeBackdrop() }
            .navigationTitle("Choose day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Show day") {
                        let calendar = Calendar.current
                        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now),
                                                          to: calendar.startOfDay(for: selection)).day
                        if let days, days <= 0 { offset = days }
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct CalendarHeartPreview: View {
    let database: LiveDatabase
    let day: Date
    let asOf: Date
    let phone: Bool
    let band: Bool
    @State private var summary: String?

    var body: some View {
        Text(summary ?? "Checking heart rate…")
            .multilineTextAlignment(.center)
            .task(id: band) {
                guard let interval = BandReceiptPeriod.interval(day: day, now: asOf, overnight: false) else { return }
                var lines = [String]()
                if phone {
                    if let rates = try? await database.dailyRates(in: interval),
                       let low = rates.map(\.low).min(), let high = rates.map(\.high).max() {
                        let range = low == high ? String(low) : "\(low)–\(high)"
                        lines.append("Recorded on iPhone · \(range) bpm")
                    } else { lines.append("iPhone readings unavailable") }
                }
                if band {
                    if let saved = try? await database.storedPulse(in: interval) {
                        if let range = saved.range { lines.append("Stored on band · \(range)") }
                        if saved.conflicts > 0 {
                            lines.append(saved.range == nil
                                ? "The saved copies disagree, so there’s no band range for this day."
                                : "Conflicting band readings were left out.")
                        } else if saved.range == nil {
                            lines.append("No band readings for this day.")
                        }
                    } else { lines.append("Couldn’t load the band range.") }
                }
                guard !Task.isCancelled else { return }
                summary = lines.joined(separator: "\n")
            }
    }
}

private struct StoredPulsePanel: View {
    let database: LiveDatabase
    let day: DateInterval
    let through: Date
    @State private var result: LiveDatabase.StoredPulse?
    @State private var expanded = false
    @State private var failed = false
    @State private var retry = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let result, !result.windows.isEmpty || result.conflicts > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Heart rate stored on your band", systemImage: "heart.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.heart)
                    if let range = result.range {
                        DisclosureGroup(range, isExpanded: $expanded) {
                            RateChart(windows: result.windows, period: day, through: through)
                                .padding(.top, 10)
                        }
                        .font(.headline).tint(Palette.action)
                        Text("Shown by the time on your band. These readings stay separate from your iPhone recording.")
                    }
                    if result.conflicts > 0 { Text("Conflicting readings were left out.") }
                }
                .font(.footnote).precisionPanel(tint: Palette.heart).privacySensitive()
            } else if failed {
                Button("Couldn’t load band history. Try again") { retry.toggle() }
            }
        }
        .task(id: through) { await load() }
        .id(retry)
    }

    private func load() async {
        let saved = try? await database.storedPulse(in: DateInterval(start: day.start, end: through))
        guard !Task.isCancelled else { return }
        result = saved
        failed = saved == nil
    }
}

struct DailyHeartRate: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let database: LiveDatabase
    let day: DateInterval
    let refresh: Date?
    var overnight = false
    var history: [RunRecord]?
    var review: ((DateInterval, WorkoutSport) -> Void)?
    var showEmpty = false
    var compact = false
    var showStored = false
    var homeCoverage: WindowCoverage.Summary?
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let open: () -> Void
    private struct Request: Equatable { let refresh: Date?; let showStored: Bool }
    @State private var bandOnly = false
    @State private var conflicts = 0
    @State private var windows: [RateWindow] = []
    @State private var through = Date.distantPast
    @State private var loadedCoverage: WindowCoverage.Summary?
    private var coverage: WindowCoverage.Summary? { compact ? homeCoverage : loadedCoverage }
    @State private var failed = false
    @State private var loaded = false
    @State private var loadWindow: LoadReview.Day?

    var body: some View {
        VStack(spacing: 0) {
            if (!bandOnly || showStored), let low = windows.map(\.low).min(), let high = windows.map(\.high).max() {
                VStack(alignment: .leading, spacing: compact ? 0 : 10) {
                    HStack(spacing: 8) {
                        Button(action: open) {
                            HStack {
                                Label { Text(compact ? "Saved heart rate" : "Recorded heart rate").lifeCaption() } icon: {
                                    Image(systemName: "heart.fill").foregroundStyle(Palette.heart)
                                }
                                if !compact { Spacer() }
                                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Palette.secondaryText)
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Recorded heart rate")
                        if compact {
                            Spacer(minLength: 0)
                            Button {
                                withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { expanded.toggle() }
                            } label: {
                                HStack(spacing: 6) {
                                    Text(expanded ? "Hide" : "Chart")
                                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold())
                                }
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.action)
                                .frame(minWidth: 56, minHeight: 44).contentShape(Rectangle())
                            }
                            .accessibilityLabel(expanded ? "Hide chart and details" : "Show chart and details")
                            .accessibilityIdentifier("home.recordedChart")
                        }
                    }
                    .buttonStyle(.plain)
                    rates(low, high)
                    if bandOnly {
                        Text("Saved on your band · Shown by band time")
                            .font(.footnote).foregroundStyle(Palette.secondaryText).padding(.top, 6)
                        if conflicts > 0 { Text("Conflicting readings were left out.").font(.footnote) }
                    } else if let coverage, coverage.storedSeconds > 0 {
                        Text("Band history adds \(NightWindow.displayTime(coverage.storedSeconds)). The chart shows iPhone readings.")
                            .font(.footnote).foregroundStyle(Palette.secondaryText).padding(.top, 6)
                    } else if let average = coverage?.average, !(low...high).contains(Int(average.rounded())) {
                        Text("The average includes a reading just before the window. The range uses only readings inside it.")
                            .font(.footnote).foregroundStyle(Palette.secondaryText).padding(.top, 6)
                    } else if compact, let coverage, coverage.partial {
                        Text("\(NightWindow.displayTime(coverage.seconds)) recorded · Partial coverage")
                            .font(.footnote).foregroundStyle(Palette.secondaryText).padding(.top, 6)
                    }
                    if compact && !expanded {
                        RateChart(windows: windows, period: day, through: through, previewOnly: true)
                            .padding(.top, 12)
                    } else {
                        RateChart(windows: windows, period: day, through: through, overnight: overnight,
                                  coverage: coverage)
                            .padding(.top, compact ? 10 : 0)
                        details
                    }
                }
                .precisionPanel(tint: Palette.heart)
            } else if failed {
                Button("Can’t load heart rate. Review readings", action: open).padding(.top, 20)
            } else if overnight && loaded {
                if showEmpty {
                    Text("No iPhone heart rate readings saved during this time.").font(.subheadline).foregroundStyle(Palette.secondaryText)
                }
            } else if overnight {
                ProgressView("Checking recordings…")
            } else if loaded && (showEmpty || day.end <= .now || (showStored && conflicts > 0)) {
                let message = showStored ? "No heart rate saved for this day" : "No iPhone recording for this day"
                Label(showStored && conflicts > 0 ? "Saved band readings disagree for this day" : message, systemImage: "heart.slash")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.top, 16)
            }
            if showStored && (overnight || failed || (loaded && !bandOnly)) {
                StoredPulsePanel(database: database, day: day, through: min(refresh ?? day.end, day.end))
                    .padding(.top, 10)
            }
        }
        .task(id: Request(refresh: refresh, showStored: showStored)) {
            do {
                let end = min(day.end, refresh ?? .now)
                let interval = DateInterval(start: day.start, end: max(day.start, end))
                let result = try await database.chartRates(in: interval, allowHistory: showStored && !overnight)
                let summary: WindowCoverage.Summary?
                if compact || result.windows.isEmpty {
                    summary = nil
                } else if overnight {
                    summary = try? await database.overnightCoverage(in: interval)
                } else if showStored {
                    summary = try? await database.dailyCoverage(in: interval, zones: try? RunLog().zones(), reviewRises: true)
                } else {
                    summary = try? await database.windowCoverage(in: interval, zones: try? RunLog().zones(),
                                                                  includeIntervals: false, reviewRises: true)
                }
                guard !Task.isCancelled else { return }
                windows = result.windows
                bandOnly = result.bandOnly
                conflicts = result.conflicts
                through = interval.end
                loadedCoverage = summary
                loaded = true
                failed = false
            } catch {
                guard !Task.isCancelled else { return }
                windows = []
                failed = true
            }
        }
        .sheet(item: $loadWindow) { window in
            LoadReview(subject: .day(window), database: database)
        }
    }

    private func rates(_ low: Int, _ high: Int) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                                   : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            if let average = coverage?.average {
                metric((coverage?.storedSeconds ?? 0) > 0 ? "Daily average" : "Time average", "\(Int(average.rounded())) bpm")
            }
            metric(bandOnly ? "Band range" : (coverage?.storedSeconds ?? 0) > 0 ? "iPhone range" : "Reading range", low == high ? "\(low) bpm" : "\(low)–\(high) bpm")
        }
    }

    @ViewBuilder private var details: some View {
        if let coverage, let change = coverage.changeBPM, let difference = coverage.changeDescription,
           let first = coverage.firstBlock, let last = coverage.lastBlock {
            comparison(first, last, change, difference)
        }
        if !bandOnly, let coverage, let history, let review {
            let rises = coverage.unloggedRises(excluding: history)
            if !rises.isEmpty {
                RiseReview(rises: rises, day: day, review: review)
            }
        }
        let count = windows.reduce(0) { $0 + $1.count }
        Text(through < day.end ? "\(count) MG readings through \(through.workoutTime(showDate: false))" : "\(count) MG readings")
            .font(.footnote).foregroundStyle(Palette.secondaryText)
        Divider()
        if let coverage {
            DisclosureGroup(overnight ? "Signal coverage" : "Coverage, load & zones") { coverageDetails(coverage) }
                .font(.subheadline.weight(.medium)).padding(.vertical, 8)
        } else {
            Text("Check your saved recordings in Band to see when your heart rate was tracked.").font(.footnote)
        }
    }

    private func comparison(_ first: WindowCoverage.BlockAverage, _ last: WindowCoverage.BlockAverage,
                            _ change: Int, _ difference: String) -> some View {
        let sameDay = Calendar.current.isDate(first.start, inSameDayAs: last.start)
        func reading(_ block: WindowCoverage.BlockAverage) -> String {
            let time = sameDay ? day.clockTime(block.start) : block.start.workoutTime()
            return "\(Int(block.average.rounded())) bpm at \(time)"
        }
        return VStack(alignment: .leading, spacing: 5) {
            Label(difference, systemImage: change == 0 ? "equal" : change > 0 ? "arrow.up.right" : "arrow.down.right")
                .font(.headline).foregroundStyle(overnight ? Palette.sleep : Palette.action)
            Text("First and last complete 15-minute averages, rounded to whole bpm")
                .font(.subheadline).foregroundStyle(.secondary)
            Text("\(reading(first)) · \(reading(last))")
                .font(.subheadline.monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(Palette.secondaryText)
            Text(value).font(.title2.weight(.semibold).monospacedDigit())
                .minimumScaleFactor(0.83)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func coverageDetails(_ summary: WindowCoverage.Summary) -> some View {
        func duration(_ seconds: TimeInterval) -> String {
            Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text(refresh == nil ? "Signal coverage" : "Signal coverage so far").font(.headline)
            ProgressView(value: summary.seconds, total: max(1, summary.seconds + summary.missing))
                .tint(overnight ? Palette.sleep : Palette.action)
                .accessibilityHidden(true)
            LabeledContent("Heart rate", value: duration(summary.seconds))
            if summary.storedSeconds > 0 {
                LabeledContent("From band history", value: duration(summary.storedSeconds))
                Text(bandOnly ? "Only consecutive band readings count toward your average and zones." : "The average and zones include saved band readings where your iPhone had gaps. The range above uses iPhone recordings.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if overnight {
                LabeledContent("With beat intervals", value: summary.checkedIntervalSeconds.map(duration) ?? "Unavailable")
            }
            LabeledContent("Time without readings", value: duration(summary.missing))
            Text(bandOnly ? "The range includes individual readings. Missing time doesn’t count as rest." : summary.overlap ? "Recordings overlap. Shared time counts once. Average and zone times are unavailable." :
                    "The range uses readings inside the window. The average uses the earlier reading of each pair up to 2 seconds apart, even if it arrived just before the window.")
                .font(.footnote).foregroundStyle(.secondary)
            if overnight {
                Text("We count time between two readings when both include beat intervals. Those intervals alone can’t tell us your HRV.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let zones = summary.zones, let times = summary.zoneTimes {
                DisclosureGroup("Time in your zones") {
                    let total = times.reduce(0, +)
                    VStack(alignment: .leading, spacing: 14) {
                        Text("\(duration(total)) of covered time with your current limits.")
                        ZoneDurations(zones: zones, times: times, total: total)
                    }
                    .padding(.vertical, 10)
                }
                .frame(minHeight: 44)
            }
            if !overnight, through > day.start {
                Divider()
                Button {
                    loadWindow = LoadReview.Day(window: DateInterval(start: day.start, end: through),
                                                ongoing: through < day.end, coverage: summary)
                } label: {
                    HStack {
                        Label("Daily aerobic load", systemImage: "heart.text.square")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Review cardiovascular effort for the recorded parts of this day.")
            }
        }
        .font(.subheadline.monospacedDigit())
    }
}

private struct RiseReview: View {
    let rises: [DateInterval]
    let day: DateInterval
    let review: (DateInterval, WorkoutSport) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Sustained heart rate rise", systemImage: "waveform.path.ecg")
                .font(.subheadline.bold())
            ForEach(rises, id: \.start) { interval in
                let times = "\(day.clockTime(interval.start)) – \(day.clockTime(interval.end))"
                let minutes = Int(interval.duration / 60)
                Menu {
                    ForEach(WorkoutSport.allCases, id: \.self) { sport in
                        Button(sport.title, systemImage: sport.symbol) { review(interval, sport) }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(times) · \(minutes) min").font(.subheadline.monospacedDigit())
                        Label("Review as workout", systemImage: "chevron.down.circle")
                            .font(.subheadline.bold()).foregroundStyle(Palette.action)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Review as workout, \(times), \(minutes) minutes")
                .accessibilityHint("Choose a sport and check the times before saving.")
            }
            Text("Each minute was at least 20 bpm above the five-minute average before the rise. Only log this time if you worked out.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Palette.night, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct RateChart: View {
    let windows: [RateWindow]
    let period: DateInterval
    let through: Date
    var daily = false
    var initialDay: Date?
    var overnight = false
    var coverage: WindowCoverage.Summary?
    var previewOnly = false
    private var quarters: [Date: WindowCoverage.Quarter]? { overnight ? coverage?.quarters : nil }
    private enum Mode { case range, average, coverage }
    @State private var choice: Mode?
    @State private var selection: Date?
    @Environment(\.dynamicTypeSize) private var typeSize
    private var mode: Mode {
        guard let quarters, !quarters.isEmpty else { return .range }
        if coverage?.completeQuarters == 0 { return choice == .range ? .range : .coverage }
        return choice ?? .average
    }
    private var showingCoverage: Bool { mode == .coverage }

    var body: some View {
        let grid = RateBins(windows: windows, period: period, daily: daily, through: through)
        let focus = selection ?? initialDay ?? (mode == .average ? coverage?.lowest?.start : nil)
        if let index = focus.flatMap(grid.index(at:)) ?? grid.bins.lastIndex(where: { $0.value != nil }) {
            let bin = grid.bins[index]
            if previewOnly {
                plot(grid, selected: bin).allowsHitTesting(false).accessibilityHidden(true)
            } else {
                detail(grid, bin: bin, index: index)
            }
        }
    }

    private func detail(_ grid: RateBins, bin: RateBins.Bin, index: Int) -> some View {
        VStack(spacing: 10) {
            if let quarters, !quarters.isEmpty {
                Picker("Overnight chart", selection: Binding(get: { mode }, set: {
                    selection = bin.start
                    choice = $0
                })) {
                    if let coverage, coverage.completeQuarters > 0 {
                        Text("Average").tag(Mode.average)
                    }
                    Text("Range").tag(Mode.range)
                    Text("Coverage").tag(Mode.coverage)
                }
                .pickerStyle(.segmented)
            }
            if showingCoverage {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                    : AnyLayout(HStackLayout(spacing: 14))
                layout {
                    Label("Beat intervals", systemImage: "waveform").foregroundStyle(Palette.action)
                    Label("Heart rate only", systemImage: "heart.fill").foregroundStyle(Palette.sleep)
                    Label("Gap", systemImage: "minus").foregroundStyle(.secondary)
                }
                .font(.caption.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            plot(grid, selected: bin)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(showingCoverage ? "Minutes of signal coverage by quarter hour" :
                                    mode == .average ? "Average heart rate per complete quarter hour" :
                                    daily ? (overnight ? "Overnight heart rate by morning" : "Daily heart rate") : "Heart rate by quarter hour")
                .accessibilityValue("\(caption(bin)). \(reading(bin))")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: move(in: grid, from: index, by: 1)
                    case .decrement: move(in: grid, from: index, by: -1)
                    @unknown default: break
                    }
                }
            if mode == .average {
                Text("15-minute averages · Complete blocks only")
                    .font(.caption).foregroundStyle(Palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if showingCoverage {
                Text(through < period.end ? "Minutes per 15-minute block. Future time is blank." : "Minutes per 15-minute block")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 4) {
                stepButton(in: grid, from: index, by: -1)
                VStack(spacing: 4) {
                    Text(caption(bin)).font(.caption).foregroundStyle(Palette.sleep)
                    Text(reading(bin)).font(.subheadline.weight(.medium))
                }
                .multilineTextAlignment(.center)
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
                stepButton(in: grid, from: index, by: 1)
            }
            .padding(.vertical, 4)
            .background(Palette.upper, in: RoundedRectangle(cornerRadius: 12))
            if !daily, let coverage, let block = overnight ? coverage.lowest : coverage.peak,
               let slot = grid.index(at: block.start) {
                Button {
                    choice = overnight ? .average : .range
                    selection = block.start
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(coverage.completeQuarters == 1 ? "15-minute average" :
                                    overnight ? "Lowest 15-minute average" : "Highest 15-minute average")
                                .font(.subheadline.weight(.semibold))
                            Text("\(Int(block.average.rounded())) bpm · \(caption(grid.bins[slot]))")
                                .font(.subheadline.monospacedDigit()).foregroundStyle(Palette.action)
                            Text(coverage.completeQuarters == 1 ? "Only one complete block" :
                                    "Compared \(coverage.completeQuarters) complete blocks")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "scope").foregroundStyle(Palette.action).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Selects this time on the heart rate chart.")
            } else if overnight, let coverage, !coverage.overlap {
                Text("You need 15 minutes of continuous heart rate readings for an average.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let coverage, coverage.longestStretch != nil || coverage.longestGap != nil {
                DisclosureGroup("Recording continuity") {
                    VStack(alignment: .leading, spacing: 12) {
                        if let stretch = coverage.longestStretch {
                            jump("Longest stretch", to: stretch)
                        }
                        if let gap = coverage.longestGap {
                            jump("Longest gap", to: gap)
                        }
                        LabeledContent("Gaps between stretches", value: coverage.gapCount.formatted())
                        Text("Time before the first stretch and after the last is excluded from the gap count.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
                .font(.subheadline)
                .frame(minHeight: 44)
            }
        }
    }

    private func jump(_ title: String, to interval: DateInterval) -> some View {
        let start = period.clockTime(interval.start, seconds: true)
        let end = period.clockTime(interval.end, seconds: true)
        let duration = interval.duration < 1 ? "<1 s" :
            Duration.seconds(Int(interval.duration)).formatted(.units(allowed: [.hours, .minutes, .seconds]))
        return Button {
            choice = overnight ? .coverage : .range
            selection = interval.start
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(title) · \(duration)").fontWeight(.semibold)
                    Text("\(start) – \(end)").foregroundStyle(Palette.action)
                }
                Spacer()
                Image(systemName: "scope").foregroundStyle(Palette.action).accessibilityHidden(true)
            }
            .monospacedDigit()
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(overnight ? "Shows the start on the coverage chart." : "Shows the start on the heart rate chart.")
    }

    private func plot(_ grid: RateBins, selected: RateBins.Bin) -> some View {
        let days = grid.bins.count
        return Chart {
            ForEach(grid.bins) { bin in
                if showingCoverage {
                    if !bin.future {
                        let quarter = quarters?[bin.start]
                        let elapsed = bin.through.timeIntervalSince(bin.start)
                        let heart = quarter?.heart ?? 0
                        let intervals = quarter?.intervals ?? 0
                        coverageMark(bin, from: heart, to: elapsed, color: .secondary.opacity(0.35))
                        coverageMark(bin, from: intervals, to: heart, color: Palette.sleep)
                        coverageMark(bin, from: 0, to: intervals, color: Palette.action)
                    }
                } else if mode == .average {
                    if let average = quarters?[bin.start]?.average {
                        RuleMark(xStart: .value("Start", bin.center.addingTimeInterval(-210)),
                                 xEnd: .value("End", bin.center.addingTimeInterval(210)), y: .value("bpm", average))
                            .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                            .foregroundStyle(Palette.heart)
                        if selected.id == bin.id {
                            PointMark(x: .value("Selected", bin.center), y: .value("bpm", average))
                                .symbolSize(64).foregroundStyle(Palette.heart)
                        }
                    }
                } else if let value = bin.value {
                    if value.low == value.high {
                        PointMark(x: .value("Time", bin.center), y: .value("bpm", value.low))
                            .symbolSize(16)
                            .foregroundStyle(Palette.heart)
                    } else {
                        RuleMark(x: .value("Time", bin.center), yStart: .value("Low", value.low),
                                 yEnd: .value("High", value.high))
                            .lineStyle(StrokeStyle(lineWidth: daily && days <= 7 ? 8 : 2, lineCap: .round))
                            .foregroundStyle(LinearGradient(colors: [Palette.heart, Palette.heart.opacity(0.66)],
                                                            startPoint: .top, endPoint: .bottom))
                    }
                }
            }
            if !previewOnly {
                RuleMark(x: .value("Selected", selected.center))
                    .foregroundStyle(showingCoverage ? Color.primary : Palette.sleep)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .chartXScale(domain: period.start...period.end)
        .chartYScale(domain: .automatic(includesZero: showingCoverage))
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: previewOnly ? 3 : 5)) {
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 4]))
                    .foregroundStyle(Palette.secondaryText.opacity(0.4))
                AxisValueLabel()
            }
        }
        .chartXAxis {
            if daily {
                AxisMarks(values: grid.bins.enumerated().compactMap { index, bin in
                    index.isMultiple(of: days == 7 ? 1 : max(1, (days + 4) / 5)) ? bin.center : nil
                }) {
                    AxisGridLine()
                    if days == 7 { AxisValueLabel(format: .dateTime.weekday(.narrow)) }
                    else { AxisValueLabel(format: .dateTime.month(.abbreviated).day()) }
                }
            } else {
                let stride = typeSize.isAccessibilitySize ? (overnight ? 4 : 12) : (overnight ? 2 : 6)
                AxisMarks(values: .stride(by: .hour, count: stride)) {
                    if !previewOnly { AxisGridLine() }
                    AxisValueLabel(format: .dateTime.hour())
                }
            }
        }
        .chartXSelection(value: Binding(get: { selection }, set: { date in
            guard let date else { return }
            selection = date >= period.end ? grid.bins.last?.start : max(period.start, date)
        }))
        .chartGesture { proxy in
            SpatialTapGesture().onEnded { tap in
                proxy.selectXValue(at: tap.location.x)
            }
            .simultaneously(with: DragGesture(minimumDistance: 24).onChanged { drag in
                if abs(drag.translation.width) > abs(drag.translation.height) {
                    proxy.selectXValue(at: drag.location.x)
                }
            })
        }
        .frame(height: previewOnly ? 90 : (daily || typeSize.isAccessibilitySize ? 164 : 112))
    }

    @ChartContentBuilder
    private func coverageMark(_ bin: RateBins.Bin, from start: TimeInterval, to end: TimeInterval,
                              color: Color) -> some ChartContent {
        if end > start {
            RuleMark(x: .value("Quarter hour", bin.center), yStart: .value("Minutes", start / 60),
                     yEnd: .value("Minutes", end / 60))
                .lineStyle(StrokeStyle(lineWidth: 4))
                .foregroundStyle(color)
        }
    }

    private func stepButton(in grid: RateBins, from index: Int, by step: Int) -> some View {
        let name = daily ? "day" : "quarter hour"
        return Button {
            move(in: grid, from: index, by: step)
        } label: {
            Label(step < 0 ? "Previous \(name)" : "Next \(name)",
                  systemImage: step < 0 ? "chevron.left" : "chevron.right")
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityValue("\(caption(grid.bins[index])). \(reading(grid.bins[index]))")
        .disabled(grid.move(from: index, by: step) == nil)
    }

    private func move(in grid: RateBins, from index: Int, by step: Int) {
        if let next = grid.move(from: index, by: step) { selection = grid.bins[next].start }
    }

    private func caption(_ bin: RateBins.Bin) -> String {
        let start = daily ? bin.start.formatted(.dateTime.weekday().month().day().year()) : period.clockTime(bin.start)
        if bin.partial { return "\(start) through \(period.clockTime(bin.through))" }
        return daily ? start : "\(start) – \(period.clockTime(bin.end))"
    }

    private func reading(_ bin: RateBins.Bin) -> String {
        if bin.future { return "Not yet elapsed" }
        if showingCoverage {
            let quarter = quarters?[bin.start]
            let heart = quarter?.heart ?? 0
            let intervals = quarter?.intervals ?? 0
            let gap = max(0, bin.through.timeIntervalSince(bin.start) - heart)
            func time(_ seconds: TimeInterval) -> String {
                if seconds > 0 && seconds < 1 { return "<1 s" }
                return Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds]))
            }
            return "With intervals \(time(intervals))\nHR only \(time(heart - intervals))\nUncovered \(time(gap))"
        }
        if mode == .average {
            if let average = quarters?[bin.start]?.average { return "\(Int(average.rounded())) bpm average" }
            guard let quarter = quarters?[bin.start], quarter.heart > 0 else {
                return bin.value == nil ? "No saved readings" : "No continuous readings"
            }
            return "\(NightWindow.duration(quarter.heart)) recorded · No full average"
        }
        guard let row = bin.value else { return "No saved readings" }
        let range = row.low == row.high ? "\(row.low)" : "\(row.low)–\(row.high)"
        return "\(range) bpm · \(row.count) \(row.count == 1 ? "reading" : "readings")"
    }
}
