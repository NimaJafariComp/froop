import SwiftUI

struct RestEditor: View {
    let receiver: Receiver
    let log: RunLog
    let original: RestWindow?
    let seed: RestWindow
    let changed: ([RestWindow]) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var kind: RestWindow.Kind
    @State private var start: Date
    @State private var end: Date
    @State private var onset: Date?
    @State private var includeOnset: Bool
    @State private var awakeText: String
    @State private var preview: RestReview?
    @State private var issue: String?
    @State private var saving: RestReview?
    @State private var deleting = false

    init(receiver: Receiver, log: RunLog, original: RestWindow?, seed: RestWindow, changed: @escaping ([RestWindow]) -> Void) {
        self.receiver = receiver
        self.log = log
        self.original = original
        self.seed = seed
        self.changed = changed
        _kind = State(initialValue: seed.kind)
        _start = State(initialValue: seed.start)
        _end = State(initialValue: seed.end)
        _onset = State(initialValue: seed.onset)
        _includeOnset = State(initialValue: seed.onset != nil)
        _awakeText = State(initialValue: seed.awakeMinutes.map(String.init) ?? "")
    }

    // The picker needs a starting position. Only a choice or explicit confirmation sets onset.
    private var onsetSelection: Binding<Date> {
        Binding(get: { onset ?? start }, set: { onset = $0 })
    }

    private var item: RestWindow? {
        guard !includeOnset || onset != nil else { return nil }
        var minutes: Int?
        if includeOnset && !awakeText.isEmpty {
            guard awakeText.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains),
                  let value = Int(awakeText.compactMap(\.wholeNumberValue).map(String.init).joined()) else { return nil }
            minutes = value
        }
        let entry = RestWindow(id: seed.id, kind: kind, start: start, onset: includeOnset ? onset : nil,
                               end: end, zoneID: seed.zoneID, awakeMinutes: minutes)
        guard minutes == nil || entry.estimatedSleep != nil else { return nil }
        return entry
    }

    private var zone: TimeZone { TimeZone(identifier: seed.zoneID) ?? .current }
    private var current: RestReview? { preview?.item == item ? preview : nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Rest type", selection: $kind) {
                        Text("Main rest").tag(RestWindow.Kind.main)
                        Text("Nap").tag(RestWindow.Kind.nap)
                    }
                    .pickerStyle(.segmented)
                    time("In bed", selection: $start)
                    Toggle("Include estimated sleep onset", isOn: $includeOnset)
                        .tint(Palette.green)
                    if includeOnset {
                        time(onset == nil ? "Choose onset" : "Fell asleep", selection: onsetSelection)
                        if onset == nil {
                            Button("I fell asleep at bedtime") { onset = start }
                        }
                    }
                    time("Up", selection: $end)
                    if start < end {
                        LabeledContent("Time in bed", value: NightWindow.duration(end.timeIntervalSince(start)))
                        if let latency = item?.latency {
                            LabeledContent("Time to fall asleep", value: NightWindow.duration(latency))
                        }
                    }
                } footer: {
                    Text("Times use \(seed.zoneID.replacingOccurrences(of: "_", with: " ")). Time in bed includes time awake.")
                }
                if includeOnset, let onset {
                    diaryInput(onset)
                }
                if item != nil || issue != nil {
                    recording
                }
                if let original {
                    Button("Delete entry", role: .destructive) { deleting = true }
                        .confirmationDialog("Delete these times?", isPresented: $deleting, titleVisibility: .visible) {
                            Button("Delete entry", role: .destructive) {
                                do {
                                    changed(try log.removeRest(original))
                                    dismiss()
                                } catch { issue = "Couldn’t delete the entry. Reopen your log." }
                            }
                        } message: { Text("Your MG recordings will stay in Band.") }
                }
            }
            .disabled(saving != nil)
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background { LifeBackdrop() }
            .navigationTitle(original == nil ? "Log rest" : "Edit rest")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving != nil) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saving = current }
                        .disabled(current == nil || item == original || saving != nil)
                }
            }
        }
        .environment(\.timeZone, zone)
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .accessibilityHidden(phase != .active)
        .interactiveDismissDisabled(saving != nil)
        .task(id: item) { await update() }
        .task(id: saving) { if let saving { await update(expected: saving) } }
    }

    private func diaryInput(_ onset: Date) -> some View {
        Section {
            LabeledContent("Minutes awake") {
                TextField("Optional", text: $awakeText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("Minutes awake after falling asleep")
            }
            if end > .now {
                Label("Choose a time in the past for getting up.", systemImage: "exclamationmark.circle")
            } else if start >= end || end.timeIntervalSince(start) > 26 * 3600 {
                Label("Choose times in order, up to 26 hours apart.", systemImage: "exclamationmark.circle")
            } else if onset < start || onset >= end {
                Label("Sleep onset must be at or after bedtime and before you got up.", systemImage: "exclamationmark.circle")
            } else if !awakeText.isEmpty {
                if let item {
                    SleepDiaryEstimate(entry: item)
                } else {
                    Label("Enter whole minutes that fit between falling asleep and getting up.", systemImage: "exclamationmark.circle")
                }
            }
        } footer: {
            Text("Add up the minutes awake after falling asleep, including time in bed after your last awakening. Enter 0 for none or leave blank if unknown.")
        }
    }

    private var recording: some View {
        Section {
            if let issue { Label(issue, systemImage: "exclamationmark.circle") }
            if let current {
                VStack(alignment: .leading, spacing: 10) {
                    Label("MG recording", systemImage: "waveform.path.ecg").foregroundStyle(Palette.sleep)
                    Text("\(Int(current.average.rounded())) bpm average")
                        .font(.title2.bold().monospacedDigit())
                    ProgressView(value: current.seconds, total: current.item.interval.duration)
                        .tint(Palette.sleep)
                        .accessibilityLabel("MG recording coverage")
                    LabeledContent("Recorded", value: Duration.seconds(current.seconds).formatted(.time(pattern: .hourMinuteSecond)))
                    LabeledContent("Uncovered", value: Duration.seconds(current.missing).formatted(.time(pattern: .hourMinuteSecond)))
                }
                .padding(.vertical, 6)
            } else if issue == nil {
                ProgressView("Checking MG readings…")
            }
        } footer: {
            Text("Only recorded time contributes to the average. Froop saves your labels separately on this iPhone.")
        }
    }

    @ViewBuilder private func time(_ title: String, selection: Binding<Date>) -> some View {
        let label = zone.abbreviation(for: selection.wrappedValue).map { "\(title) (\($0))" } ?? title
        if typeSize.isAccessibilitySize {
            Text(label)
            DatePicker(label, selection: selection, in: ...max(Date.now, selection.wrappedValue)).labelsHidden()
        } else {
            DatePicker(label, selection: selection, in: ...max(Date.now, selection.wrappedValue))
        }
    }

    private func update(expected: RestReview? = nil) async {
        defer { if expected != nil { saving = nil } }
        issue = nil
        if expected == nil { preview = nil }
        guard let draft = item else { return }
        do {
            let review = try await RestReview.inspect(draft, replacing: original, workoutStart: receiver.run?.start,
                                                     log: log, database: receiver.recorder.database)
            try Task.checkCancellation()
            guard phase == .active, draft == item else { return }
            preview = review
            if let expected {
                guard expected == review else {
                    issue = "The recording changed. Check the new summary before saving."
                    return
                }
                changed(try log.saveRest(draft, replacing: original))
                dismiss()
            }
        } catch {
            guard !Task.isCancelled, draft == item else { return }
            preview = nil
            switch error {
            case RestWindow.Failure.overlap: issue = "This overlaps another entry. Adjust the times."
            case RestWindow.Failure.mainExists: issue = "This wake date already has a main rest. Edit that entry or choose Nap."
            case RestWindow.Failure.workout: issue = "This overlaps a workout. Review your times in Activity."
            case RestWindow.Failure.stale: issue = "This entry changed. Reopen your log."
            case RestWindow.Failure.invalid: issue = "Choose past times in order, up to 26 hours apart."
            case RestReview.Failure.empty: issue = "Choose a window with recorded MG heart rate."
            case RestReview.Failure.inconsistent: issue = "Recordings overlap or their clocks disagree. Check Band."
            default: issue = "Couldn’t open or save the log. Unlock your iPhone and try again."
            }
        }
    }
}
