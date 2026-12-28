import SwiftUI
import Charts
import PhotosUI
import ImageIO

extension EnvironmentValues {
    @Entry var activityHistory: [RunRecord] = []
}

// Activity continues to own tracking, saved records, routes, zones and set logging.
// These review pages receive value snapshots. No preview writes a workout or starts a sensor.
struct ActivityFeatures: View {
    let context: FeatureContext
    @Environment(Receiver.self) private var receiver: Receiver?
    @Environment(\.activityHistory) private var history
    #if DEBUG && targetEnvironment(simulator)
    @State private var detector = WorkoutDetection()
    #endif

    var body: some View {
        let input = ActivityPreview.display(for: context, records: history)
        VStack(alignment: .leading, spacing: 0) {
            heading("Workout review")
            FeatureRow(17, "Activity suggestions", "waveform.path.ecg", "Check start and end times") {
                FeaturePage("Activity suggestions", context: context) {
                    workoutReview(sportFirst: false)
                }
            }
            FeatureRow(18, "Identify a sport", "figure.run", "Choose a label or keep it unknown") {
                FeaturePage("Identify a sport", context: context) {
                    workoutReview(sportFirst: true)
                }
            }
            FeatureRow(19, "Compare and merge", "rectangle.on.rectangle", "Review overlapping workouts") {
                FeaturePage("Compare and merge", context: context) {
                    MergeReview(day: context.day, sources: input.fragments)
                }
            }
            FeatureRow(71, "Edit with Coach", "text.bubble", "Preview a change in words") {
                FeaturePage("Edit with Coach", context: context) {
                    EditProposal(day: context.day, original: input.workout, conflicts: input.otherWorkouts)
                }
            }
            FeatureRow(108, "Activity insights", "chart.bar.xaxis", "Ask about your workout") {
                FeaturePage("Activity insights", context: context) {
                    SessionReview(session: input.workout, recovery: false)
                }
            }
            FeatureRow(113, "Recovery sessions", "leaf", "Review a restorative activity") {
                FeaturePage("Recovery sessions", context: context) {
                    SessionReview(session: input.recovery, recovery: true)
                }
            }

            heading("Movement and fitness")
            FeatureRow(20, "Route & pace", "point.topleft.down.to.point.bottomright.curvepath", "iPhone GPS and movement splits") {
                FeaturePage("Route & pace", context: context) {
                    // Keep saved coordinates local to this screen, outside the sharing preview.
                    let saved = context.sample ? nil : ActivityDay(date: context.day, records: history).latestWorkout(through: .now)
                    if let route = saved?.route ?? input.phoneRoute {
                        RouteView(route: route, sport: saved?.sport ?? .run, actions: { EmptyView() }, expanded: true)
                            .precisionPanel()
                    } else {
                        ContentUnavailableView("No phone route", systemImage: "location.slash", description: Text("Enable the iPhone route when starting an outdoor workout. Froop preserves breaks between usable fixes."))
                    }
                }
            }
            FeatureRow(24, "Strain", "chart.xyaxis.line", "Day and workout contributions") {
                StrainReview(context: context, input: input)
            }
            FeatureRow(25, "Strain target", "scope", "Review your range and what it needs") {
                FeaturePage("Strain target", context: context, calibration: .strainTarget) { TargetReview(target: input.target) }
            }
            FeatureRow(31, "Steps", "shoeprints.fill", "Hourly band readings") {
                BandStepsPage(context: context)
            }
            FeatureRow(32, "Active calories", "flame", "Saved workouts and walking") {
                EnergyPage(context: context)
            }
            FeatureRow(33, "Aerobic capacity", "lungs", "Review VO₂ max by source") {
                FeaturePage("Aerobic capacity", context: context) {
                    CapacityReview(day: context.day, tests: input.tests)
                }
            }

            heading("Training")
            FeatureRow(72, "Build a workout", "wand.and.stars", "Choose a goal and equipment") {
                FeaturePage("Build a workout", context: context) { RoutineBuilder(guided: true) }
            }
            FeatureRow(114, "Routines and supersets", "list.number", "Group movements and time rests") {
                FeaturePage("Routines and supersets", context: context) { RoutineBuilder(guided: false) }
            }
            FeatureRow(27, "Muscular load", "dumbbell", "Separate logged work from effort") {
                FeaturePage("Muscular load", context: context) {
                    StrengthReview(mode: .load, input: input)
                }
            }
            FeatureRow(29, "One-rep maximum", "chart.bar", "Compare sets for the same lift") {
                FeaturePage("One-rep maximum", context: context) { LiftReview(day: context.day, lifts: input.lifts) }
            }
            FeatureRow(30, "Review detected sets", "figure.strengthtraining.traditional", "Check reps before accepting") {
                FeaturePage("Review detected sets", context: context) {
                    StrengthReview(mode: .recognition, input: input)
                }
            }
            FeatureRow(115, "Link exercises", "link", "Match sets to a completed session") {
                FeaturePage("Link exercises", context: context) {
                    StrengthReview(mode: .link, input: input)
                }
            }

            heading("Sharing")
            FeatureRow(87, "Moments", "photo", "Compose a private preview") {
                FeaturePage("Moments", context: context) { ShareComposer(input: input, moment: true) }
            }
            FeatureRow(88, "Workout overlays", "square.on.square", "Choose metrics and mask the route") {
                FeaturePage("Workout overlays", context: context) { ShareComposer(input: input, moment: false) }
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        .onChange(of: Calendar.current.startOfDay(for: context.day)) { detector = WorkoutDetection() }
        #endif
    }

    @ViewBuilder private func workoutReview(sportFirst: Bool) -> some View {
        #if DEBUG && targetEnvironment(simulator)
        if let replay = context.calibration(now: .now).replay {
            if let event = replay.proposal {
                WorkoutReplayReview(replay: replay, event: event, sportFirst: sportFirst, detector: $detector)
                    .id(event.interval)
            } else {
                ContentUnavailableView("No suggested workout", systemImage: "figure.run",
                    description: Text(replay.workoutEvidence == .missingSignal ? "A gap breaks the sample recording." : "No complete sample workout by this date."))
            }
        } else {
            manualReview(sportFirst: sportFirst)
        }
        #else
        manualReview(sportFirst: sportFirst)
        #endif
    }

    @ViewBuilder private func manualReview(sportFirst: Bool) -> some View {
        if context.sample {
            if sportFirst { SportReview() } else { CandidateReview(day: context.day) }
        } else {
            StoredWorkoutReview(day: context.day, sportFirst: sportFirst)
                .id(Calendar.current.startOfDay(for: context.day))
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.title3.weight(.semibold)).padding(.top, 20).padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct StoredWorkoutReview: View {
    let day: Date
    let sportFirst: Bool
    @Environment(Receiver.self) private var receiver: Receiver?
    @Environment(\.scenePhase) private var phase
    @State private var events: [LiveDatabase.StoredActivity]?
    @State private var history = [RunRecord]()
    @State private var hidden = Set<Date>()
    @State private var revision = 0
    @State private var failed = false
    @State private var draft: Draft?

    private struct Draft: Identifiable {
        let event: LiveDatabase.StoredActivity
        let sport: WorkoutSport
        var id: Date { event.id }
    }

    var body: some View {
        if let receiver, !receiver.relaying, receiver.run == nil {
            VStack(alignment: .leading, spacing: 14) {
                if failed {
                    Button("Try reading band history again") { revision += 1 }
                } else if let events {
                    if events.isEmpty {
                        ActivityNote("No suggested workout in saved band history.")
                        if sportFirst { SportReview() } else { CandidateReview(day: day) }
                    }
                    ForEach(events.filter { !hidden.contains($0.id) }) { event in
                        let guess = WorkoutSport.suggestion(movementPerMinute: event.cadence,
                            bpm: event.averageBPM, before: event.id, history: history)
                        ActivityPanel(guess.map { "Possible \($0.title.lowercased())" } ?? "Possible workout") {
                            Text(activityTime(event.interval))
                            Text("\(activityDuration(event.interval.duration)) · \(Int(event.averageBPM.rounded())) bpm average")
                            ActivityNote("Experimental · Band history showed sustained movement and a higher heart rate. Check the sport and times before saving.")
                            Menu("Choose sport and review") {
                                ForEach(WorkoutSport.allCases, id: \.self) { sport in
                                    Button(sport.title) { draft = Draft(event: event, sport: sport) }
                                }
                            }
                            Button("Hide for now") { hidden.insert(event.id) }
                        }
                    }
                    if !hidden.isEmpty { Button("Show hidden suggestions") { hidden.removeAll() } }
                } else { ProgressView("Checking band history") }
            }
            .task(id: [receiver.archiveRevision, revision, phase == .active ? 1 : 0]) {
                guard phase == .active else { return }
                events = nil
                failed = false
                do {
                    let period = Calendar.current.dateInterval(of: .day, for: day)!
                    guard period.start < Date.now else { events = []; return }
                    // Keep the quiet lead-in and allow a workout to finish up to 50 minutes after midnight.
                    let window = DateInterval(start: period.start.addingTimeInterval(-300),
                                              end: min(period.end.addingTimeInterval(3000), .now))
                    let found = try await receiver.recorder.database.storedActivities(in: window)
                    try Task.checkCancellation()
                    let log = RunLog()
                    history = try log.read()
                    let rest = try log.restWindows()
                    events = found.filter { event in
                        event.id >= period.start && event.id < period.end &&
                        !history.contains { $0.start < event.interval.end && event.id < $0.end } &&
                        !rest.contains { $0.start < event.interval.end && event.id < $0.end }
                    }
                } catch { if !Task.isCancelled { failed = true } }
            }
            .sheet(item: $draft, onDismiss: { revision += 1 }) { item in
                RecordedRunView(receiver: receiver, log: RunLog(), sport: item.sport, suggestion: item.event)
            }
        } else {
            ActivityNote("Review band history when your workout and sync are finished.")
        }
    }
}

// Inputs are scoped to the selected day. Suggested, completed and restorative sessions stay distinct.
struct ActivityPreview {
    static func display(for context: FeatureContext, records: [RunRecord] = []) -> Self {
        #if DEBUG && targetEnvironment(simulator)
        if context.sample { return .example(on: context.day, gaps: context.gaps) }
        #endif
        let day = ActivityDay(date: context.day, records: records)
        let now = Date.now
        guard let workout = day.latestWorkout(through: now) else { return Self() }
        var value = Self(workout: .saved(workout))
        value.otherWorkouts = records.compactMap { record in
            guard record.id != workout.id, record.end <= now, record.valid else { return nil }
            return DateInterval(start: record.start, end: record.end)
        }
        if let strength = day.latestWorkout(through: now, sport: .strength) {
            value.strength = .saved(strength)
            value.logged = strength.strengthSets ?? []
            value.lifts = value.logged.map { Lift(date: strength.start, set: $0) }
        }
        return value
    }

    struct Session {
        var interval: DateInterval
        var source: String
        var label: String
        var sport: WorkoutSport?
        var effort: RunEffort?
        var activeSeconds: TimeInterval?

        static func saved(_ record: RunRecord) -> Self {
            Self(interval: DateInterval(start: record.start, end: record.end),
                 source: record.source == .timer ? "Timer · MG heart rate" : "MG recording",
                 label: record.sport.title, sport: record.sport,
                 effort: record.effort, activeSeconds: record.seconds)
        }

        var observations: (effort: RunEffort, active: TimeInterval)? {
            guard let effort, let activeSeconds,
                  RunRecord.fitsElapsedTime(active: activeSeconds, elapsed: interval.duration),
                  effort.valid(active: activeSeconds) else { return nil }
            return (effort, activeSeconds)
        }
    }

    struct Target {
        let current: Double
        let bounds: ClosedRange<Double>
        let basis: String

        var status: String {
            if current < bounds.lowerBound { return "\(strainNumber(bounds.lowerBound - current)) below range" }
            if current > bounds.upperBound { return "\(strainNumber(current - bounds.upperBound)) above range" }
            return "Within range"
        }
    }

    enum Count { case missing, reset, observed(Int) }
    struct Hour { let start: Date; let count: Count; var seconds: Int? }
    struct Energy {
        let activeKcal: Double
        let totalKcal: Double?
        let period: DateInterval
        let method: String
    }
    struct Test: Identifiable {
        enum Source: String, CaseIterable { case measured = "Measured", manual = "Entered", estimated = "Estimated" }
        let id = UUID()
        let date: Date
        let value: Double
        let source: Source
    }
    struct Lift: Identifiable {
        let date: Date
        let set: StrengthSet
        var id: UUID { self.set.id }
    }

    var workout: Session?
    var recovery: Session?
    var strength: Session?
    var otherWorkouts: [DateInterval] = []
    var fragments: [Session] = []
    var hours: [Hour] = []
    var energy: Energy?
    var tests: [Test] = []
    struct LoadSample: Identifiable {
        let id: Date
        let value: Double?
        let event: String?
    }
    var dayLoad: [LoadSample] = []
    var workoutLoad: [LoadSample] = []
    var target: Target?
    var lifts: [Lift] = []
    var detected: [StrengthSet] = []
    var logged: [StrengthSet] = []
    // Local, normalized path segments. Never pass geographical coordinates to the sharing preview.
    var route: [[CGPoint]] = []
    var phoneRoute: WorkoutRoute?

    #if DEBUG && targetEnvironment(simulator)
    static func example(on day: Date, gaps: Bool) -> Self {
        let start = Calendar.current.startOfDay(for: day)
        func at(_ minutes: Int) -> Date { start.addingTimeInterval(Double(minutes) * 60) }
        func session(_ minute: Int, _ duration: Int, _ title: String, _ source: String,
                     _ sport: WorkoutSport? = nil) -> Session {
            Session(interval: DateInterval(start: at(minute), end: at(minute + duration)),
                    source: source, label: title, sport: sport, activeSeconds: Double(duration) * 60)
        }
        var value = Self()
        value.fragments = [session(430, 24, "First interval", "Timer"), session(448, 18, "Second interval", "Recorded HR")]
        value.workout = session(430, 36, "Run", "Timer", .run)
        value.recovery = session(890, 10, "Breathwork", "Restorative session")
        value.strength = session(740, 40, "Weight training", "Timer", .strength)
        func effort(_ seconds: Int, base: Int) -> RunEffort {
            var result = RunEffort(zones: nil)
            for second in 0...seconds where !gaps || !(121..<195).contains(second) {
                result.receive(bpm: base + (second / 40) % 15, elapsed: Double(second), startsSegment: gaps && second == 195)
            }
            return result
        }
        value.workout?.effort = effort(2160, base: 118)
        value.recovery?.effort = effort(600, base: 70)
        value.otherWorkouts = [DateInterval(start: at(489), end: at(505))]
        let counts: [Count] = [.observed(0), .missing, .missing, .observed(18), .observed(0), .observed(64),
                               .observed(84), .observed(1820), .observed(514), .reset, .observed(256), .observed(106),
                               .observed(846), .observed(136), .observed(45), .observed(201)]
        value.hours = counts.enumerated().map {
            let count: Count = !gaps && [1, 2, 9].contains($0.offset) ? .observed(12) : $0.element
            return Hour(start: at($0.offset * 60), count: count)
        }
        value.energy = Energy(activeKcal: 315, totalKcal: gaps ? nil : 1360, period: DateInterval(start: at(0), end: at(960)),
                              method: "Example estimate for the recorded interval, including resting energy in the total.")
        value.tests = [Test(date: at(-20160), value: 42.4, source: .measured),
                       Test(date: at(-10080), value: 43.1, source: .estimated),
                       Test(date: day, value: 43.8, source: .measured)]
        value.dayLoad = [0.0, 0.5, 0.8, 1.2, 1.4, 4.3, 4.6, 4.9, 6.6, 6.8, 7.0].enumerated().map { index, load in
            LoadSample(id: at([0,120,240,420,432,466,600,720,780,840,960][index]),
                       value: gaps && index == 5 ? nil : load,
                       event: index == 5 ? "Run" : index == 8 ? "Strength" : nil)
        }
        value.workoutLoad = [0.0, 0.2, 0.6, 1.5, 2.1, 2.8, 3.0, 3.6].enumerated().map { index, load in
            LoadSample(id: at(430 + [0,2,6,12,18,24,30,36][index]), value: gaps && index == 2 ? nil : load, event: nil)
        }
        if !gaps { value.target = Target(current: 7, bounds: 9...12, basis: "Illustrative range for a day of moderate effort. This example doesn’t prescribe a workout.") }
        func set(_ name: String, _ count: Int, _ load: Int) -> StrengthSet? {
            StrengthSet(exercise: name, reps: String(count), unit: .kg, weight: String(load))
        }
        value.logged = [set("Bench press", 8, 40), set("Bench press", 6, 45), set("Row", 8, 32)].compactMap { $0 }
        value.detected = [set("Bench press", 8, 40), set("Row", 10, 32)].compactMap { $0 }
        value.lifts = [35, 40, 45].enumerated().compactMap { index, kg in
            set("Bench press", 6, kg).map { Lift(date: at((index - 2) * 10080), set: $0) }
        }
        var path = WorkoutRoute()
        for i in 0...216 {
            if gaps && (88...109).contains(i) { continue }
            let t = Double(i) * 10
            let angle = t / 360
            // Fictional local loop close to the origin, never written to the route store.
            _ = path.add(elapsed: t, latitude: 0.009 * sin(angle) + 0.001 * sin(angle * 4),
                         longitude: 0.006 * cos(angle) + 0.002 * cos(angle * 3),
                         horizontalAccuracy: 2, receivedElapsed: t)
        }
        value.phoneRoute = path
        value.route = [[CGPoint(x: 0.08, y: 0.82), CGPoint(x: 0.2, y: 0.58), CGPoint(x: 0.5, y: 0.88),
                        CGPoint(x: 0.63, y: 0.68), CGPoint(x: 0.27, y: 0.18), CGPoint(x: 0.48, y: 0.08)],
                       [CGPoint(x: 0.58, y: 0.19), CGPoint(x: 0.89, y: 0.6), CGPoint(x: 0.84, y: 0.8)]]
        return value
    }
    #endif
}

private func activityTime(_ interval: DateInterval) -> String {
    let start = interval.start.formatted(date: .omitted, time: .shortened)
    let end = interval.end.formatted(date: .omitted, time: .shortened)
    return "\(start) – \(end)"
}

private func activityDuration(_ seconds: TimeInterval) -> String {
    if seconds > 0 && seconds < 1 { return "<1 s" }
    return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
}

private struct ActivityNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(Palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ActivityPanel<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).lifeCaption().foregroundStyle(Palette.secondaryText).accessibilityAddTraits(.isHeader)
            content
        }
        .precisionPanel()
    }
}

private struct DraftAction: View {
    let title: String
    let symbol: String
    let action: () -> Void
    init(_ title: String, _ symbol: String = "checkmark", action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.headline)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(Palette.night).background(Palette.action, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct ReviewBar: View {
    let from: Double
    let to: Double
    let color: Color
    var body: some View {
        GeometryReader { proxy in
            let start = min(1, max(0, from))
            let end = min(1, max(start, to))
            Capsule().fill(Palette.upper)
                .overlay(alignment: .leading) {
                    if end > start {
                        Capsule().fill(color)
                            .frame(width: proxy.size.width * (end - start))
                            .offset(x: proxy.size.width * start)
                    }
                }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

// MARK: - Reviewing time and labels

private struct ReviewPeriod {
    var start: Date
    var end: Date
    let bounds: ClosedRange<Date>
    let source: String

    init(day: Date, session: ActivityPreview.Session?, trimOnly: Bool = false) {
        let midnight = Calendar.current.startOfDay(for: day)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: midnight) ?? day
        // Keep a time-only picker on the requested date, even at the end of a historical day.
        let latest = min(Date.now, tomorrow.addingTimeInterval(-1))
        let last = max(midnight, Calendar.current.dateInterval(of: .minute, for: latest)?.start ?? midnight)
        start = session?.interval.start ?? last
        end = session?.interval.end ?? last
        bounds = trimOnly && session != nil ? start...end : min(midnight, start)...max(last, end)
        source = session?.source ?? "Manual preview"
    }

    var interval: DateInterval? { start < end ? DateInterval(start: start, end: end) : nil }
}

private struct TimeFields: View {
    @Binding var value: ReviewPeriod
    var body: some View {
        ActivityNote(value.source)
        DatePicker("Start", selection: $value.start, in: value.bounds, displayedComponents: .hourAndMinute)
            .frame(minHeight: 44)
        DatePicker("End", selection: $value.end, in: value.bounds, displayedComponents: .hourAndMinute)
            .frame(minHeight: 44)
        if let time = value.interval {
            LabeledContent("Duration", value: activityDuration(time.duration))
        } else {
            ActivityNote("Choose a start earlier than the end.")
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct WorkoutReplayReview: View {
    let replay: DetectionReplay
    let event: WorkoutDetection.Proposal
    let sportFirst: Bool
    @Binding var detector: WorkoutDetection
    @State private var period: ReviewPeriod
    @State private var sport: WorkoutSport?
    @State private var rejected = false

    init(replay: DetectionReplay, event: WorkoutDetection.Proposal, sportFirst: Bool, detector: Binding<WorkoutDetection>) {
        self.replay = replay
        self.event = event
        self.sportFirst = sportFirst
        _detector = detector
        let session = ActivityPreview.Session(interval: event.interval, source: "Motion and heart rate", label: "Suggestion")
        _period = State(initialValue: ReviewPeriod(day: event.interval.start, session: session, trimOnly: true))
        _sport = State(initialValue: event.sport)
    }

    var body: some View {
        ActivityPanel("Suggested workout") {
            Label(event.sport?.title ?? "Unknown sport", systemImage: event.sport?.symbol ?? "questionmark.circle")
                .font(.title2.bold()).foregroundStyle(Palette.activity)
            Text(activityTime(event.interval)).font(.headline.monospacedDigit())
            if replay.workoutEvidence != .available {
                ActivityNote("Unverified sample · Review only. This workout earns no calibration credit.")
            }
            ActivityNote("Sustained movement and a higher heart rate. Suggested at \(event.detectedAt.formatted(date: .omitted, time: .shortened)) after movement settled.")
        }
        if let result = detector.reviews.first(where: { $0.detected == event.interval }) {
            ActivityPanel("Your review") {
                if let accepted = result.accepted {
                    Label(result.sport?.title ?? "Unknown sport", systemImage: "checkmark.circle")
                    Text(activityTime(accepted)).monospacedDigit()
                } else {
                    Text("Suggestion dismissed")
                }
                Button("Undo review") { detector = WorkoutDetection() }.frame(minHeight: 44)
            }
        } else {
            ActivityPanel("Review suggestion") {
                if sportFirst { sportPicker }
                ReviewBar(from: period.start.timeIntervalSince(event.interval.start) / event.interval.duration,
                          to: period.end.timeIntervalSince(event.interval.start) / event.interval.duration, color: Palette.activity)
                TimeFields(value: $period)
                if !sportFirst { sportPicker }
            }
            let changed = period.interval != event.interval || sport != event.sport
            if changed && sport == nil { ActivityNote("Choose a sport to correct this suggestion.") }
            if rejected { ActivityNote("This suggestion changed. Reopen the review to check the latest times.") }
            DraftAction(changed ? "Review correction" : "Confirm suggestion") {
                if !changed { apply(.confirm) }
                else if let span = period.interval, let sport { apply(.correct(span, sport)) }
            }
            .disabled(period.interval == nil || (changed && sport == nil))
            Button("Dismiss suggestion") { apply(.dismiss) }.frame(minHeight: 44)
        }
        ActivityNote("Sample review only. Nothing is added to your workout log.")
    }

    private var sportPicker: some View {
        LabeledContent("Sport") {
            Picker("Sport", selection: $sport) {
                if event.sport == nil { Text("Unknown").tag(WorkoutSport?.none) }
                ForEach(WorkoutSport.allCases, id: \.self) { sport in
                    Label(sport.title, systemImage: sport.symbol).tag(Optional(sport))
                }
            }.labelsHidden().pickerStyle(.menu).frame(minHeight: 44)
        }
    }

    private func apply(_ decision: WorkoutDetection.Decision) {
        rejected = !detector.review(event, decision: decision, at: .now, in: replay.epochs)
    }
}
#endif

private struct CandidateReview: View {
    @State private var period: ReviewPeriod
    @State private var decision: String?

    init(day: Date) {
        _period = State(initialValue: ReviewPeriod(day: day, session: nil))
    }

    var body: some View {
        ActivityPanel("No suggested workout") {
            ActivityNote("Froop looks for sustained movement alongside a change in heart rate. You can choose a time to review below.")
            TimeFields(value: $period).disabled(decision != nil)
        }
        if let decision {
            Label(decision, systemImage: "checkmark.circle").font(.headline)
            Button("Undo review") { self.decision = nil }.frame(minHeight: 44)
        } else {
            DraftAction("Keep this interval") {
                if let interval = period.interval { decision = "In review · \(activityTime(interval))" }
            }.disabled(period.interval == nil)
        }
        ActivityNote("A time window alone can’t establish which sport you did.")
    }
}

private struct SportReview: View {
    @State private var choice: WorkoutSport?
    @State private var decided = false

    var body: some View {
        ActivityPanel("Original suggestion") {
            Label("Unknown sport", systemImage: "questionmark.circle").font(.title2.weight(.semibold))
            ActivityNote("No classified movement for this date. Try a manual label below.")
        }
        ActivityPanel("Your classification") {
            Picker("Sport", selection: $choice) {
                Text("Unknown").tag(WorkoutSport?.none)
                ForEach(WorkoutSport.allCases, id: \.self) { sport in
                    Label(sport.title, systemImage: sport.symbol).tag(Optional(sport))
                }
            }
            .pickerStyle(.menu).frame(minHeight: 44)
            .onChange(of: choice) { decided = false }
            if decided {
                Label("Manual choice · \(choice?.title ?? "Unknown")", systemImage: "checkmark.circle")
            } else {
                DraftAction(choice == nil ? "Leave unclassified" : "Use manual label") { decided = true }
            }
        }
        ActivityNote("Only label a sport you recognize. A rise in heart rate alone can have many causes.")
    }
}

private struct MergeReview: View {
    @State private var first: ReviewPeriod
    @State private var second: ReviewPeriod
    @State private var decision = "Hold"

    init(day: Date, sources: [ActivityPreview.Session]) {
        _first = State(initialValue: ReviewPeriod(day: day, session: sources.first))
        _second = State(initialValue: ReviewPeriod(day: day, session: sources.dropFirst().first))
    }

    var body: some View {
        if let a = first.interval, let b = second.interval {
            let start = min(a.start, b.start)
            let total = max(a.end, b.end).timeIntervalSince(start)
            let overlap = a.intersection(with: b)?.duration ?? 0
            let union = a.duration + b.duration - overlap
            ActivityPanel("Time comparison") {
                PrecisionValue(value: activityDuration(union), unit: "distinct time", size: 30)
                intervalRow("A", a, start, total, Palette.activity)
                intervalRow("B", b, start, total, Palette.sleep)
                LabeledContent("Overlap", value: activityDuration(overlap))
                LabeledContent("Between segments", value: activityDuration(max(0, total - union)))
                ActivityNote("Overlapping time counts once. Both recordings keep their original heart rate and GPS readings.")
            }
            Picker("If these are duplicates", selection: $decision) {
                ForEach(["Hold", "Keep A", "Keep B", "Combine"], id: \.self) { Text($0) }
            }.pickerStyle(.menu)
            if decision == "Hold" {
                ActivityNote("Review both sources before choosing a result.")
            } else {
                LabeledContent("Preview duration", value: activityDuration(decision == "Keep A" ? a.duration : decision == "Keep B" ? b.duration : union))
            }
        } else {
            ActivityNote("Choose two intervals on this date to compare overlaps. Your originals stay separate.")
        }
        ActivityPanel("Segment A") { TimeFields(value: $first) }
        ActivityPanel("Segment B") { TimeFields(value: $second) }
            .onChange(of: first.interval) { decision = "Hold" }
            .onChange(of: second.interval) { decision = "Hold" }
    }

    @ViewBuilder private func intervalRow(_ name: String, _ slice: DateInterval, _ start: Date, _ length: Double, _ color: Color) -> some View {
        LabeledContent(name, value: activityTime(slice)).monospacedDigit()
        ReviewBar(from: slice.start.timeIntervalSince(start) / length, to: slice.end.timeIntervalSince(start) / length, color: color)
    }
}

private struct EditProposal: View {
    let conflicts: [DateInterval]
    @State private var period: ReviewPeriod
    @State private var sport: WorkoutSport
    @State private var instruction = ""
    @State private var confirmed = false

    init(day: Date, original: ActivityPreview.Session?, conflicts: [DateInterval]) {
        _period = State(initialValue: ReviewPeriod(day: day, session: original))
        _sport = State(initialValue: original?.sport ?? .run)
        self.conflicts = conflicts
    }

    private var proposal: (WorkoutSport, DateInterval)? {
        guard let interval = period.interval else { return nil }
        let words = instruction.lowercased().split(separator: " ").map(String.init)
        if words.starts(with: ["change", "to"]),
           let type = WorkoutSport.allCases.first(where: { $0.title.lowercased() == words.dropFirst(2).joined(separator: " ") }) {
            return type == sport ? nil : (type, interval)
        }
        guard words.count == 4, words.first == "trim", ["first", "last"].contains(words[1]),
              ["minute", "minutes", "min"].contains(words[3]), let count = Int(words[2]), count > 0,
              Double(count) * 60 < interval.duration else { return nil }
        let delta = Double(count) * 60
        return (sport, DateInterval(start: interval.start.addingTimeInterval(words[1] == "first" ? delta : 0),
                                    end: interval.end.addingTimeInterval(words[1] == "last" ? -delta : 0)))
    }

    var body: some View {
        ActivityPanel("Original workout") {
            SportPicker(chosenSport: $sport)
            TimeFields(value: $period)
        }
        .onChange(of: instruction) { confirmed = false }
        .onChange(of: period.interval) { confirmed = false }
        .onChange(of: sport) { confirmed = false }
        ActivityPanel("Describe one change") {
            TextField("Trim first 5 minutes", text: $instruction, axis: .vertical).textFieldStyle(.roundedBorder)
            Menu("Try a command", systemImage: "text.bubble") {
                ForEach(["Trim first 5 minutes", "Trim last 2 minutes", "Change to walk", "Change to cycling"], id: \.self) { command in
                    Button(command) { instruction = command }
                }
            }.frame(minHeight: 44)
            ActivityNote("Local commands only. Trim the first or last minutes or change to a listed sport.")
        }
        if let (updated, interval) = proposal, let original = period.interval {
            ActivityPanel("Review change") {
                LabeledContent(sport.title, value: activityTime(original))
                Divider()
                Label(updated.title, systemImage: updated.symbol).foregroundStyle(Palette.activity)
                Text(activityTime(interval)).font(.title3.bold())
                if conflicts.contains(where: { ($0.intersection(with: interval)?.duration ?? 0) > 0 }) {
                    ActivityNote("Another workout overlaps this time. Adjust the original bounds before continuing.")
                } else if confirmed {
                    Label("Draft confirmed · original unchanged", systemImage: "checkmark.circle")
                } else {
                    DraftAction("Confirm draft") { confirmed = true }
                }
            }
        } else if !instruction.isEmpty {
            ActivityNote("Check your interval and spelling. A change must leave some workout time and differ from the original.")
        }
    }
}

// MARK: - Movement and fitness

struct TargetReview: View {
    let target: ActivityPreview.Target?
    @State private var includeRequirements = false
    @State private var minutes = 0

    var body: some View {
        ActivityPanel("Daily strain target") {
            if let target, (0...21).contains(target.current),
               target.bounds.lowerBound >= 0, target.bounds.upperBound <= 21 {
                let lower = target.bounds.lowerBound
                let upper = target.bounds.upperBound
                HStack {
                    StrainDial(score: target.current, range: target.bounds)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Target range").lifeCaption().foregroundStyle(Palette.secondaryText)
                        PrecisionValue(value: "\(lower.formatted())–\(upper.formatted())", unit: "", size: 36)
                        Text(target.status).font(.subheadline.weight(.medium)).foregroundStyle(Palette.activity)
                    }
                }
                ReviewBar(from: lower / 21, to: upper / 21, color: Palette.action)
                    .overlay {
                        GeometryReader { proxy in
                            Capsule().fill(Palette.activity).frame(width: 4, height: 22)
                                .position(x: target.current / 21 * proxy.size.width, y: 5)
                        }
                    }
                    .padding(.top, 10)
                HStack {
                    Text("0")
                    Spacer()
                    Label("Current", systemImage: "rectangle.portrait.fill").foregroundStyle(Palette.activity)
                    Label("Target", systemImage: "capsule.fill").foregroundStyle(Palette.action)
                    Spacer()
                    Text("21")
                }.font(.caption.weight(.medium))
                ActivityNote(target.basis)
            } else {
                Label("No target for this day", systemImage: "scope").font(.title3.bold())
                ActivityNote("Froop needs your recovery score and recent activity to suggest a target.")
            }
            Divider()
            DisclosureGroup("What goes into a target?", isExpanded: $includeRequirements) {
                ActivityNote("Your target depends on how well you recovered and how hard you’ve been training. Workout time alone can’t tell us that.")
                    .padding(.top, 8)
            }
            .frame(minHeight: 44)
        }
        ActivityPanel("Plan by time") {
            Stepper(minutes == 0 ? "No time goal" : "\(minutes) min of activity", value: $minutes, in: 0...720, step: 5)
            ActivityNote("Try a time goal here. It won’t be saved or converted to strain points.")
        }
    }
}

private struct DayEnergy {
    let workout: ActiveEnergy?
    let walking: Double?
    let steps: Int

    init(date: Date, records: [RunRecord], hours: [LiveDatabase.StepHour], profile: RunLog.EnergyProfile) {
        workout = ActiveEnergy.workouts(on: date, records: records, weightKg: profile.kg)
        let count = hours.reduce(0) { $0 + $1.outsideWorkout }
        steps = count
        walking = profile.stepMeters.flatMap {
            ActiveEnergy.walkingKcal(steps: count, stepLengthMeters: $0, weightKg: profile.kg)
        }
    }

    var kcal: Double? {
        guard workout != nil || walking != nil else { return nil }
        return (workout?.activeKcal ?? 0) + (walking ?? 0)
    }

    static func intervals(_ records: [RunRecord], on date: Date) -> [DateInterval] {
        guard let day = Calendar.current.dateInterval(of: .day, for: date) else { return [] }
        return records.compactMap { item in
            guard item.start < day.end, item.end > day.start, item.end <= .now, item.valid else { return nil }
            return DateInterval(start: item.start, end: item.end)
        }
    }
}

private struct EnergyPage: View {
    let context: FeatureContext
    @Environment(Receiver.self) private var receiver: Receiver?
    @State private var profile: RunLog.EnergyProfile?
    @State private var records: [RunRecord]?
    @State private var failed = false
    @State private var editing = false

    var body: some View {
        if context.sample {
            FeaturePage("Energy", context: context) {
                EnergyReview(energy: ActivityPreview.display(for: context).energy)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(context.day, format: .dateTime.weekday(.wide).month().day()).font(.subheadline)
                    if failed {
                        Button("Couldn’t load your activity. Try again", action: load)
                    } else if let records {
                        if let profile, let receiver {
                            if profile.stepMeters == nil || receiver.relaying {
                                result(records, [], profile)
                            } else {
                                StepReadings(day: context.day, receiver: receiver,
                                             exclusions: DayEnergy.intervals(records, on: context.day)) { hours, _ in
                                    result(records, hours, profile)
                                }
                            }
                        } else {
                            Text("Add your weight to estimate calories from saved workouts. Add your step length to include walking outside workouts.")
                        }
                        Button(profile == nil ? "Set up active calories" : "Edit weight and step length") { editing = true }
                            .buttonStyle(.bordered).frame(minHeight: 44)
                        ActivityNote("Estimates use your current settings for every date. Your weight and step length stay on this iPhone.")
                    } else {
                        ProgressView()
                    }
                }.padding(PrecisionLayout.margin).padding(.bottom, PrecisionLayout.dockClearance)
            }
            .background { LifeBackdrop() }.navigationTitle("Active calories").navigationBarTitleDisplayMode(.inline)
            .privacySensitive().onAppear(perform: load)
            .sheet(isPresented: $editing) {
                EnergySettings(profile: profile) {
                    receiver?.energyRevision += 1
                    load()
                }
            }
        }
    }

    private func load() {
        do {
            let log = RunLog()
            records = try log.read()
            profile = try log.energyProfile()
            failed = false
        } catch { failed = true }
    }

    private func result(_ records: [RunRecord], _ hours: [LiveDatabase.StepHour], _ profile: RunLog.EnergyProfile) -> some View {
        let day = DayEnergy(date: context.day, records: records, hours: hours, profile: profile)
        return ActivityPanel("Estimated active energy") {
            if let kcal = day.kcal {
                PrecisionValue(value: kcal.formatted(.number.precision(.fractionLength(0))), unit: "kcal", size: 40)
                ReviewBar(from: 0, to: (day.workout?.activeKcal ?? 0) / kcal, color: Palette.activity)
                if let workout = day.workout {
                    LabeledContent("Workouts · \(NightWindow.duration(workout.seconds))", value: "\(Int(workout.activeKcal.rounded())) kcal")
                    ActivityNote(workout.usedGPS ? "Uses GPS distance for qualifying walks and runs, and activity type and time for the rest." : "Based on your weight, activity type and time in saved workouts.")
                }
                if let walking = day.walking {
                    LabeledContent("Walking · \(day.steps.formatted()) steps", value: "\(Int(walking.rounded())) kcal")
                    ActivityNote("Only recorded steps outside workout times count here. We treat them as level walking.")
                }
            } else {
                Text("No estimate for this day").font(.headline)
                ActivityNote("Save a workout or record steps with your band. Missing time doesn’t count as zero.")
            }
            if profile.stepMeters == nil {
                ActivityNote("Add your step length to include walking outside workouts.")
            } else if hours.allSatisfy({ $0.seconds == 0 }) {
                ActivityNote("No live step readings available. Stored movement isn’t counted as steps.")
            }
            ActivityNote("Experimental · Excludes resting energy and unrecorded activity.")
        }
    }
}

private struct EnergySettings: View {
    let profile: RunLog.EnergyProfile?
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pounds = false
    @State private var weight: Double?
    @State private var length: Double?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Weight") {
                    Picker("Units", selection: $pounds) {
                        Text("kg").tag(false)
                        Text("lb").tag(true)
                    }.pickerStyle(.segmented)
                    .onChange(of: pounds) { _, lb in
                        weight = weight.map { lb ? $0 / 0.45359237 : $0 * 0.45359237 }
                    }
                    TextField(pounds ? "Weight in pounds" : "Weight in kilograms", value: $weight, format: .number)
                        .keyboardType(.decimalPad)
                }
                Section {
                    TextField("Step length in cm (optional)", value: $length, format: .number)
                        .keyboardType(.decimalPad)
                } header: {
                    Text("Walking outside workouts")
                } footer: {
                    Text("Walk 10 normal steps. Divide the distance in centimeters by 10. Leave this blank for workouts only.")
                }
                if failed { Text("Couldn’t save your settings. Try again.").foregroundStyle(Palette.heart) }
                if profile != nil {
                    Button("Remove calorie settings", role: .destructive) { save(nil) }
                }
            }
            .navigationTitle("Active calories").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    let input = RunLog.EnergyProfile(kg: (weight ?? 0) * (pounds ? 0.45359237 : 1), stepMeters: length.map { $0 / 100 })
                    Button("Save") { save(input) }.disabled(!input.valid)
                }
            }
            .onAppear { weight = profile?.kg; length = profile?.stepMeters.map { $0 * 100 } }
        }
    }

    private func save(_ value: RunLog.EnergyProfile?) {
        do {
            try RunLog().saveEnergyProfile(value)
            saved()
            dismiss()
        } catch { failed = true }
    }
}

struct DailyActivityStrip: View {
    let date: Date
    let day: ActivityDay
    let records: [RunRecord]
    let failed: Bool
    let openActivity: () -> Void
    let receiver: Receiver
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var stepsOpen = false
    @State private var energyOpen = false

    @State private var profile: RunLog.EnergyProfile?

    var body: some View {
        let context = FeatureContext(day: date)
        Group {
            if context.sample || receiver.relaying {
                panel(context, hours: [], count: nil)
            } else {
                StepReadings(day: date, receiver: receiver, compact: true,
                             exclusions: DayEnergy.intervals(records, on: date)) { hours, totals in
                    panel(context, hours: hours, count: totals.live)
                }
            }
        }
        .task(id: receiver.energyRevision) {
            profile = context.sample ? nil : try? RunLog().energyProfile()
        }
    }

    private func panel(_ context: FeatureContext, hours: [LiveDatabase.StepHour], count: Int?) -> some View {
        let kcal = failed || receiver.relaying ? nil : profile.flatMap {
            DayEnergy(date: date, records: records, hours: hours, profile: $0).kcal
        }
        let preview = ActivityPreview.display(for: context)
        let meters = failed ? nil : day.runs.compactMap { $0.route?.distanceMeters }.reduce(0, +)
        let seconds = failed ? nil : day.runs.reduce(0) { $0 + $1.seconds }
        let distance = context.sample ? (context.gaps ? nil : 5240.0) : meters
        let duration = context.sample ? preview.workout?.activeSeconds : seconds
        return VStack(spacing: 6) {
            Button(action: openActivity) {
                HStack {
                    Text("Daily activity").font(.subheadline.bold())
                    Spacer()
                    if context.sample { Text("Sample").font(.caption) }
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .padding(.vertical, -8)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4),
                                     count: typeSize.isAccessibilitySize ? 1 : typeSize > .large ? 2 : 4), spacing: 14) {
                Button { stepsOpen = true } label: {
                    if context.sample {
                        let count = preview.hours.compactMap { hour -> Int? in
                            if case .observed(let value) = hour.count { return value }
                            return nil
                        }.reduce(0, +)
                        metric("Steps", "shoeprints.fill", Palette.pulse, count.formatted())
                    } else {
                        metric("Steps", "shoeprints.fill", Palette.pulse, count?.formatted())
                    }
                }.accessibilityHint("Review experimental step counts by hour")
                Button { energyOpen = true } label: {
                    metric("Calories", "flame.fill", Palette.heart, (context.sample ? preview.energy?.activeKcal : kcal)?.formatted(.number.precision(.fractionLength(0))), "kcal")
                }
                Button(action: openActivity) {
                    let km = distance.flatMap { $0 > 0 ? ($0 / 1000).formatted(.number.precision(.fractionLength(1...2))) : nil }
                    metric("Distance", "location.fill", Palette.activity, km, "km")
                }.accessibilityHint("Distance from saved GPS workouts")
                Button(action: openActivity) {
                    let minutes = duration.flatMap { $0 > 0 ? ($0 < 60 ? "<1" : Int($0 / 60).formatted()) : nil }
                    metric("Active", "timer", Palette.stress, minutes, "min")
                }.accessibilityHint("Time in saved workouts")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, PrecisionLayout.panelInset).padding(.vertical, 9)
        .precisionSurface(tint: Palette.activity)
        .sheet(isPresented: $stepsOpen) {
            NavigationStack {
                BandStepsPage(context: context).toolbar { Button("Done") { stepsOpen = false } }
            }
        }
        .sheet(isPresented: $energyOpen) {
            NavigationStack {
                EnergyPage(context: context)
                    .toolbar { Button("Done") { energyOpen = false } }
            }
        }
    }

    private func metric(_ title: LocalizedStringKey, _ symbol: String, _ tint: Color,
                        _ value: String?, _ unit: String = "") -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(tint).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value ?? "—").font(.headline).monospacedDigit()
                if !unit.isEmpty { Text(unit).font(.caption2) }
            }.lineLimit(1).minimumScaleFactor(0.74)
            Text(title).font(.caption).foregroundStyle(Palette.secondaryText)
        }
        .frame(maxWidth: .infinity).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(value.map { "\($0) \(unit)" } ?? "Unavailable")
    }
}

private struct StepReadings<Content: View>: View {
    let day: Date
    let receiver: Receiver
    var compact = false
    var exclusions: [DateInterval] = []
    @ViewBuilder let content: ([LiveDatabase.StepHour], LiveDatabase.StepTotals) -> Content
    private struct Request: Equatable {
        let day: Date
        let revision: Int
        let cutoff: Date
        let retry: Bool
        let exclusions: [DateInterval]
    }

    @State private var loaded: (Request, [LiveDatabase.StepHour])?
    @State private var failed: Request?
    @State private var retry = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            let start = Calendar.current.startOfDay(for: day)
            let current = Calendar.current.isDate(start, inSameDayAs: clock.date)
            let key = Request(day: start, revision: receiver.archiveRevision,
                              cutoff: current ? Date(timeIntervalSinceReferenceDate: floor(clock.date.timeIntervalSinceReferenceDate / 60) * 60) : start, retry: retry, exclusions: exclusions)
            Group {
                if failed == key, compact {
                    content([], .init(hours: []))
                } else if failed == key {
                    Button("Couldn’t read movement. Try again") { retry.toggle() }.frame(minHeight: 44)
                } else if let loaded, loaded.0.day == key.day, loaded.0.revision == key.revision,
                          loaded.0.exclusions == key.exclusions, loaded.0.retry == key.retry, loaded.0.cutoff <= key.cutoff {
                    content(loaded.1, .init(hours: loaded.1))
                } else {
                    if compact { content([], .init(hours: [])) } else { ProgressView("Checking movement…") }
                }
            }
            .task(id: key) {
                do {
                    let hours = try await receiver.recorder.database.stepHours(on: start, through: clock.date, excluding: exclusions)
                    if !Task.isCancelled { loaded = (key, hours) }
                } catch {
                    if !Task.isCancelled { failed = key }
                }
            }
        }
    }
}

struct BandStepLink: View {
    let day: Date
    @Environment(Receiver.self) private var receiver: Receiver?
    @Environment(\.scenePhase) private var phase
    @State private var showing = false

    var body: some View {
        Group {
            if FeatureContext(day: day).sample {
                Button("Steps · View by hour", systemImage: "shoeprints.fill") { showing = true }
                    .frame(minHeight: 44)
            } else if let receiver, phase == .active, !receiver.relaying {
                StepReadings(day: day, receiver: receiver) { _, totals in
                    Button { showing = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "shoeprints.fill").foregroundStyle(Palette.activity)
                            VStack(alignment: .leading, spacing: 5) {
                                if let count = totals.live {
                                    row("Recorded steps", count, totals.liveSeconds)
                                }
                                if let count = totals.stored {
                                    row("Stored movement", count, totals.storedSeconds)
                                }
                                if totals.live == nil && totals.stored == nil {
                                    Text("Steps").font(.subheadline.bold())
                                    Text("No readings for this day").font(.footnote).foregroundStyle(Palette.secondaryText)
                                } else if totals.stored != nil {
                                    Text("Stored changes may differ from steps.").font(.footnote).foregroundStyle(Palette.secondaryText)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Palette.secondaryText)
                        }
                        .multilineTextAlignment(.leading).frame(minHeight: 52).contentShape(Rectangle())
                    }
                    .accessibilityHint("Review hourly movement from your band")
                }
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showing) {
            NavigationStack {
                BandStepsPage(context: FeatureContext(day: day))
                    .toolbar { Button("Done") { showing = false } }
            }
        }
    }

    private func row(_ title: String, _ count: Int, _ seconds: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent(title, value: count.formatted()).font(.subheadline.bold()).monospacedDigit()
            Text("Experimental · \(NightWindow.duration(Double(seconds))) recorded")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
        }
    }
}

struct BandStepsPage: View {
    let context: FeatureContext
    @Environment(Receiver.self) private var receiver: Receiver?
    @Environment(\.scenePhase) private var phase
    @State private var stored = false

    var body: some View {
        FeaturePage("Steps", context: context, calibration: .steps) {
            if context.sample {
                StepReview(hours: ActivityPreview.display(for: context).hours)
            } else if let receiver, !receiver.relaying, phase == .active {
                StepReadings(day: context.day, receiver: receiver) { hours, totals in
                    let hasHistory = totals.stored != nil
                    let hasLive = totals.live != nil
                    let history = hasHistory && (stored || !hasLive)
                    if hasHistory && hasLive {
                        Picker("Step counter source", selection: $stored) {
                            Text("Live").tag(false)
                            Text("Stored").tag(true)
                        }
                        .pickerStyle(.segmented)
                        let overlap = totals.overlapSeconds
                        ActivityNote(overlap > 0
                            ? "Both sources cover \(overlap.formatted()) of the same seconds. We keep their counts separate."
                            : "Live and stored readings use different counters. We show them separately.")
                    }
                    let chart = hours.map { hour in
                        ActivityPreview.Hour(start: hour.start,
                            count: (history ? hour.storedChange : hour.change).map(ActivityPreview.Count.observed) ?? .missing,
                            seconds: history ? hour.storedSeconds : hour.seconds)
                    }
                    StepReview(hours: chart, fromBand: true, stored: history).id(history)
                }
                if Calendar.current.isDateInToday(context.day) { SensorLinkRow(receiver: receiver) }
            } else {
                ActivityNote("Saved band readings are unavailable right now.")
            }
        }
    }
}

private struct StepReview: View {
    let hours: [ActivityPreview.Hour]
    var fromBand = false
    var stored = false
    @State private var goal = 0
    @State private var selection = 0
    private var counts: [Int] {
        hours.compactMap { if case let .observed(n) = $0.count, n >= 0 { n } else { nil } }
    }

    var body: some View {
        let values = counts
        let sum = values.reduce(0, +)
        ActivityPanel(stored ? "Stored movement counter" : fromBand ? "Band step counter" : "Recorded steps") {
            if hours.isEmpty || (fromBand && values.isEmpty) {
                ActivityNote("No step count is available for this day. Blank hours don’t mean you took zero steps.")
            } else {
                PrecisionValue(value: values.isEmpty ? "—" : sum.formatted(), unit: stored ? "increments" : fromBand ? "counted" : "steps", size: 38)
                if stored {
                    ActivityNote("Shown by the time saved on your band. We haven’t verified that each increase represents a step.")
                } else if fromBand {
                    ActivityNote("This shows changes in the band’s counter during recorded periods. It can miss short walks. Your daily total is unknown.")
                }
                Text("Hours with readings · \(values.count) of \(hours.count) shown")
                    .font(.subheadline).foregroundStyle(Palette.secondaryText)
                let peak = Double(max(1, values.max() ?? 1))
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(hours.indices, id: \.self) { i in
                        VStack(spacing: 5) {
                            Spacer(minLength: 0)
                            switch hours[i].count {
                            case .observed(let n) where n > 0:
                                RoundedRectangle(cornerRadius: 2).fill(i == selection ? Palette.action : Palette.activity)
                                    .frame(height: max(3, Double(n) / peak * 86))
                            case .observed(0): Circle().fill(Palette.activity).frame(width: 5, height: 5)
                            case .reset: Image(systemName: "arrow.counterclockwise").font(.caption2)
                            default: Text("–").foregroundStyle(Palette.secondaryText)
                            }
                            Rectangle().fill(i == selection ? Palette.action : .clear).frame(height: 2)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 102).accessibilityHidden(true)
                .overlay {
                    GeometryReader { proxy in
                        Color.clear.contentShape(Rectangle()).onTapGesture { point in
                            guard proxy.size.width > 0 else { return }
                            selection = min(hours.count - 1, max(0, Int(point.x / proxy.size.width * Double(hours.count))))
                        }
                    }
                }
                if let first = hours.first, let last = hours.last {
                    HStack {
                        Text(first.start, format: .dateTime.hour().minute())
                        Spacer()
                        Text(last.start.addingTimeInterval(3600), format: .dateTime.hour().minute())
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(Palette.secondaryText)
                }
                if hours.indices.contains(selection) {
                    let hour = hours[selection]
                    Stepper(value: $selection, in: 0...(hours.count - 1)) {
                        VStack(alignment: .leading) {
                            Text(hour.start, format: .dateTime.hour().minute().timeZone())
                            switch hour.count {
                            case .observed(let n) where n >= 0:
                                if let seconds = hour.seconds {
                                    Text("+\(n.formatted()) in \(Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))) recorded").font(.headline)
                                } else { Text("\(n.formatted()) steps").font(.headline) }
                            case .reset: Text("Counter reset")
                            default: Text("No reading")
                            }
                        }
                    }
                }
                ActivityNote(fromBand ? "• No change    – No reading" : "• Zero    – Missing    ↺ Reset")
                    .onAppear {
                        if fromBand, let first = hours.firstIndex(where: { ($0.seconds ?? 0) > 0 }) { selection = first }
                    }
            }
            if !fromBand {
                Stepper(goal == 0 ? "Set a step goal" : "Goal · \(goal.formatted())", value: $goal, in: 0...100_000, step: 500)
            }
            if !fromBand && goal > 0 && !values.isEmpty {
                ProgressView(value: Double(min(sum, goal)), total: Double(goal)).tint(Palette.activity)
                if sum >= goal {
                    ActivityNote("Goal reached.")
                } else if values.count < hours.count {
                    ActivityNote("\((goal - sum).formatted()) short of your goal so far. Some hours are missing.")
                } else {
                    ActivityNote("\((goal - sum).formatted()) steps to go.")
                }
            }
        }
        DisclosureGroup("How are missing hours handled?") {
            ActivityNote("Only band readings count. Gaps stay blank.")
                .padding(.top, 8)
        }.frame(minHeight: 44)
    }
}

private struct EnergyReview: View {
    let energy: ActivityPreview.Energy?
    @State private var unit = "kcal"
    @State private var total = false

    private func value(_ kcal: Double) -> String {
        (kcal * (unit == "kcal" ? 1 : 4.184)).formatted(.number.precision(.fractionLength(0)))
    }

    var body: some View {
        Picker("Energy", selection: $total) {
            Text("Active").tag(false)
            Text("Total").tag(true)
        }.pickerStyle(.segmented)
        ActivityPanel(total ? "Total energy" : "Active energy") {
            if let energy, energy.activeKcal.isFinite, energy.activeKcal >= 0 {
                if total, let all = energy.totalKcal, all.isFinite, all >= energy.activeKcal {
                    PrecisionValue(value: value(all), unit: unit, size: 38)
                    if all > 0 { ReviewBar(from: 0, to: energy.activeKcal / all, color: Palette.activity) }
                    LabeledContent("Active", value: "\(value(energy.activeKcal)) \(unit)")
                    LabeledContent("Resting", value: "\(value(all - energy.activeKcal)) \(unit)")
                } else if !total {
                    PrecisionValue(value: value(energy.activeKcal), unit: unit, size: 38)
                } else {
                    ActivityNote("There’s no resting energy estimate for this time.")
                }
                Text(activityTime(energy.period)).font(.headline)
                ActivityNote(energy.method)
            } else {
                ActivityNote(total ? "Total energy includes what you burn at rest and while moving. Both estimates are needed."
                                   : "Froop can’t yet estimate how much energy you used while moving.")
            }
            Picker("Unit", selection: $unit) {
                Text("Kilocalories").tag("kcal")
                Text("Kilojoules").tag("kJ")
            }.pickerStyle(.menu).frame(minHeight: 44)
        }
        ActivityNote("Compare the same periods. Total energy already includes activity, so adding both would count it twice.")
    }
}

private struct CapacityReview: View {
    let day: Date
    let tests: [ActivityPreview.Test]
    @State private var filter: ActivityPreview.Test.Source?
    @State private var manual: [ActivityPreview.Test] = []
    @State private var value = ""

    private var entry: Double? {
        guard let n = try? Double(value, format: .number, lenient: false), n.isFinite, n > 0 else { return nil }
        return n
    }

    var body: some View {
        let series = (tests + manual).filter { (filter == nil || $0.source == filter) && $0.value.isFinite && $0.value > 0 }
            .sorted { $0.date > $1.date }
        ActivityPanel("VO₂ max · mL/kg/min") {
            Picker("Source", selection: $filter) {
                Text("All").tag(ActivityPreview.Test.Source?.none)
                ForEach(ActivityPreview.Test.Source.allCases, id: \.self) { source in Text(source.rawValue).tag(Optional(source)) }
            }.pickerStyle(.menu).frame(minHeight: 44)
            if let maximum = series.map(\.value).max() {
                ForEach(series) { point in
                    LabeledContent(point.source.rawValue, value: point.value.formatted(.number.precision(.fractionLength(0...1))))
                    Text(point.date, style: .date).font(.footnote).foregroundStyle(Palette.secondaryText)
                    ReviewBar(from: 0, to: point.value / maximum,
                              color: point.source == .estimated ? Palette.stress : Palette.activity)
                }
            } else {
                ActivityNote("No tests for this source. Only dates with a result appear here.")
            }
        }
        ActivityPanel("Enter a test result") {
            TextField("mL/kg/min", text: $value).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
            if !value.isEmpty && entry == nil { ActivityNote("Enter a positive number in mL/kg/min.") }
            DraftAction("Preview entered result", "plus") {
                guard let entry else { return }
                manual = [.init(date: day, value: entry, source: .manual)]
                value = ""
                filter = nil
            }.disabled(entry == nil)
            if !manual.isEmpty {
                Button("Remove entered result") { manual.removeAll() }.frame(minHeight: 44)
            }
            ActivityNote("The entry uses the selected date and stays separate from measured and estimated values.")
        }
    }
}

// MARK: - Strength

private struct SetDraft: View {
    let title: String
    let add: (StrengthSet) -> Void
    @State private var exercise = ""
    @State private var unit = StrengthSet.Unit.kg
    @State private var reps = ""
    @State private var weight = ""

    var body: some View {
        let draft = StrengthSet(exercise: exercise, reps: reps, unit: unit, weight: unit == .bodyweight ? "" : weight)
        ActivityPanel(title) {
            TextField("Exercise and variation", text: $exercise).textFieldStyle(.roundedBorder)
            Picker("Load", selection: $unit) {
                ForEach(StrengthSet.Unit.allCases, id: \.self) { value in Text(value.title).tag(value) }
            }.pickerStyle(.segmented)
            TextField("Repetitions", text: $reps).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
            if unit != .bodyweight {
                TextField("Total weight in \(unit.title)", text: $weight).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
            }
            if draft == nil && !reps.isEmpty {
                ActivityNote("Enter a lift, whole reps and a positive weight for weighted sets.")
            }
            DraftAction("Add to preview", "plus") {
                guard let draft else { return }
                add(draft)
                reps = ""
            }.disabled(draft == nil)
        }
    }
}

private func liftLabel(_ set: StrengthSet) -> String {
    let load = set.weight.map { "\($0.formatted()) \(set.unit.title)" } ?? "bodyweight"
    return "\(set.reps) × \(load)"
}

private struct StrengthReview: View {
    enum Mode { case load, recognition, link }
    let mode: Mode
    let input: ActivityPreview
    @State private var sets: [StrengthSet]
    @State private var selected = Set<UUID>()
    @State private var skipped = Set<UUID>()
    @State private var assigned = false
    @State private var reviewed = false

    init(mode: Mode, input: ActivityPreview) {
        self.mode = mode
        self.input = input
        let initial = mode == .recognition ? input.detected : input.logged
        _sets = State(initialValue: initial)
        _selected = State(initialValue: mode == .load ? Set(initial.map(\.id)) : [])
    }

    private var title: String {
        switch mode {
        case .load: "Logged work"
        case .recognition: "Recognition queue"
        case .link: "Choose a session"
        }
    }

    var body: some View {
        let included = sets.filter { selected.contains($0.id) }
        ActivityPanel(title) {
            if mode == .link {
                if let session = input.strength {
                    Toggle("Weight training · \(activityTime(session.interval))", isOn: $assigned)
                    ActivityNote("\(session.source) · Select the sets that belong to this session.")
                } else {
                    ActivityNote("No completed strength session attached. You can group sets below. They’ll stay unassigned.")
                }
            } else if mode == .recognition {
                ActivityNote(input.detected.isEmpty
                             ? "No recognized sets. Try the review flow with a manual set."
                             : "Check each proposal. A skipped set stays out of the total.")
            } else {
                if let session = input.strength, !input.logged.isEmpty {
                    ActivityNote("Weight training · \(activityTime(session.interval)) · Manually logged sets")
                }
                ActivityNote("Only selected sets contribute to volume. Bodyweight repetitions are counted separately.")
            }
            ForEach(sets) { set in
                Divider()
                if mode == .recognition && !skipped.contains(set.id) {
                    SetCorrection(set: set) { corrected in
                        if let i = sets.firstIndex(where: { $0.id == set.id }) {
                            sets[i] = corrected
                            selected.insert(set.id)
                        }
                    }
                }
                if skipped.contains(set.id) {
                    Button("Restore \(set.exercise)") { skipped.remove(set.id) }.frame(minHeight: 44)
                } else {
                    Button {
                        if !selected.insert(set.id).inserted { selected.remove(set.id) }
                    } label: {
                        Label("\(set.exercise) · \(liftLabel(set))",
                              systemImage: selected.contains(set.id) ? "checkmark.circle.fill" : "circle")
                            .multilineTextAlignment(.leading).frame(minHeight: 44)
                    }
                    .accessibilityValue(selected.contains(set.id) ? "Included" : "Excluded")
                    if mode == .recognition {
                        Button("Skip set") { skipped.insert(set.id); selected.remove(set.id) }.frame(minHeight: 44)
                    }
                }
            }
        }
        .onChange(of: selected) { reviewed = false }
        .onChange(of: assigned) { reviewed = false }
        .onChange(of: sets) { reviewed = false }
        if !included.isEmpty {
            let totals = StrengthTotals(included)
            ActivityPanel(mode == .link && !assigned ? "Unassigned sets" : "Selected sets") {
                PrecisionValue(value: totals.volume.formatted(.number.precision(.fractionLength(0...2))), unit: "kg volume", size: 30)
                LabeledContent("Sets", value: totals.setCount.formatted())
                LabeledContent("Bodyweight reps", value: totals.bodyweightReps.formatted())
                ForEach(Array(Set(included.map(\.key))).sorted(), id: \.self) { name in
                    let reps = included.filter { $0.key == name }.reduce(0) { $0 + $1.reps }
                    LabeledContent(name.capitalized, value: "\(reps) reps")
                    ReviewBar(from: 0, to: Double(reps) / Double(max(1, totals.reps)), color: Palette.activity)
                }
                if mode == .link && assigned {
                    LabeledContent("Remaining unassigned", value: (sets.count - included.count).formatted())
                    if reviewed {
                        Label("Draft links reviewed", systemImage: "checkmark.circle")
                    } else {
                        DraftAction("Review draft links", "link") { reviewed = true }
                    }
                }
            }
        }
        if mode == .load {
            ActivityPanel("Effort breakdown") {
                LabeledContent("Muscular effort", value: "Unavailable")
                ActivityNote("Weight × reps shows how much you lifted. To estimate muscle strain, Froop also needs to know which exercise you did and how you moved.")
                Divider()
                LabeledContent("Cardiovascular effort", value: "Separate")
                ActivityNote("Review recorded heart rate in the saved workout. It can’t establish muscle effort.")
            }
        }
        SetDraft(title: "Manual set") { set in
            sets.append(set)
            if mode == .load { selected.insert(set.id) }
        }
    }
}

private struct SetCorrection: View {
    let set: StrengthSet
    let correct: (StrengthSet) -> Void
    @State private var name: String
    @State private var reps: Int
    @State private var expanded = false

    init(set: StrengthSet, correct: @escaping (StrengthSet) -> Void) {
        self.set = set
        self.correct = correct
        _name = State(initialValue: set.exercise)
        _reps = State(initialValue: set.reps)
    }

    var body: some View {
        DisclosureGroup("Correct exercise or reps", isExpanded: $expanded) {
            TextField("Exercise", text: $name).textFieldStyle(.roundedBorder)
            Stepper("\(reps) reps", value: $reps, in: 1...9999)
            let revised = StrengthSet(id: set.id, exercise: name, reps: String(reps), unit: set.unit,
                                      weight: set.weight.map { NSDecimalNumber(decimal: $0).stringValue } ?? "",
                                      locale: Locale(identifier: "en_US_POSIX"))
            Button("Accept correction") {
                if let revised { correct(revised); expanded = false }
            }.frame(minHeight: 44).disabled(revised == nil)
        }
        .frame(minHeight: 44)
    }
}

private struct LiftReview: View {
    let day: Date
    @State private var lifts: [ActivityPreview.Lift]
    @State private var exercise: String
    @State private var estimate = true

    init(day: Date, lifts: [ActivityPreview.Lift]) {
        self.day = day
        _lifts = State(initialValue: lifts)
        _exercise = State(initialValue: lifts.first?.set.key ?? "")
    }

    private func result(_ set: StrengthSet) -> Double? {
        guard let kg = set.kilograms else { return nil }
        let load = NSDecimalNumber(decimal: kg).doubleValue
        if !estimate { return load }
        guard (2...10).contains(set.reps) else { return nil }
        return load * (1 + Double(set.reps) / 30)
    }

    var body: some View {
        let series = lifts.filter { $0.set.key == exercise }.sorted { $0.date > $1.date }
        let peak = series.compactMap { result($0.set) }.max()
        ActivityPanel("Lift history") {
            if !lifts.isEmpty {
                Picker("Lift", selection: $exercise) {
                    ForEach(Array(Set(lifts.map { $0.set.key })).sorted(), id: \.self) { name in
                        Text(name.capitalized).tag(name)
                    }
                }.pickerStyle(.menu).frame(minHeight: 44)
            }
            Picker("Display", selection: $estimate) {
                Text("Estimated max").tag(true)
                Text("Actual weight").tag(false)
            }.pickerStyle(.segmented)
            if let peak {
                PrecisionValue(value: peak.formatted(.number.precision(.fractionLength(1))),
                               unit: estimate ? "kg estimated" : "kg heaviest", size: 30)
                ForEach(series) { item in
                    if let value = result(item.set) {
                        LabeledContent(item.date.formatted(date: .abbreviated, time: .omitted),
                                       value: "\(value.formatted(.number.precision(.fractionLength(1)))) kg")
                        ReviewBar(from: 0, to: value / peak, color: estimate ? Palette.activity : Palette.action)
                        ActivityNote("From \(liftLabel(item.set))")
                    }
                }
            } else {
                ActivityNote(estimate ? "Use a weighted set with 2–10 reps for this preview." : "No external weights to compare.")
            }
        }
        ActivityNote("Epley estimate = weight × (1 + reps ÷ 30). Keep variations separate. A calculated maximum isn’t a performed lift or a recommended weight.")
        SetDraft(title: "Compare a set") { set in
            lifts.append(.init(date: day, set: set))
            exercise = set.key
        }
    }
}

// MARK: - Planning

private struct RoutineBuilder: View {
    struct Block: Identifiable {
        let id = UUID()
        var first = ""
        var second = ""
        var paired = false
        var rounds = 1
        var reps = 1
        var rest = 30
        var valid: Bool {
            !first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                (!paired || !second.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }

        var schedule: [Step] {
            (1...rounds).flatMap { round in
                let a = Step(move: first, reps: reps, round: round, rest: paired ? 0 : rest)
                let b = Step(move: second, reps: reps, round: round, rest: rest)
                return paired ? [a, b] : [a]
            }
        }
    }

    struct Step {
        let move: String
        let reps: Int
        let round: Int
        let rest: Int
    }

    let guided: Bool
    @State private var goal = ""
    @State private var gear = ""
    @State private var blocks: [Block] = []
    @State private var running = false
    @State private var replace = false

    private func generate() {
        let choices: [String]
        switch (goal, gear) {
        case ("Upper body", "Dumbbells"): choices = ["Floor press", "Dumbbell row"]
        case ("Lower body", "Dumbbells"): choices = ["Goblet squat", "Dumbbell deadlift"]
        case ("Full body", "Dumbbells"): choices = ["Goblet squat", "Dumbbell row", "Floor press"]
        case ("Upper body", _): choices = ["Wall push-up", "Shoulder tap"]
        case ("Lower body", _): choices = ["Chair squat", "Calf raise"]
        default: choices = ["Chair squat", "Wall push-up", "Calf raise"]
        }
        blocks = choices.map { Block(first: $0) }
    }

    var body: some View {
        if running {
            RoutineWalkthrough(steps: blocks.flatMap(\.schedule)) { running = false }
        } else {
            if guided {
                ActivityPanel("Build from a template") {
                    LabeledContent("Focus") {
                        Picker("Focus", selection: $goal) {
                            Text("Choose").tag("")
                            ForEach(["Full body", "Upper body", "Lower body"], id: \.self) { Text($0) }
                        }.labelsHidden()
                    }.frame(minHeight: 44)
                    LabeledContent("Equipment") {
                        Picker("Equipment", selection: $gear) {
                            Text("Choose").tag("")
                            Text("Bodyweight").tag("Bodyweight")
                            Text("Dumbbells").tag("Dumbbells")
                        }.labelsHidden()
                    }.frame(minHeight: 44)
                    DraftAction("Build routine", "wand.and.stars") {
                        if blocks.isEmpty { generate() } else { replace = true }
                    }
                    .disabled(goal.isEmpty || gear.isEmpty)
                    .confirmationDialog("Replace this draft?", isPresented: $replace, titleVisibility: .visible) {
                        Button("Replace", role: .destructive, action: generate)
                    }
                }
            }
            ActivityNote("Choose your own reps and rest. The walkthrough keeps time on this screen only. It won’t record a workout.")
            ForEach($blocks) { $block in
                ActivityPanel(block.paired ? "Superset" : "Exercise") {
                    TextField("Exercise", text: $block.first).textFieldStyle(.roundedBorder)
                    Toggle("Pair with a second exercise", isOn: $block.paired)
                    if block.paired {
                        TextField("Second exercise", text: $block.second).textFieldStyle(.roundedBorder)
                    }
                    Stepper("Rounds · \(block.rounds)", value: $block.rounds, in: 1...20)
                    Stepper("Reps per exercise · \(block.reps)", value: $block.reps, in: 1...100)
                    Stepper("Rest after round · \(block.rest)s", value: $block.rest, in: 0...600, step: 15)
                    let id = block.id
                    HStack {
                        Button("Move earlier", systemImage: "arrow.up") {
                            if let i = blocks.firstIndex(where: { $0.id == id }), i > 0 { blocks.swapAt(i, i - 1) }
                        }.disabled(blocks.first?.id == id)
                        Spacer()
                        Button("Remove", role: .destructive) { blocks.removeAll { $0.id == id } }
                    }.frame(minHeight: 44)
                }
            }
            Button("Add an exercise", systemImage: "plus") { blocks.append(Block()) }.frame(minHeight: 44)
            if !blocks.isEmpty {
                DraftAction("Start walkthrough", "play.fill") { running = true }.disabled(!blocks.allSatisfy(\.valid))
            }
        }
    }
}

private struct RoutineWalkthrough: View {
    let steps: [RoutineBuilder.Step]
    let close: () -> Void
    @State private var index = 0
    @State private var until: Date?

    var body: some View {
        ActivityPanel("Routine preview") {
            ProgressView(value: Double(index), total: Double(max(1, steps.count))).tint(Palette.activity)
            if steps.indices.contains(index) {
                let step = steps[index]
                Text("Set \(index + 1) of \(steps.count) · Round \(step.round)").font(.subheadline)
                Text(step.move).font(.title2.bold())
                PrecisionValue(value: "\(step.reps)", unit: "reps", size: 38)
                if let until {
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        let left = max(0, Int(ceil(until.timeIntervalSince(tick.date))))
                        Text(left == 0 ? "Rest complete" : "Rest · \(left)s left").monospacedDigit()
                        Button(left == 0 ? "Continue" : "Skip rest") { self.until = nil }.frame(minHeight: 44)
                    }
                } else {
                    DraftAction("Complete set") {
                        index += 1
                        if step.rest > 0 && index < steps.count { until = Date.now.addingTimeInterval(Double(step.rest)) }
                    }
                }
            } else {
                Label("Walkthrough complete", systemImage: "checkmark.circle")
            }
            if index > 0 {
                Button("Undo last set") { until = nil; index -= 1 }.frame(minHeight: 44)
            }
        }
        Button("Return to routine", action: close).frame(minHeight: 44)
        ActivityNote("Returning keeps your routine and resets the walkthrough.")
    }
}

// MARK: - Session interpretation

private struct SessionReview: View {
    let session: ActivityPreview.Session?
    let recovery: Bool
    @State private var question = 0
    @State private var reflection = ""
    @State private var restorative = "Breathwork"

    var body: some View {
        if recovery {
            Picker("Activity", selection: $restorative) {
                ForEach(["Breathwork", "Meditation", "Stretching"], id: \.self) { Text($0) }
            }.frame(minHeight: 44)
        }
        let match = recovery && session?.label != restorative ? nil : session
        if let match {
            ActivityPanel(match.label) {
                PrecisionValue(value: activityDuration(match.interval.duration), unit: "elapsed", size: 30)
                ActivityNote("\(activityTime(match.interval)) · \(match.source)")
                if let (effort, active) = match.observations,
                   let low = effort.low, let high = effort.high {
                    LabeledContent("Heart rate", value: "\(low)–\(high) bpm")
                    if let average = effort.average {
                        LabeledContent("Recorded average", value: "\(Int(average.rounded())) bpm")
                    }
                    let missed = max(0, active - effort.tracked)
                    if missed > 0.000001 {
                        Text("\(activityDuration(missed)) of your workout was missing heart rate readings.").font(.headline)
                    } else {
                        Text("Your band tracked your heart rate throughout the workout.").font(.headline)
                    }
                    DisclosureGroup("Supporting readings") {
                        RunHeartRateView(effort: effort, active: active).padding(.top, 12)
                    }.frame(minHeight: 44)
                } else {
                    ActivityNote("There aren’t enough reliable heart rate readings to summarize this session.")
                }
            }
        } else {
            ActivityNote(recovery ? "No \(restorative.lowercased()) session attached for this date."
                                  : "There’s no saved workout with heart rate readings for this day.")
        }
        if recovery {
            ActivityPanel("How did it feel?") {
                TextField("Optional reflection", text: $reflection, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(2...5)
                ActivityNote("A session heart rate range can’t show whether your daily recovery changed.")
            }
            .onChange(of: restorative) { reflection = "" }
        } else {
            ActivityPanel("Ask about this session") {
                Picker("Question", selection: $question) {
                    Text("What counts?").tag(0)
                    Text("Gaps").tag(1)
                    Text("Zones").tag(2)
                }.pickerStyle(.menu)
                if let match, let (effort, _) = match.observations {
                    switch question {
                    case 0:
                        if effort.average != nil {
                            Text("\(effort.count) readings. The average uses \(activityDuration(effort.tracked)) between paired readings.")
                        } else {
                            ActivityNote("No consecutive readings for an average.")
                        }
                    case 1: Text("\(activityDuration(max(0, match.interval.duration - effort.tracked))) outside coverage, including any pauses.")
                    default:
                        if effort.zones != nil && effort.tracked > 0 {
                            Text("You spent \(activityDuration(effort.times.suffix(2).reduce(0, +))) in zones 4 and 5 during recorded time.")
                        } else { ActivityNote("No usable zone breakdown for this workout.") }
                    }
                } else {
                    ActivityNote(["The average uses time between consecutive readings up to two seconds apart.",
                                  "Unobserved time doesn’t count toward load or zones.",
                                  "A session needs saved personal zone limits to compare time at different intensities."][question])
                }
            }
        }
    }
}

// MARK: - Private, in-memory previews

/// The picker's URL expires when the import finishes. Only keep a bounded image for this draft.
private struct MomentPhoto: Transferable {
    let image: CGImage

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1200,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let source = CGImageSourceCreateWithURL(file.file as CFURL, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { throw CocoaError(.fileReadCorruptFile) }
            return MomentPhoto(image: thumbnail)
        }
    }
}

struct ShareComposer: View {
    let input: ActivityPreview
    let moment: Bool
    @State private var caption = ""
    @State private var audience = "Only me"
    @State private var graphic = "None"
    @State private var route = false
    @State private var mask = true
    @State private var duration = true
    @State private var average = false
    @State private var reviewed = false
    @State private var selection: PhotosPickerItem?
    @State private var photo: MomentPhoto?
    @State private var photoFailed = false

    init(input: ActivityPreview, moment: Bool) {
        self.input = input
        self.moment = moment
    }

    init(record: RunRecord) {
        self.init(input: ActivityPreview(workout: .saved(record)), moment: true)
    }

    private var photoControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                PhotosPicker(selection: $selection, matching: .images) {
                    Label(photo == nil ? "Choose photo" : "Replace photo", systemImage: "photo")
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("moment.photo")
                Spacer()
                if selection != nil {
                    ProgressView().accessibilityLabel("Loading photo")
                    Button("Cancel") { selection = nil }.frame(minHeight: 44)
                } else if photo != nil {
                    Button("Remove", role: .destructive) { photo = nil; photoFailed = false }
                        .frame(minHeight: 44)
                }
            }
            if photoFailed {
                ActivityNote("Couldn’t load that photo. Your draft is unchanged. Try another photo.")
            }
            ActivityNote("Only this preview uses the photo. Leaving discards your draft.")
        }
        .task(id: selection) {
            guard let selection else { return }
            photoFailed = false
            let next = try? await selection.loadTransferable(type: MomentPhoto.self)
            guard !Task.isCancelled, self.selection == selection else { return }
            if let next {
                photo = next
                graphic = "None"
            } else {
                photoFailed = true
            }
            self.selection = nil
        }
    }

    var body: some View {
        let session = input.workout
        let heart = session?.observations?.effort.average
        let outline = !moment && route && !input.route.isEmpty
        VStack(alignment: .leading, spacing: 16) {
            Label(session?.label ?? (moment ? "My moment" : "Workout preview"),
                  systemImage: session?.sport?.symbol ?? "figure.run").font(.title3.bold())
            if let session, moment {
                Text(session.interval.start.workoutTime()).font(.subheadline).foregroundStyle(Palette.secondaryText)
            }
            if let photo, moment {
                Image(decorative: photo.image, scale: 1)
                    .resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityElement().accessibilityLabel("Selected photo")
            } else if outline {
                RouteOutline(segments: input.route, mask: mask)
            } else if moment && graphic != "None" {
                Image(systemName: graphic == "Mountains" ? "mountain.2.fill" : "sunrise.fill")
                    .font(.system(size: 68)).symbolRenderingMode(.hierarchical)
                    .foregroundStyle(graphic == "Mountains" ? Palette.activity : Palette.stress)
                    .frame(maxWidth: .infinity, minHeight: 98)
                    .accessibilityLabel(graphic)
            }
            if duration, let session {
                PrecisionValue(value: activityDuration(session.interval.duration), unit: "elapsed", size: 30)
            }
            if average, let heart {
                Label("\(Int(heart.rounded())) bpm average", systemImage: "heart.fill")
                    .font(.headline).foregroundStyle(Palette.heart)
            }
            if moment && !caption.isEmpty { Text(caption) }
            if session == nil && moment {
                ActivityNote("For a workout moment, open a saved activity and choose Create a private moment.")
            }
            if session == nil && !moment { ActivityNote("Choose metrics now. Values need an attached session.") }
            Divider()
            Label(audience, systemImage: audience == "Only me" ? "lock" : "person.2")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
        }
        .precisionPanel()
        ActivityPanel(moment ? "Compose" : "Overlay contents") {
            if moment {
                TextField("Add a caption", text: $caption, axis: .vertical).lineLimit(2...5)
                    .textFieldStyle(.roundedBorder)
                photoControls
                if photo == nil {
                    LabeledContent("Built-in artwork") {
                        Picker("Built-in artwork", selection: $graphic) {
                            ForEach(["None", "Mountains", "Sunrise"], id: \.self) { Text($0) }
                        }.labelsHidden()
                    }.frame(minHeight: 44)
                }
            }
            Toggle("Elapsed time", isOn: $duration)
            Toggle("Average heart rate", isOn: $average)
            if average && heart == nil { ActivityNote("Average omitted until a qualified reading is attached.") }
            if !moment {
                Toggle("Include route", isOn: $route)
                if route {
                    Toggle("Hide segment endpoints", isOn: $mask)
                    ActivityNote(input.route.isEmpty ? "No route attached. Location stays out of the preview."
                                 : "A route can reveal locations even with endpoints removed. Hide the route for full privacy.")
                }
            }
            LabeledContent("Intended audience") {
                Picker("Intended audience", selection: $audience) {
                    Text("Only me").tag("Only me")
                    Text("Team").tag("Team")
                    Text("Public").tag("Public")
                }.labelsHidden()
            }.frame(minHeight: 44)
        }
        .tint(Palette.activity)
        DisclosureGroup("Review included details", isExpanded: $reviewed) {
            VStack(alignment: .leading, spacing: 10) {
                LabeledContent("Audience", value: audience)
                if moment {
                    LabeledContent("Attachment", value: photo != nil ? "Photo" : graphic)
                    LabeledContent("Caption", value: caption.isEmpty ? "Omitted" : "Included")
                }
                LabeledContent("Elapsed time", value: duration && session != nil ? "Included" : "Omitted")
                LabeledContent("Heart rate", value: average && heart != nil ? "Included" : "Omitted")
                LabeledContent("Route", value: outline ? (mask ? "Trimmed" : "Visible") : "Hidden")
                if moment { ActivityNote("Check your caption for names and locations.") }
                ActivityNote("This preview stays on screen. Sharing and posting aren’t connected.")
            }.padding(.vertical, 10)
        }
        .frame(minHeight: 44)
    }
}

private struct RouteOutline: View {
    let segments: [[CGPoint]]
    let mask: Bool
    var body: some View {
        let visible = segments.map { mask ? Array($0.dropFirst().dropLast()) : $0 }.filter { $0.count >= 2 }
        if visible.isEmpty {
            ActivityNote("No path remains after trimming.")
        } else {
            Canvas { context, size in
                var path = Path()
                for segment in visible {
                    for (i, p) in segment.enumerated() {
                        let point = CGPoint(x: p.x * size.width, y: p.y * size.height)
                        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                context.stroke(path, with: .color(Palette.activity),
                               style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            .frame(height: 136)
            .accessibilityLabel(mask ? "Route with segment endpoints removed" : "Full route outline")
        }
    }
}

private func strainNumber(_ score: Double) -> String {
    score.formatted(.number.precision(.fractionLength(1)))
}

private struct StrainDial: View {
    let score: Double
    let range: ClosedRange<Double>?

    var body: some View {
        ZStack {
            Circle().stroke(Palette.upper, lineWidth: 8)
            Circle().trim(from: 0, to: score / 21)
                .stroke(Palette.activity, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            ForEach(0..<21, id: \.self) { tick in
                Capsule().fill(Palette.secondaryText.opacity(tick.isMultiple(of: 7) ? 0.9 : 0.4))
                    .frame(width: 1.5, height: tick.isMultiple(of: 7) ? 6 : 3)
                    .offset(y: -45).rotationEffect(.degrees(360 * Double(tick) / 21))
            }
            if let range {
                Circle().trim(from: range.lowerBound / 21, to: range.upperBound / 21)
                    .stroke(Palette.action, lineWidth: 3).padding(-9).rotationEffect(.degrees(-90))
            }
            VStack(spacing: 0) {
                PrecisionValue(value: strainNumber(score), unit: "", size: 31)
                Text("of 21").font(.caption2.weight(.medium)).foregroundStyle(Palette.secondaryText)
            }
        }
        .frame(width: 116, height: 116).padding(12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Strain \(strainNumber(score)) of 21")
    }
}

struct StrainReview: View {
    let context: FeatureContext
    let input: ActivityPreview
    @State private var session = false
    @State private var cursor: Date?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        FeaturePage("Strain", context: context, calibration: session ? .workoutStrain : .dayStrain) {
            Picker("Scope", selection: $session) {
                Text("Day").tag(false)
                Text("Workout").tag(true)
            }.pickerStyle(.segmented).onChange(of: session) { _, _ in cursor = nil }

            let samples = session ? input.workoutLoad : input.dayLoad
            if let first = samples.first, let last = samples.last, first.id < last.id {
                // A cumulative score cannot restart on the far side of an unknown interval.
                let trace = samples.prefix { $0.value.map { (0...21).contains($0) } == true }
                let complete = trace.count == samples.count
                summary(complete ? last.value : nil, through: last.id)
                timeline(trace, span: first.id...last.id, events: samples.filter { $0.event != nil })
                if session {
                    if let recording = input.workout?.observations {
                        ActivityPanel("Heart rate during workout") {
                            HStack {
                                if let average = recording.effort.average {
                                    PrecisionValue(value: average.rounded().formatted(), unit: "bpm avg", size: 28)
                                }
                                Spacer()
                                if let peak = recording.effort.high {
                                    PrecisionValue(value: "\(peak)", unit: "peak", size: 28)
                                }
                            }
                            LabeledContent("Recorded", value: activityDuration(recording.effort.tracked))
                            LabeledContent("Uncovered", value: activityDuration(recording.active - recording.effort.tracked))
                        }
                    }
                } else {
                    targetLink(complete ? input.target : nil)
                }
                ActivityNote("Day strain includes activity between workouts. Workout scores don’t add up to a daily total.")
            } else {
                ContentUnavailableView(session ? "No workout strain" : "No daily strain", systemImage: "chart.xyaxis.line",
                    description: Text("Froop can’t calculate strain yet. You can still review your heart rate and aerobic load in Activity."))
                if !session { targetLink(nil) }
            }
        }
    }

    private func summary(_ value: Double?, through date: Date) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            if let value {
                StrainDial(score: value, range: session ? nil : input.target?.bounds)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(session ? "Workout strain" : "Day strain").lifeCaption().foregroundStyle(Palette.activity)
                if value == nil {
                    Text("Incomplete recording").font(.title3.bold())
                    ActivityNote("The trace stops at the first gap. No total is available.")
                } else if session, let workout = input.workout {
                    Text(workout.label).font(.title2.bold())
                    ActivityNote(activityTime(workout.interval))
                    if let record = workout.observations {
                        Text("\((record.effort.tracked / record.active).formatted(.percent)) HR coverage")
                            .font(.subheadline.weight(.medium))
                    }
                } else {
                    Text(input.target?.status ?? "No target").font(.headline)
                    ActivityNote("Through \(date.formatted(date: .omitted, time: .shortened))")
                }
            }
        }.precisionPanel()
    }

    private func targetLink(_ target: ActivityPreview.Target?) -> some View {
        NavigationLink {
            FeaturePage("Strain target", context: context, calibration: .strainTarget) { TargetReview(target: target) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "scope").font(.title2).foregroundStyle(Palette.action)
                Text("Strain target").font(.headline)
                Spacer()
                if let target {
                    Text("\(target.bounds.lowerBound.formatted())–\(target.bounds.upperBound.formatted())")
                        .font(.headline.monospacedDigit()).foregroundStyle(Palette.action)
                }
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Palette.secondaryText)
            }.precisionPanel()
        }.buttonStyle(.plain).accessibilityIdentifier("strain.target")
    }

    private func timeline(_ trace: ArraySlice<ActivityPreview.LoadSample>, span: ClosedRange<Date>,
                          events: [ActivityPreview.LoadSample]) -> some View {
        let time = cursor ?? span.upperBound
        let selected = time <= (trace.last?.id ?? .distantPast)
            ? trace.min { abs($0.id.timeIntervalSince(time)) < abs($1.id.timeIntervalSince(time)) } : nil
        let focus = selected?.id ?? time
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(focus, format: .dateTime.hour().minute())
                if let event = events.first(where: { $0.id == focus })?.event { Text(event).foregroundStyle(Palette.action) }
                Spacer()
                Text(selected?.value.map(strainNumber) ?? "No score").foregroundStyle(Palette.activity)
            }.font(.headline.monospacedDigit())
            Chart {
                ForEach(trace) { point in
                    if let value = point.value {
                        LineMark(x: .value("Time", point.id), y: .value("Strain", value))
                            .foregroundStyle(Palette.activity).lineStyle(StrokeStyle(lineWidth: 2.5))
                        PointMark(x: .value("Time", point.id), y: .value("Strain", value))
                            .symbolSize(point.id == focus ? 76 : point.event == nil ? 16 : 54)
                            .foregroundStyle(point.event == nil ? Palette.activity : Palette.action)
                    }
                }
                RuleMark(x: .value("Selected", focus)).lineStyle(StrokeStyle(dash: [3, 3]))
                    .foregroundStyle(Palette.secondaryText)
            }
            .chartXScale(domain: span, range: .plotDimension(padding: 6))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
            .inspectTime($cursor).frame(height: 148)
            if !events.isEmpty {
                Divider()
                HStack {
                    ForEach(events) { item in
                        Button { cursor = item.id } label: {
                            Label(item.event ?? "", systemImage: "circle.fill").font(.subheadline.weight(.medium))
                                .foregroundStyle(Palette.action).frame(maxWidth: .infinity, minHeight: 44)
                        }
                    }
                }
            }
        }.precisionPanel()
    }
}
