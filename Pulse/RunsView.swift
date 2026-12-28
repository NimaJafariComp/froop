import SwiftUI

struct RunsView: View {
    let receiver: Receiver
    let strava: StravaConnection
    @Binding var tab: PulseTab
    @Binding var offset: Int
    @Binding var showStrain: Bool
    @Binding var prepareWorkout: Bool
    @State private var writer = HealthWriter()
    @State private var selected: RunRecord?
    @State private var detail: RunRecord?
    @State private var showExport = false
    @State private var confirmStrava = false
    @State private var fileRun: RunRecord?
    @State private var loadReview: RunRecord?
    private let log = RunLog()
    private var timer: RunTimer? { receiver.run }
    private var canTrack: Bool { receiver.session.count > 0 && !receiver.relaying }
    private var busy: Bool { strava.busy || writer.busy }
    @State private var chosenSport = WorkoutSport.run
    @State private var trackRoute = false
    @State private var routeRemoval: RunRecord?
    @State private var sportChange: SportChange?
    @State private var editingZones = false
    @State private var zoneRevision = 0
    @State private var showHeartRate = false
    @State private var addingRun: WorkoutDraft?
    @State private var editingRun: RunRecord?
    @State private var strength: StrengthTarget?
    @State private var history: [RunRecord] = []
    @State private var historyUnavailable = false
    @State private var deletion: RunRecord?
    @State private var discard = false
    @State private var issue: String?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct SportChange {
        let item: RunRecord
        let sport: WorkoutSport
    }

    private struct WorkoutDraft: Identifiable {
        let id = UUID()
        let sport: WorkoutSport
        var interval: DateInterval?
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                activityList
                    .onChange(of: prepareWorkout && tab == .activity && phase == .active, initial: true) { _, requested in
                        guard requested else { return }
                        proxy.scrollTo("workout.setup", anchor: .top)
                        prepareWorkout = false
                    }
            }
            .navigationTitle("Activity")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editingZones = true } label: {
                        Label("Heart rate zones", systemImage: "slider.horizontal.3")
                    }
                }
            }
            .sheet(item: $detail) { WorkoutDetail(receiver: receiver, record: $0) }
            .sheet(item: $fileRun) { run in
                FITReview(run: run, database: receiver.recorder.database, log: log)
            }
            .sheet(item: $loadReview) { run in
                LoadReview(subject: .workout(run, log), database: receiver.recorder.database)
            }
            .fullScreenCover(isPresented: $showStrain, onDismiss: { zoneRevision += 1 }) {
                let context = FeatureContext(day: Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now)
                let input = ActivityPreview.display(for: context)
                NavigationStack {
                    if input.dayLoad.isEmpty && input.workoutLoad.isEmpty {
                        MetricView(metric: .strain, receiver: receiver, offset: offset) { tab = $0 }
                            .toolbar(.hidden, for: .navigationBar)
                    } else {
                        StrainReview(context: context, input: input)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("Done") { showStrain = false }
                                }
                            }
                    }
                }
            }
            .sheet(isPresented: $editingZones, onDismiss: { zoneRevision += 1 }) { HeartZoneEditor(log: log) }
            .sheet(item: $addingRun, onDismiss: refresh) { draft in
                RecordedRunView(receiver: receiver, log: log, sport: draft.sport, initialInterval: draft.interval)
            }
            .sheet(item: $strength, onDismiss: refresh) { target in
                StrengthView(receiver: receiver, log: log, target: target, history: history)
            }
            .sheet(item: $editingRun, onDismiss: refresh) { run in
                RecordedRunView(receiver: receiver, log: log, original: run)
            }
            .alert("Change sport?", isPresented: Binding(
                get: { sportChange != nil }, set: { if !$0 { sportChange = nil } }
            ), presenting: sportChange) { change in
                Button("Change sport") {
                    guard phase == .active, !busy, timer == nil else { return }
                    update { try log.changeSport(change.item, to: change.sport) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { change in
                let health = change.item.canExportToHealth ? " Export again to update a copy in Apple Health." : ""
                Text("Change \(change.item.sport.title) on \(change.item.start.workoutTime()) to \(change.sport.title)? Times and MG readings stay the same.\(health)")
            }
            .confirmationDialog("Export workout", isPresented: $showExport, titleVisibility: .visible, presenting: selected) { run in
                if run.canExportFIT {
                    Button("Review FIT file with heart rate") { fileRun = run }
                }
                if run.canExportToHealth {
                    Button(run.healthSyncVersion > 1 ? "Save or update in Apple Health" : "Save to Apple Health") {
                        writer.save(run)
                    }
                }
                if strava.canWrite && run.strava == nil {
                    Button("Review Strava export") { confirmStrava = true }
                } else if run.strava == .pending {
                    Button("I checked Strava and this workout is missing") {
                        update {
                            try log.mark(run, as: nil)
                            return try log.read()
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { run in
                Text(exportDescription(run))
            }
            .alert("Send this workout to Strava?", isPresented: $confirmStrava, presenting: selected) { run in
                Button("Send") {
                    Task {
                        await strava.export(run, log: log)
                        if phase == .active { refresh() }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { run in
                Text("\(run.sport.title) starting \(run.start.workoutTime()) for \(Int(run.end.timeIntervalSince(run.start))) seconds including pauses. No heart rate, location or sleep. Froop requests Only Me. Check visibility in Strava.")
            }
            .onAppear(perform: refresh)
            .onChange(of: phase) { _, next in
                if next == .active { refresh() }
                if next == .background { fileRun = nil; detail = nil }
                if next != .active {
                    editingZones = false
                    addingRun = nil
                    editingRun = nil
                    strength = nil
                    sportChange = nil
                    showExport = false
                    confirmStrava = false
                    selected = nil
                    deletion = nil
                    routeRemoval = nil
                    loadReview = nil
                    history = []
                }
            }
            .alert("Remove the route from this iPhone?", isPresented: Binding(
                get: { routeRemoval != nil }, set: { if !$0 { routeRemoval = nil } }
            ), presenting: routeRemoval) { item in
                Button("Remove route", role: .destructive) {
                    guard phase == .active, !busy else { return }
                    if update({ try log.removeRoute(item) }) { selected = nil }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The path, distance and pace will be deleted. Your workout and MG readings will stay.")
            }
            .alert("Delete this local activity?", isPresented: Binding(
                get: { deletion != nil }, set: { if !$0 { deletion = nil } }
            ), presenting: deletion) { item in
                Button("Delete", role: .destructive) { update { try log.remove(item) } }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private var activityList: some View {
        List {
            if timer == nil && phase == .active {
                Section {
                    if historyUnavailable {
                        Button("Retry workout history", systemImage: "arrow.clockwise", action: refresh)
                    } else {
                        WorkoutWeek(history: history, offset: $offset, showStrain: $showStrain)
                            .listRowInsets(EdgeInsets(top: 6, leading: PrecisionLayout.margin,
                                                    bottom: 0, trailing: PrecisionLayout.margin))
                    }
                }
                .listRowBackground(Palette.night)
            }
            Section {
                timerPanel
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Palette.night)
                    .id("workout.setup")
            }
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .accessibilityAddTraits(.isStaticText)
            }
            if timer == nil {
                training
                FeatureLink(.activity, "Movement, strength, plans and sharing",
                            day: Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now)
                    .environment(\.activityHistory, history)
                    .onAppear(perform: refresh)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 16))
                    .listRowBackground(Palette.forest)
            }
            Section {
                if history.isEmpty && !historyUnavailable {
                    Text("No saved activities yet").foregroundStyle(Palette.secondaryText)
                }
                ForEach(Array(history.enumerated()), id: \.element.id) { position, item in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Button { detail = item } label: {
                                HStack {
                                    row(item)
                                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Palette.secondaryText)
                                }
                                .multilineTextAlignment(.leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("activity.record.workout.\(position)")
                            Spacer()
                            if item.eligibleForSharing {
                                Button {
                                    selected = item
                                    showExport = true
                                } label: {
                                    Image(systemName: "square.and.arrow.up")
                                        .frame(width: 44, height: 44)
                                        .accessibilityLabel("Export \(item.sport.title) from \(item.start.workoutTime())")
                                }
                                .buttonStyle(.borderless)
                                .disabled(busy)
                            }
                        }
                        if let route = item.route {
                            RouteView(route: route, sport: item.sport) {
                                Button("Remove route", role: .destructive) { routeRemoval = item }
                                    .buttonStyle(.borderless)
                                    .frame(minHeight: 44)
                                    .disabled(busy)
                            }
                        }
                        if let effort = item.effort {
                            DisclosureGroup {
                                RunHeartRateView(effort: effort, active: item.seconds)
                                Button("Review aerobic load", systemImage: "chart.bar") { loadReview = item }
                                    .frame(minHeight: 44)
                                    .buttonStyle(.borderless)
                            } label: {
                                Label(effort.average.map { "\(Int($0.rounded())) bpm average" } ?? "Heart rate coverage",
                                      systemImage: "heart.fill")
                                    .font(.headline)
                                    .foregroundStyle(Palette.heart)
                            }
                        }
                        if timer == nil && item.sport == .strength {
                            setsButton(item.strengthSets ?? [], target: StrengthTarget(id: item.start, record: item))
                        }
                        if timer == nil && (item.canEditTimes || item.canEditSport) {
                            editActions(item)
                        }
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Delete", role: .destructive) { deletion = item }
                            .disabled(busy)
                    }
                }
            } header: {
                Text("All saved activities")
            } footer: {
                if !history.isEmpty {
                    Text("Swipe left to remove a local workout. Tap Share to review export options.")
                }
                if !writer.status.isEmpty { Text(writer.status) }
                if !strava.message.isEmpty { Text(strava.message) }
            }
            .listRowBackground(Palette.night)
        }
        .scrollContentBackground(.hidden)
        .background { LifeBackdrop() }
        .privacySensitive()
        .listStyle(.plain)
    }

    private var training: some View {
        Section {
            Button("Add a past workout", systemImage: "clock.arrow.circlepath") {
                addPastWorkout(chosenSport)
            }
            .disabled(busy)
            if let latest = history.first(where: { $0.sport == .strength }) {
                Button {
                    strength = StrengthTarget(id: latest.start, record: latest)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Strength log", systemImage: "dumbbell.fill")
                        Text("Latest session · \(latest.start.workoutTime())")
                            .font(.footnote).foregroundStyle(Palette.secondaryText)
                    }
                }
                .disabled(busy)
            } else if !historyUnavailable {
                Button("Add past weight training", systemImage: "dumbbell.fill") {
                    addPastWorkout(.strength)
                }
                .disabled(busy)
            }
            DisclosureGroup("Heart rate and zones", isExpanded: $showHeartRate) {
                if showHeartRate, tab == .activity, phase == .active {
                    TimelineView(.periodic(from: .now, by: 60)) { clock in
                        if let date = Calendar.current.date(byAdding: .day, value: offset, to: clock.date),
                           let day = Calendar.current.dateInterval(of: .day, for: date) {
                            Text(date, format: .dateTime.weekday(.wide).month().day())
                                .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                            DailyHeartRate(database: receiver.recorder.database, day: day,
                                           refresh: offset == 0 ? clock.date : nil,
                                           history: historyUnavailable || busy ? nil : history,
                                           review: { interval, sport in
                                               addingRun = WorkoutDraft(sport: sport, interval: interval)
                                           }, showEmpty: true, showStored: !receiver.relaying && !FeatureContext(day: date).sample) { tab = .band }
                                .id(day)
                                .id([zoneRevision, receiver.archiveRevision])
                        }
                    }
                    Button("Edit zone limits", systemImage: "slider.horizontal.3") { editingZones = true }
                        .buttonStyle(.borderless).frame(minHeight: 44)
                }
            }
            DisclosureGroup("Movement and fitness") {
                Text("Froop can’t count your steps or estimate calories and VO₂ max from heart rate alone.")
                    .font(.subheadline).foregroundStyle(Palette.secondaryText)
            }
        } footer: {
            Text("Use a saved MG recording for past workouts. Log sets and review lifts in a weight training session.")
        }
        .listRowBackground(Palette.night)
    }

    private func addPastWorkout(_ sport: WorkoutSport) {
        var draft = WorkoutDraft(sport: sport)
        let calendar = Calendar.current
        if offset < 0, let day = calendar.date(byAdding: .day, value: offset, to: .now),
           let end = calendar.dateInterval(of: .minute, for: day)?.start {
            draft.interval = DateInterval(start: max(calendar.startOfDay(for: day), end.addingTimeInterval(-1800)), end: end)
        }
        addingRun = draft
    }

    private func editActions(_ item: RunRecord) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            if item.canEditTimes {
                Button { editingRun = item } label: {
                    Label("Edit times", systemImage: "clock.arrow.2.circlepath")
                        .frame(minHeight: 44)
                }
                .accessibilityLabel("Edit times for \(item.sport.title) on \(item.start.workoutTime())")
            }
            if item.canEditSport {
                Menu {
                    ForEach(WorkoutSport.allCases, id: \.self) { sport in
                        if sport != item.sport {
                            Button(sport.title, systemImage: sport.symbol) {
                                guard !busy, timer == nil else { return }
                                sportChange = SportChange(item: item, sport: sport)
                            }
                        }
                    }
                } label: {
                    Group {
                        if typeSize.isAccessibilitySize { Text("Change sport") }
                        else { Label("Change sport", systemImage: "arrow.left.arrow.right") }
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityLabel("Change sport for \(item.sport.title) on \(item.start.workoutTime())")
            }
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.borderless)
        .disabled(busy)
    }

    private func exportDescription(_ run: RunRecord) -> String {
        var detail = "\(run.sport.title) on \(run.start.workoutTime())."
        if run.route != nil { detail += " The route stays on this iPhone." }
        if run.canExportFIT { detail += " A FIT file includes MG heart rate." }
        else { detail += " FIT needs an unpaused workout linked to saved MG readings." }
        if !run.canExportToHealth { detail += " Apple Health export requires an uninterrupted workout." }
        else {
            detail += " Apple Health receives the sport and start and end times."
            if run.healthSyncVersion > 1 { detail += " This updates any earlier Froop copy in Health." }
        }
        if run.strava == .sent { detail += " Already sent to Strava." }
        else if run.strava == .pending { detail += " Check Strava for a previous upload before retrying." }
        else if !strava.canWrite { detail += " Direct Strava sharing is off. See Apps for details." }
        return detail
    }

    private func setsButton(_ sets: [StrengthSet], target: StrengthTarget) -> some View {
        Button { strength = target } label: {
            Label(sets.isEmpty ? "Log sets" : StrengthTotals(sets).description,
                  systemImage: "dumbbell.fill")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .tint(Palette.activity)
        .disabled(busy)
        .accessibilityHint("Review or add weight training sets")
    }

    private var timerPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let timer {
                Label("\(timer.sport.title) · \(timer.paused ? "Paused" : "In progress")", systemImage: timer.sport.symbol)
                    .font(.headline)
                    .foregroundStyle(Palette.activity)
                liveStats(timer)
            } else {
                SportPicker(chosenSport: $chosenSport, forNewWorkout: true)
                    .onChange(of: chosenSport) { trackRoute = false }
                if !canTrack {
                    Text("Connect your MG to record your heart rate as you train.")
                        .font(.subheadline).foregroundStyle(Palette.secondaryText)
                } else if offset != 0 {
                    Text("This workout will start today.").font(.footnote).foregroundStyle(Palette.secondaryText)
                }
            }
            if timer == nil && canTrack {
                if chosenSport.supportsRoute {
                    Toggle(isOn: $trackRoute) {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Track route")
                                Text("iPhone GPS · Local only").font(.footnote).foregroundStyle(Palette.secondaryText)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        } icon: { Image(systemName: "location") }
                    }
                    .tint(Palette.green)
                    if trackRoute {
                        Text("Uses Precise Location during the workout, even when locked. A lost MG connection pauses the timer and GPS. Exports omit the route.")
                            .font(.footnote)
                    }
                }
                if !receiver.recorder.recording {
                    Text("For a FIT file, turn on Save live readings in Live before starting.")
                        .font(.footnote).foregroundStyle(Palette.action)
                }
                Text(receiver.backgroundEnabled
                     ? "Froop will use heart rate from your MG."
                     : "Keep Froop open or turn on background listening in Live before locking your phone.")
                    .font(.footnote)
                    .foregroundStyle(.primary)
            }
            Button {
                issue = nil
                if timer == nil && !canTrack { tab = .live }
                else if timer == nil { start() }
                else if timer?.paused == true {
                    if receiver.session.current(at: .now) != nil {
                        receiver.run?.resume()
                        receiver.startRouteIfNeeded()
                    }
                    else { issue = "Wait for your next heart rate reading before resuming." }
                }
                else {
                    receiver.pauseWorkout()
                }
            } label: {
                let title = timer == nil ? (canTrack ? "Start \(chosenSport.title.lowercased())" : "Go to Live") : timer?.paused == true ? "Resume" : "Pause"
                Group {
                    if typeSize.isAccessibilitySize {
                        Text(title).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Label(title, systemImage: timer == nil && !canTrack ? "waveform.path.ecg" : timer?.paused == false ? "pause.fill" : "play.fill")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.action)
            .disabled(timer?.paused == true && timer?.tracking == false)
            .foregroundStyle(Palette.night)
            .controlSize(.large)
            if let timer, let route = timer.route {
                if !timer.paused {
                    Label(route.full ? "Route limit reached · GPS stopped" : receiver.routeTracker?.status ?? "GPS off",
                          systemImage: "location").font(.subheadline)
                }
                if route.coveredSeconds > 0 {
                    RouteView(route: route, sport: timer.sport) { EmptyView() }
                } else {
                    Text(timer.paused ? "No route to save yet." : "Distance starts after two reliable positions show movement.")
                        .font(.footnote)
                }
            }
            if let timer, timer.sport == .strength {
                setsButton(timer.strengthSets, target: StrengthTarget(id: timer.start, record: nil))
            }
            if let item = timer?.summary {
                if !item.valid {
                    Text("To save this workout, record at least one second of activity and one heart rate reading.")
                        .font(.footnote).foregroundStyle(.primary)
                }
                Button("Finish and save") {
                    if update({ try log.save(item) }) { receiver.run = nil }
                }
                .disabled(!item.valid)
                .frame(maxWidth: .infinity, minHeight: 44)
                Button("Discard workout") { discard = true }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .confirmationDialog("Discard this workout?", isPresented: $discard, titleVisibility: .visible) {
                        Button("Discard", role: .destructive) { receiver.run = nil; issue = nil }
                    }
            }
        }
        .buttonStyle(.borderless)
        .tint(.primary)
        .precisionPanel(tint: Palette.activity)
        .padding(.horizontal, PrecisionLayout.margin)
        .padding(.vertical, 10)
    }

    private func liveStats(_ timer: RunTimer) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let now = ContinuousClock.now
            let effort = timer.effort
            VStack(alignment: .leading, spacing: 12) {
                Text("Active time").lifeCaption().foregroundStyle(Palette.secondaryText)
                PrecisionValue(value: timer.elapsed(at: now).formatted(.time(pattern: .hourMinuteSecond)),
                               unit: "", size: 56)
                    .accessibilityLabel("Active time")
                    .accessibilityValue(timer.elapsed(at: now).formatted(.units(allowed: [.hours, .minutes, .seconds])))
                if !timer.paused, timer.tracking {
                    if receiver.active, !receiver.relaying, let reading = receiver.session.current(at: now) {
                        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                                         : AnyLayout(HStackLayout(spacing: 12))
                        layout {
                            PrecisionValue(value: "\(reading.bpm)", unit: "bpm", size: 50)
                                .accessibilityLabel("Live heart rate, \(reading.bpm) beats per minute")
                            if let zones = effort.zones {
                                Text("Zone \(zones.zone(for: Int(reading.bpm)))").font(.headline)
                                    .foregroundStyle(Palette.activity)
                            } else {
                                Text("No zone limits for this workout").font(.footnote).foregroundStyle(Palette.secondaryText)
                            }
                        }
                    } else {
                        Text("Waiting for heart rate").foregroundStyle(Palette.secondaryText)
                    }
                }
                if let average = effort.average {
                    Text("\(Int(average.rounded())) bpm average · \(effort.count.formatted()) readings")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(Palette.secondaryText)
                } else {
                    Text(effort.count == 1 ? "1 reading" : "\(effort.count.formatted()) readings")
                        .font(.subheadline).foregroundStyle(Palette.secondaryText)
                }
                if !timer.tracking {
                    Label("Heart rate ended", systemImage: "heart.slash").foregroundStyle(Palette.heart)
                }
            }
        }
    }

    private func start() {
        guard canTrack, receiver.session.current(at: .now) != nil else {
            issue = "Your band hasn’t sent a recent heart rate reading. Check your connection in Live and try again."
            return
        }
        do {
            receiver.run = RunTimer(zones: try log.zones(), sport: chosenSport, trackRoute: trackRoute)
            offset = 0
            trackRoute = false
            receiver.startRouteIfNeeded()
            chosenSport = .run
        } catch {
            issue = "Couldn’t read your zone limits. Check the settings and try again."
        }
    }

    private func row(_ record: RunRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(record.sport.title, systemImage: record.sport.symbol)
                .font(.headline).foregroundStyle(Palette.activity)
            PrecisionValue(value: Duration.seconds(record.seconds).formatted(.units(allowed: [.hours, .minutes, .seconds])),
                           unit: "", size: 27)
            Text(record.start.workoutTime()).font(.subheadline)
            let source = record.storedBand == true ? "Confirmed · Band history" : record.source == .timer ? "Timed with MG" : "Added from MG recording"
            Text(record.healthSyncVersion > 1 ? "\(source) · Edited" : source)
                .font(.subheadline).foregroundStyle(Palette.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }

    private func refresh() {
        guard phase == .active else { return }
        if !update({ try log.read() }) {
            history = []
            historyUnavailable = true
        }
    }

    @discardableResult
    private func update(_ action: () throws -> [RunRecord]) -> Bool {
        do {
            history = try action()
            historyUnavailable = false
            issue = nil
            return true
        } catch RunLog.Failure.overlap {
            issue = "A saved activity overlaps this time. Review your history."
        } catch RestWindow.Failure.overlap {
            issue = "This overlaps a bedtime or nap. Review your times in Sleep."
        } catch RunLog.Failure.stale {
            let latest = try? log.read()
            history = latest ?? []
            historyUnavailable = latest == nil
            issue = "This workout changed. Review the latest version and try again."
        } catch {
            issue = "Couldn’t access your workout log. Unlock your iPhone and try again."
        }
        return false
    }
}

private struct WorkoutWeek: View {
    let history: [RunRecord]
    @Binding var offset: Int
    @Binding var showStrain: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var daySelection

    private struct Day: Identifiable {
        let id: Int
        let date: Date
        let activity: ActivityDay

        var coverage: String {
            activity.seconds > 0 ? NightWindow.duration(activity.seconds) : "No heart rate recorded"
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            let calendar = Calendar.current
            let workouts = Dictionary(grouping: history) { calendar.startOfDay(for: $0.start) }
            let week = NightWindow.offsets(including: offset).compactMap { index -> Day? in
                guard let date = calendar.date(byAdding: .day, value: index, to: clock.date) else { return nil }
                let saved = workouts[calendar.startOfDay(for: date)] ?? []
                return Day(id: index, date: date, activity: ActivityDay(date: date, records: saved, calendar: calendar))
            }
            VStack(alignment: .leading, spacing: 10) {
                if let day = week.first(where: { $0.id == offset }) {
                    let header = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout())
                    header {
                        Text(day.date, format: offset < -6 ? .dateTime.month().day().year() : .dateTime.weekday(.wide).month().day())
                            .font(.headline).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                        if offset != 0 {
                            Button("Today") { offset = 0 }.frame(minHeight: 44)
                        }
                    }
                    if !day.activity.runs.isEmpty {
                        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                         : AnyLayout(HStackLayout(spacing: 14))
                        layout {
                            metric("Heart rate recorded", day.coverage)
                            if let peak = day.activity.peak { metric("Peak heart rate", "\(peak)", unit: "bpm") }
                        }
                        let count = day.activity.runs.count
                        Text(count == 1 ? "1 saved workout" : "\(count) saved workouts")
                            .font(.subheadline).foregroundStyle(Palette.secondaryText)
                    } else {
                        Text(offset == 0 ? "No workouts saved today" : "No saved workouts")
                            .font(.subheadline).foregroundStyle(Palette.secondaryText)
                    }
                }
                if typeSize >= .xxLarge {
                    Picker("Day", selection: $offset) {
                        ForEach(week) { day in
                            Text(day.date, format: .dateTime.weekday().month().day()).tag(day.id)
                        }
                    }
                    .pickerStyle(.menu)
                } else {
                    columns(week)
                }
                Button { showStrain = true } label: {
                    HStack {
                        if typeSize.isAccessibilitySize {
                            Text("Strain and daily load").fixedSize(horizontal: false, vertical: true)
                        } else {
                            Label("Strain and daily load", systemImage: "bolt.fill")
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityHint("Review the day’s recorded effort and which scores are unavailable.")
            }
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
            .tint(Palette.activity)
            .buttonStyle(.borderless)
        }
    }

    private func metric(_ title: String, _ value: String, unit: String = "") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Palette.secondaryText)
            PrecisionValue(value: value, unit: unit, size: 30)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func columns(_ week: [Day]) -> some View {
        let longest = week.map(\.activity.seconds).max() ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(week) { day in
                    let selected = day.id == offset
                    Button { offset = day.id } label: {
                        VStack(spacing: 3) {
                            if longest > 0 {
                                Capsule().fill(Palette.activity.opacity(0.09))
                                    .frame(width: 10, height: 52)
                                    .overlay(alignment: .bottom) {
                                        Capsule().fill(Palette.activity.gradient)
                                            .opacity(selected ? 1 : 0.55)
                                            .frame(height: 52 * day.activity.seconds / longest)
                                    }
                            }
                            Text(day.date, format: .dateTime.weekday(.narrow)).foregroundStyle(Palette.secondaryText)
                            Text(day.date, format: .dateTime.day()).bold().monospacedDigit()
                                .foregroundStyle(selected ? Palette.night : Color.primary)
                                .frame(minWidth: 30, minHeight: 30)
                                .background {
                                    if selected {
                                        Circle().fill(Palette.activity)
                                            .matchedGeometryEffect(id: "day", in: daySelection)
                                    }
                                }
                                .overlay(alignment: .bottom) {
                                    if !day.activity.runs.isEmpty {
                                        Circle().fill(selected ? Palette.night : Palette.activity)
                                            .frame(width: 4, height: 4).padding(.bottom, 2)
                                    }
                                }
                        }
                        .font(.caption)
                        .frame(maxWidth: .infinity, minHeight: 44).padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(day.date.formatted(date: .complete, time: .omitted))
                    .accessibilityValue(day.activity.runs.isEmpty ? "No saved workouts" : day.coverage)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: offset)
            if longest > 0 {
                Text("Heart rate recorded during workouts, by start day")
                    .font(.caption).foregroundStyle(Palette.secondaryText)
            }
        }
    }
}

struct SportPicker: View {
    @Binding var chosenSport: WorkoutSport
    var forNewWorkout = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Menu {
            Picker("Sport", selection: $chosenSport) {
                ForEach(WorkoutSport.allCases, id: \.self) { sport in
                    Label(sport.title, systemImage: sport.symbol).tag(sport)
                }
            }
        } label: {
            HStack(spacing: 8) {
                if forNewWorkout {
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: chosenSport.symbol)
                            .font(.title2.weight(.semibold))
                            .frame(width: 52, height: 52)
                            .background(Palette.activity.opacity(0.14), in: Circle())
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("New workout").lifeCaption().foregroundStyle(Palette.secondaryText)
                        Text(chosenSport.title).font(.title2.bold()).foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if typeSize.isAccessibilitySize {
                    Text(chosenSport.title).fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(chosenSport.title, systemImage: chosenSport.symbol)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.subheadline.weight(.medium))
            }
            .font(.headline)
            .foregroundStyle(Palette.activity)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Sport")
        .accessibilityValue(chosenSport.title)
    }
}
