import SwiftUI

struct RecordedRunView: View {
    let receiver: Receiver
    let log: RunLog
    let original: RunRecord?
    let suggestion: LiveDatabase.StoredActivity?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var sport: WorkoutSport
    @State private var start: Date
    @State private var end: Date
    @State private var preview: RunRecord?
    @State private var issue: String?
    @State private var confirming = false
    @State private var requestedSave: RunRecord?
    private var saving: Bool { requestedSave != nil }

    init(receiver: Receiver, log: RunLog, original: RunRecord? = nil, sport: WorkoutSport = .run,
         initialInterval: DateInterval? = nil, suggestion: LiveDatabase.StoredActivity? = nil) {
        self.suggestion = suggestion
        _sport = State(initialValue: original?.sport ?? sport)
        self.receiver = receiver
        self.log = log
        self.original = original
        let minute = Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970 / 60) * 60)
        _end = State(initialValue: original?.end ?? suggestion?.interval.end ?? initialInterval?.end ?? minute)
        _start = State(initialValue: original?.start ?? suggestion?.interval.start ?? initialInterval?.start ?? minute.addingTimeInterval(-1800))
    }

    private var unchanged: Bool { original?.start == start && original?.end == end }

    private var selection: RunRecord? {
        guard let preview, preview.start == start, preview.end == end else { return nil }
        return original == nil ? preview.labeled(sport) : preview
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if original == nil {
                        SportPicker(chosenSport: $sport)
                    } else {
                        Label(sport.title, systemImage: sport.symbol)
                    }
                    DatePicker(start.workoutZone.map { "Start (\($0))" } ?? "Start", selection: $start, in: ...Date.now)
                    DatePicker(end.workoutZone.map { "End (\($0))" } ?? "End", selection: $end, in: ...Date.now)
                    if end > start {
                        LabeledContent("Duration", value: Duration.seconds(end.timeIntervalSince(start))
                            .formatted(.units(allowed: [.hours, .minutes, .seconds])))
                    }
                    if let original, let reset = unchanged ? original.revisions?.last : original.snapshot {
                        Button(unchanged ? "Use previous times" : "Reset changes", systemImage: "arrow.uturn.backward") {
                            start = reset.start
                            end = reset.end
                        }
                        .frame(minHeight: 44)
                    }
                } footer: {
                    if let original {
                        Text("Saved \(original.start.workoutTime()) – \(original.end.workoutTime()). Keep part of the original workout with MG readings.")
                    } else if suggestion != nil {
                        Text("Check the sport and times against your workout. This experimental summary uses saved band history and stays in Froop.")
                    } else {
                        Text("Choose one continuous workout without pauses. Froop checks the MG readings saved on this iPhone.")
                    }
                }
                .disabled(saving)
                Section {
                    if let issue {
                        Label(issue, systemImage: "exclamationmark.circle")
                    }
                    if let run = selection, let effort = run.effort, let average = effort.average {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("MG heart rate", systemImage: "heart.fill")
                                .font(.headline).foregroundStyle(Palette.pulse)
                            Text("\(Int(average.rounded())) bpm average")
                                .font(.title2.bold().monospacedDigit())
                            ProgressView(value: min(effort.tracked, run.seconds), total: run.seconds)
                                .tint(Palette.action)
                                .accessibilityLabel("Heart rate coverage")
                            RunHeartRateView(effort: effort, active: run.seconds)
                        }
                    } else if issue == nil {
                        ProgressView("Checking your recordings…")
                    }
                } footer: {
                    if selection != nil {
                        Text(original == nil ? "The workout summary is saved separately and stays in Activity if you delete the recording." :
                                "Froop keeps earlier summaries until you delete this workout. Export again to update Apple Health.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { LifeBackdrop() }
            .navigationTitle(original == nil ? "Past workout" : "Edit times")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { confirming = true }.disabled(selection == nil || saving || unchanged)
                        .confirmationDialog("Was this a continuous workout?", isPresented: $confirming,
                                            titleVisibility: .visible, presenting: selection) { run in
                            Button(original == nil ? "Save workout without pauses" : "Update workout without pauses") { requestedSave = run }
                            Button("Cancel", role: .cancel) {}
                        } message: { run in
                            Text("\(run.sport.title) from \(run.start.workoutTime()) to \(run.end.workoutTime()). Gaps in heart rate stay unobserved.")
                        }
                }
            }
        }
        .interactiveDismissDisabled(saving)
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .accessibilityHidden(phase != .active)
        .task(id: [start, end]) { await review() }
        .task(id: requestedSave) {
            if let requestedSave { await review(expected: requestedSave) }
        }
    }

    private func review(expected: RunRecord? = nil) async {
        defer { if expected != nil { requestedSave = nil } }
        issue = nil
        if expected == nil { preview = nil }
        guard start < end else {
            issue = "Choose an end time after the start."
            return
        }
        do {
            let database = receiver.recorder.database
            let run: RunRecord?
            if let original {
                run = try await database.correctedRun(original, start: start, end: end)
            } else if let suggestion {
                guard start < suggestion.interval.end, end > suggestion.interval.start else {
                    issue = "Keep some of the suggested activity within your workout."
                    return
                }
                let span = DateInterval(start: start, end: end)
                var saved = try await database.storedWorkout(in: span, zones: log.zones())?.labeled(sport)
                if span == suggestion.interval { saved?.movementPerMinute = suggestion.cadence }
                run = saved
            } else {
                run = try await database.recordedRun(start: start, end: end, zones: log.zones())?.labeled(sport)
            }
            try Task.checkCancellation()
            guard phase == .active else { return }
            guard let run else {
                preview = nil
                issue = suggestion == nil
                    ? "No continuous MG readings here. Choose a time with at least two readings up to two seconds apart."
                    : "There’s a gap in the band history. Choose a shorter interval with continuous readings."
                return
            }
            guard receiver.run == nil else { throw RunLog.Failure.overlap }
            if expected == nil && !unchanged { _ = try log.reviewing(run, replacing: original) }
            preview = run
            if let expected {
                guard run == expected else {
                    issue = "The recording changed. Review the updated summary before saving."
                    return
                }
                _ = try log.save(run, replacing: original)
                dismiss()
            }
        } catch {
            guard !Task.isCancelled else { return }
            preview = nil
            switch error {
            case LiveDatabase.RunError.bounds: issue = "Select a past workout lasting up to 26 hours."
            case LiveDatabase.RunError.inconsistent: issue = "Recording times conflict. Choose another interval."
            case LiveDatabase.RunError.sourceChanged: issue = "The original MG readings have changed or are missing. Your saved workout is unchanged."
            case LiveDatabase.RunError.separate: issue = "Keep a stretch of recorded heart rate from the original workout. Add a separate workout for a different time."
            case RunLog.Failure.overlap: issue = "This time overlaps another workout. Review your activities."
            case RestWindow.Failure.overlap: issue = "This overlaps a bedtime or nap. Review your times in Sleep."
            case RunLog.Failure.stale: issue = "This workout changed. Close the editor and reopen the workout."
            default: issue = "Can’t read or save this workout. Unlock your iPhone and try again."
            }
        }
    }
}
