import SwiftUI

struct StrengthTarget: Identifiable {
    let id: Date
    let record: RunRecord?
}

struct StrengthView: View {
    let receiver: Receiver
    let log: RunLog
    let target: StrengthTarget
    @State var history: [RunRecord]
    @State private var entry: SetEntry?
    @State private var deleting: StrengthSet?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    private var saved: RunRecord? {
        history.first { $0.start == target.id }
    }

    private var pending: Bool { saved?.strava == .pending }

    private var sets: [StrengthSet] {
        if target.record != nil { return saved?.strengthSets ?? [] }
        return receiver.run?.strengthSets ?? []
    }

    private var exercises: [String] {
        var seen = Set<String>()
        return (sets + history.flatMap { $0.strengthSets ?? [] })
            .filter { seen.insert($0.key).inserted }
            .map(\.exercise)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(target.record == nil ? "Timed workout" : target.id.workoutTime(), systemImage: "dumbbell.fill")
                            .foregroundStyle(Palette.action)
                        SetSummary(sets: sets)
                    }
                    .padding(.vertical, 8)
                    .listRowBackground(Palette.forest)
                    if !pending {
                        Button { entry = SetEntry() } label: {
                            Label("Add set", systemImage: "plus.circle.fill")
                                .font(.headline)
                                .frame(minHeight: 44)
                        }
                    }
                } footer: {
                    if target.record == nil {
                        Text("Finish and save the workout to keep your sets on this iPhone.")
                    } else if pending {
                        Text("Read only while the Strava export is unconfirmed.")
                    } else if saved?.strava == .sent {
                        Text("Set edits stay on this iPhone. You can’t change the sport after sharing to Strava.")
                    } else {
                        Text("Changes save on this iPhone only. Remove all sets to change sports.")
                    }
                }
                if !sets.isEmpty {
                    Section {
                        ForEach(sets) { set in
                            let label = VStack(alignment: .leading, spacing: 4) {
                                Text(set.exercise).font(.headline)
                                Text(set.detail).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                            if pending {
                                label
                            } else {
                                HStack {
                                    Button { entry = SetEntry(original: set) } label: { label }
                                        .buttonStyle(.plain)
                                        .accessibilityHint("Edit this set")
                                    Menu {
                                        Button("Repeat set", systemImage: "plus.square.on.square") {
                                            failed = !apply(sets + [set.repeated()])
                                        }
                                        Button("Delete set", systemImage: "trash", role: .destructive) { deleting = set }
                                    } label: {
                                        Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                                    }
                                    .accessibilityLabel("Options for \(set.exercise), \(set.detail)")
                                }
                            }
                        }
                    } header: {
                        Text("Sets in order")
                    } footer: {
                        Text("Volume adds weight × reps in kilograms. Bodyweight reps count separately.")
                    }
                }
                if !exercises.isEmpty {
                    Section("Exercise history") {
                        ForEach(exercises, id: \.self) { exercise in
                            NavigationLink(exercise) {
                                ExerciseProgress(exercise: exercise, history: StrengthHistory(key: exercise.lowercased(), records: history))
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { LifeBackdrop() }
            .navigationTitle("Weight training")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $entry) { draft in
                SetEditor(draft: draft, exercises: exercises) { set in
                    var changed = sets
                    if draft.original != nil {
                        guard let i = changed.firstIndex(where: { $0.id == set.id }) else { return false }
                        changed[i] = set
                    } else {
                        changed.append(set)
                    }
                    return apply(changed)
                }
            }
            .alert("Delete this set?", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }
            ), presenting: deleting) { set in
                Button("Delete", role: .destructive) { failed = !apply(sets.filter { $0.id != set.id }) }
                Button("Cancel", role: .cancel) {}
            } message: { set in
                Text("\(set.exercise) · \(set.detail)")
            }
            .alert("Couldn’t update sets. Reopen this workout and try again.", isPresented: $failed) {}
        }
        .opacity(phase == .active ? 1 : 0)
    }

    private func apply(_ changes: [StrengthSet]) -> Bool {
        guard phase == .active, !pending else { return false }
        do {
            if let original = target.record {
                guard receiver.run == nil, let index = history.firstIndex(where: { $0.id == original.id }) else { return false }
                history[index] = try log.setStrengthSets(changes, for: history[index])
            } else {
                guard receiver.run?.start == target.id else { return false }
                try receiver.run?.setStrengthSets(changes)
            }
            return true
        } catch { return false }
    }
}

private extension StrengthSet {
    var detail: String {
        let load = weight.map { "\($0.formatted(.number.precision(.fractionLength(0...3)))) \(unit.title)" } ?? unit.title
        return "\(reps) \(reps == 1 ? "rep" : "reps") · \(load)"
    }
}

private struct SetEntry: Identifiable {
    let id = UUID()
    var original: StrengthSet?
    var exercise = ""
    var reps = ""
    var weight = ""
    var unit = StrengthSet.Unit.kg

    init(original: StrengthSet? = nil) {
        guard let original else { return }
        self.original = original
        exercise = original.exercise
        reps = String(original.reps)
        unit = original.unit
        weight = original.weight?.formatted(.number.grouping(.never).precision(.fractionLength(0...3))) ?? ""
    }

    var set: StrengthSet? {
        StrengthSet(id: original?.id ?? id, exercise: exercise, reps: reps, unit: unit,
                    weight: unit == .bodyweight ? "" : weight)
    }
}

private struct SetEditor: View {
    @State var draft: SetEntry
    let exercises: [String]
    let save: (StrengthSet) -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Exercise") {
                    TextField("Exercise name", text: $draft.exercise)
                        .autocorrectionDisabled()
                    if !exercises.isEmpty {
                        Menu("Use a recent exercise") {
                            ForEach(exercises, id: \.self) { name in
                                Button(name) { draft.exercise = name }
                            }
                        }
                    }
                }
                Section {
                    LabeledContent("Reps") {
                        TextField("Count", text: $draft.reps).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                    Picker("Load", selection: $draft.unit) {
                        ForEach(StrengthSet.Unit.allCases, id: \.self) { unit in
                            Text(unit.title).tag(unit)
                        }
                    }
                    if draft.unit != .bodyweight {
                        LabeledContent("Weight") {
                            TextField(draft.unit.title, text: $draft.weight).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                    }
                } footer: {
                    Text(draft.unit == .bodyweight ? "Only reps count for bodyweight sets."
                         : "Enter the total weight per rep, including both sides and the bar. Use up to three decimal places.")
                }
            }
            .scrollContentBackground(.hidden)
            .background { LifeBackdrop() }
            .navigationTitle(draft.original == nil ? "Add set" : "Edit set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let set = draft.set else { return }
                        if save(set) { dismiss() } else { failed = true }
                    }
                    .disabled(draft.set == nil)
                }
            }
            .alert("Couldn’t save this set. Check the workout and try again.", isPresented: $failed) {}
        }
        .opacity(phase == .active ? 1 : 0)
    }
}

private func kilograms(_ number: Decimal) -> String {
    if number > 0 && number < 0.001 { return "<0.001 kg" }
    return "\(number.formatted(.number.precision(.fractionLength(0...3)))) kg"
}

extension StrengthTotals {
    var description: String {
        "\(setCount) \(setCount == 1 ? "set" : "sets") · \(reps) \(reps == 1 ? "rep" : "reps")"
    }
}

private struct SetSummary: View {
    let sets: [StrengthSet]

    var body: some View {
        let totals = StrengthTotals(sets)
        Text(totals.description)
            .font(.title2.bold().monospacedDigit())
        if totals.heaviest != nil {
            Text("\(kilograms(totals.volume)) volume").foregroundStyle(Palette.activity)
        }
        if totals.bodyweightReps > 0 {
            Text("\(totals.bodyweightReps) bodyweight \(totals.bodyweightReps == 1 ? "rep" : "reps")").foregroundStyle(.secondary)
        }
    }
}

private struct ExerciseProgress: View {
    let exercise: String
    let history: StrengthHistory

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(exercise).font(.title2.bold())
                    if let max = history.totals.heaviest {
                        Text("\(kilograms(max)) heaviest set").foregroundStyle(Palette.action)
                    }
                    if history.totals.bestBodyweight > 0 {
                        Text("Most bodyweight reps in one set · \(history.totals.bestBodyweight)")
                    }
                    if history.sessions.isEmpty { Text("No saved sets yet.") }
                }
                .listRowBackground(Palette.forest)
            } footer: {
                Text("Saved workouts only. Use different names for different variations.")
            }
            ForEach(history.sessions) { session in
                Section(session.id.workoutTime()) {
                    VStack(alignment: .leading, spacing: 6) {
                        SetSummary(sets: session.sets)
                        ForEach(session.sets) { set in Text(set.detail) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { LifeBackdrop() }
        .navigationTitle("Exercise history")
        .navigationBarTitleDisplayMode(.inline)
    }
}
