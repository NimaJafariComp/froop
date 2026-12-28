import SwiftUI

struct HomeLayoutEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showCoach = false
    @State private var draft: HomeLayout
    @State private var failed = false
    @AppStorage("pulse.appearance") private var appearance = PulseAppearance.dark
    @State private var style = PulseAppearance.dark
    private let unavailable: Bool
    let apply: (HomeLayout) -> Void

    init(layout: HomeLayout?, apply: @escaping (HomeLayout) -> Void) {
        _draft = State(initialValue: layout ?? HomeLayout(hideMetrics: true))
        unavailable = layout == nil
        self.apply = apply
    }

    var body: some View {
        NavigationStack {
            List {
                if unavailable {
                    Text("Saved settings are unavailable. Saving will replace them with your choices below.")
                }
                Section {
                    TextField("Display name (optional)", text: Binding(
                        get: { draft.displayName ?? "" },
                        set: { draft.displayName = String($0.prefix(30)) }
                    ))
                    .privacySensitive()
                    Picker("Appearance", selection: $style) {
                        ForEach(PulseAppearance.allCases, id: \.self) { choice in
                            Text(choice.rawValue).tag(choice)
                        }
                    }
                    Toggle("Hide metrics on Today", isOn: $draft.hideMetrics)
                        .accessibilityIdentifier("home.privacy")
                } header: {
                    Text("Profile & privacy")
                } footer: {
                    Text("Your name stays on this phone. Hiding metrics also hides your name on Today. Recording and sharing settings stay the same.")
                }
                Section {
                    Button("Froop Coach & ChatGPT", systemImage: "sparkles") { showCoach = true }
                        .sheet(isPresented: $showCoach) { CoachView() }
                }
                Section {
                    Picker("Workout days per week", selection: $draft.weeklyWorkoutDays) {
                        Text("No goal").tag(Int?.none)
                        ForEach(1...7, id: \.self) { days in
                            Text(days == 1 ? "1 day" : "\(days) days").tag(Optional(days))
                        }
                    }
                } header: {
                    Text("My plan")
                } footer: {
                    Text("Counts days with saved workouts this calendar week. Changes apply to this week and future weeks.")
                }
                Section {
                    ForEach($draft.cards) { $card in
                        Toggle(isOn: $card.shown) {
                            switch card.id {
                            case .summary: Label("Last night", systemImage: "moon.stars")
                            case .vitals: Label("Health Monitor", systemImage: "waveform.path.ecg")
                            case .activity: Label("Daily activity", systemImage: "figure.walk")
                            case .insights: Label("Daily insight", systemImage: "sparkles")
                            case .stress: Label("Stress Monitor", systemImage: "gauge.with.dots.needle.33percent")
                            case .balance: Label("Strain & Recovery", systemImage: "chart.xyaxis.line")
                            case .heartRate: Label("Recorded heart rate", systemImage: "heart.fill")
                            case .shortcuts: Label("Quick actions", systemImage: "square.grid.2x2")
                            case .myDay: Label("My day", systemImage: "calendar")
                            case .streak: Label("Recording streak", systemImage: "flame.fill")
                            }
                        }
                        .accessibilityIdentifier("home.\(card.id.rawValue)")
                    }
                    .onMove { draft.cards.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    Text("Dashboard")
                } footer: {
                    Text("Drag to reorder. The score links and MG connection stay at the top. Hiding metrics keeps your card choices.")
                }
                Button("Reset cards") { draft.cards = HomeLayout().cards }
                if failed {
                    Text("Couldn’t save. Unlock your iPhone and check storage before trying again.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Palette.night)
            .navigationTitle("Customize Today")
            .onAppear { style = appearance }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            draft.displayName = draft.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
                            try draft.save(in: RunLog())
                            appearance = style
                            apply(draft)
                            dismiss()
                        } catch { failed = true }
                    }
                }
            }
        }
    }
}

struct RecordingStreakCard: View {
    let database: LiveDatabase
    let includeBand: Bool
    let cutoff: Date
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var result: RecordingStreak?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Recording streak", systemImage: "flame.fill")
                .font(.headline).foregroundStyle(Palette.action)
            if let result, let last = result.week.last {
                Text(result.count == 1 ? "1 day" : "\(result.count) days")
                    .font(.title.bold().monospacedDigit())
                let large = typeSize.isAccessibilitySize
                let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 4))
                layout {
                    ForEach(result.week, id: \.date) { day in
                        let label = day.date.formatted(.dateTime.weekday(.wide).month().day())
                        let row = large ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout(spacing: 8))
                        row {
                            Text(large ? label : day.date.formatted(.dateTime.weekday(.narrow)))
                                .font(.subheadline).foregroundStyle(.secondary)
                            Image(systemName: day.bandOnly ? "clock.fill" : day.recorded ? "checkmark.circle.fill" : "minus.circle")
                                .font(.title2).foregroundStyle(day.recorded ? Palette.action : Color.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: large ? .leading : .center)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(label)
                        .accessibilityValue(day.bandOnly ? "Recorded on band" : day.recorded ? "Recorded on iPhone" : "No readings")
                    }
                }
                if result.week.contains(where: \.bandOnly) {
                    Label("From band history", systemImage: "clock.fill")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                let source = includeBand ? "on your band or iPhone" : "on your iPhone"
                Text("Each day through \(last.date.formatted(.dateTime.month().day())) counts once if you saved at least one MG heart rate reading \(source).")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if failed {
                Text("Couldn’t check recording days.").foregroundStyle(.secondary)
            } else {
                ProgressView("Checking recording days…")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Palette.forest, in: RoundedRectangle(cornerRadius: 18))
        .task(id: cutoff) {
            do {
                let value = includeBand
                    ? try await database.recordingStreak(through: cutoff)
                    : try await RecordingStreak.read(from: database, through: cutoff)
                guard !Task.isCancelled else { return }
                result = value
                failed = false
            } catch {
                guard !Task.isCancelled else { return }
                result = nil
                failed = true
            }
        }
    }
}
