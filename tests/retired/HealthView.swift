import SwiftUI

struct HealthView: View {
    let reader: HealthReader
    let runStart: Date?
    @Binding var showSleep: Bool
    @State private var result: String?

    var body: some View {
        NavigationStack {
            List {
                if showSleep && reader.sleep == nil && reader.scope != .sleep && !reader.loading {
                    Section {
                        Button { reader.load(.sleep) } label: {
                            Label("Review sleep", systemImage: "moon.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(Palette.forest)
                        Button("Back to Health") { showSleep = false }
                    } header: {
                        Text("Sleep")
                    } footer: {
                        Text("Review seven days of recorded sleep from Apple Health. Sleep results clear in the background.")
                    }
                } else if reader.status.isEmpty {
                    introduction
                } else {
                    results
                }
                Section {
                    NavigationLink {
                        TrendsView()
                    } label: {
                        Label("Health trends", systemImage: "chart.xyaxis.line")
                    }
                    NavigationLink {
                        VitalsView()
                    } label: {
                        Label("Blood pressure and ECG", systemImage: "waveform.path.ecg")
                    }
                } footer: {
                    Text("Review existing Apple Health records with separate permission.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.night)
            .navigationTitle("Health")
            .onChange(of: reader.status) { _, value in if value.isEmpty { showSleep = false } }
            .alert(result ?? "", isPresented: Binding(
                get: { result != nil }, set: { if !$0 { result = nil } }
            )) { Button("OK") {} }
        }
    }

    private var introduction: some View {
        Section {
            VStack(alignment: .leading, spacing: 16) {
                Label("Apple Health", systemImage: "heart.fill")
                    .font(.headline)
                    .foregroundStyle(Palette.mint)
                Text("Your last seven days")
                    .font(.title.bold())
                Text("Review recorded sleep and workouts, including available walking, running, cycling and swimming distances.")
                Button(action: { reader.load() }) {
                    Label("Review in Pulse",
                          systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .disabled(reader.loading)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(Palette.mint)
                .foregroundStyle(Palette.forest)
            }
            .padding(22)
            .foregroundStyle(.white)
            .listRowBackground(Palette.forest)
            .listRowInsets(EdgeInsets())
        } footer: {
            Text("Previews clear when Pulse enters the background. Only workouts you choose to save stay in Activity.")
        }
    }

    @ViewBuilder private var results: some View {
        Section {
            if reader.loading {
                ProgressView("Checking Apple Health…")
            } else {
                Button("Refresh") { reader.load(reader.scope) }
            }
            Button("Clear results") {
                showSleep = false
                reader.clear()
            }
        } header: {
            Text("Last seven days")
        } footer: {
            if !reader.loading { Text(reader.status) }
        }
        if reader.sleep != nil && !reader.workouts.isEmpty {
            Picker("Review", selection: $showSleep) {
                Text("Workouts").tag(false)
                Text("Sleep").tag(true)
            }
            .pickerStyle(.segmented)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
        if let sleep = reader.sleep, showSleep || reader.workouts.isEmpty {
            SleepView(summary: sleep)
        } else {
            workoutList
        }
        if reader.scope != .overview && !reader.loading {
            Button("Review all workouts and sleep") { reader.load() }
        }
    }

    @ViewBuilder private var workoutList: some View {
        if !reader.workouts.isEmpty {
            Section("Workouts") {
                @Bindable var reader = reader
                let sources = HealthSource.choices(reader.workouts.map(\.source))
                if sources.count > 1 {
                    Picker("Source", selection: $reader.workoutSource) {
                        Text("All sources").tag(nil as String?)
                        ForEach(sources) { source in
                            Text(source.name).tag(Optional(source.id))
                        }
                    }
                }
                ForEach(reader.workouts.filter { reader.workoutSource == nil || $0.source.id == reader.workoutSource }) { workout in
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(workout.sport).font(.headline)
                            Text(workout.start.formatted(date: .abbreviated, time: .shortened))
                            Text(Duration.seconds(workout.duration).formatted(.units(allowed: [.hours, .minutes, .seconds])))
                            if let meters = workout.meters, meters.isFinite, meters > 0 {
                                WorkoutDistance(sport: workout.sport, meters: meters)
                            }
                            Text(sources.first { $0.id == workout.source.id }?.name ?? workout.source.name)
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        if let appID = Bundle.main.bundleIdentifier, workout.source.id != appID {
                            if let runStart, runStart < workout.end {
                                Text("Finish your run before saving this activity.").font(.footnote)
                            } else {
                                Button("Save to Activity") { save(workout, appID: appID) }
                                    .buttonStyle(.bordered)
                                    .accessibilityLabel("Save \(workout.sport) from \(workout.source.name) to Activity")
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func save(_ workout: HealthWorkout, appID: String) {
        do {
            try RunLog().saveHealth(workout, appID: appID)
            result = "Saved in Activity on this iPhone"
        } catch RunLog.Failure.duplicate {
            result = "Already saved in Activity"
        } catch RunLog.Failure.overlap {
            result = "Another saved activity overlaps this time. Nothing changed."
        } catch RunLog.Failure.invalid {
            result = "This workout has incomplete or invalid details."
        } catch {
            result = "Couldn’t save. Unlock your iPhone and try again."
        }
    }
}

struct WorkoutDistance: View {
    let sport: String
    let meters: Double

    var body: some View {
        if sport == "Swim" {
            Text("\(meters.formatted()) m")
        } else {
            Text(Measurement(value: meters, unit: UnitLength.meters),
                 format: .measurement(width: .abbreviated, usage: .road))
        }
    }
}
