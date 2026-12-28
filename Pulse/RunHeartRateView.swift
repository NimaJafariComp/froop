import Charts
import SwiftUI

struct HeartZoneEditor: View {
    let log: RunLog
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var fields = Array(repeating: "", count: 4)
    @State private var configured = false
    @State private var unreadable = false
    @State private var issue: String?
    @State private var clearing = false

    private var draft: HeartZones {
        HeartZones(cutoffs: fields.compactMap { Int($0) }, effective: .now)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(fields.indices, id: \.self) { index in
                        LabeledContent("Zone \(index + 2)") {
                            TextField("bpm", text: $fields[index])
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .accessibilityLabel("Zone \(index + 2) starts at, beats per minute")
                        }
                    }
                } header: {
                    Text("Lower limits in bpm")
                } footer: {
                    Text("Enter four increasing whole numbers. Zone 1 covers readings below the first limit. Changing or removing limits resets daily zone totals. Saved workouts keep their original limits.")
                }
                .disabled(unreadable)
                if let issue { Text(issue).foregroundStyle(.red) }
                if configured || unreadable {
                    Button("Remove limits", role: .destructive) { clearing = true }
                        .confirmationDialog("Remove limits and reset daily zone totals?", isPresented: $clearing, titleVisibility: .visible) {
                            Button("Remove", role: .destructive) { save(nil) }
                        }
                }
            }
            .privacySensitive()
            .opacity(phase == .active ? 1 : 0)
            .accessibilityHidden(phase != .active)
            .navigationTitle("Heart rate zones")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(draft) }.disabled(!draft.valid || unreadable)
                }
            }
        }
        .onAppear {
            do {
                if let zones = try log.zones() {
                    fields = zones.cutoffs.map(String.init)
                    configured = true
                }
            } catch {
                unreadable = true
                issue = "Couldn’t read your limits. Unlock your iPhone and try again."
            }
        }
    }

    private func save(_ zones: HeartZones?) {
        do {
            try log.setZones(zones)
            dismiss()
        } catch {
            issue = "Couldn’t update your limits. Unlock your iPhone and try again."
        }
    }
}

struct RunHeartRateView: View {
    let effort: RunEffort
    let active: TimeInterval
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let low = effort.low, let high = effort.high {
                let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                                  : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    stat("Lowest", low)
                    if let average = effort.average {
                        stat("Average", Int(average.rounded()))
                    }
                    stat("Peak", high)
                }
                Divider()
            } else {
                Text("No heart rate readings received during active time.")
            }
            coverage
            if effort.tracked == 0 {
                Text("Froop needs consecutive readings to calculate an average and time in zones.")
            } else if let zones = effort.zones {
                Divider()
                let upper = effort.times.suffix(2).reduce(0, +)
                Text(upper > 0
                     ? "You spent \(duration(upper)) in zones 4–5 during recorded time."
                     : "All recorded time was in zones 1–3.")
                    .font(.headline)
                Text("Each bar shows a share of active time. Gaps are excluded.")
                    .foregroundStyle(Palette.secondaryText)
                ZoneDurations(zones: zones, times: effort.times, total: active)
            } else {
                Text("This workout has no saved zone limits.")
            }
            Text("Froop counts the time between readings up to two seconds apart, using the earlier heart rate. Pauses and gaps are excluded.")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
        }
        .font(.subheadline.monospacedDigit())
        .padding(.vertical, 8)
    }

    private var coverage: some View {
        let gap = max(0, active - effort.tracked)
        return VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("MG coverage").lifeCaption().foregroundStyle(Palette.secondaryText)
            } icon: {
                Image(systemName: "waveform.path.ecg").foregroundStyle(Palette.action)
            }
            Text("\(duration(effort.tracked)) of \(duration(active)) active").font(.headline.monospacedDigit())
            if active > 0 {
                ProgressView(value: min(active, effort.tracked), total: active)
                    .tint(Palette.action).accessibilityHidden(true)
            }
            let count = effort.count == 1 ? "1 reading" : "\(effort.count.formatted()) readings"
            let summary = gap > 0.000001 ? "\(duration(gap)) without coverage" : "Full coverage"
            Text("\(count) · \(summary)").font(.footnote).foregroundStyle(Palette.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }

    private func stat(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(Palette.secondaryText)
            PrecisionValue(value: value.formatted(), unit: "bpm", size: 22)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct ZoneDurations: View {
    let zones: HeartZones
    let times: [TimeInterval]
    let total: TimeInterval

    var body: some View {
        ForEach(0..<5, id: \.self) { index in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Zone \(index + 1)")
                    Spacer()
                    Text(duration(times[index]))
                    if total > 0 {
                        Text((times[index] / total).formatted(.percent.precision(.fractionLength(0))))
                            .font(.subheadline).foregroundStyle(Palette.secondaryText)
                            .frame(minWidth: 48, alignment: .trailing)
                    }
                }.font(.headline.monospacedDigit())
                ProgressView(value: min(times[index], total), total: total)
                    .tint([Palette.sleep, Palette.activity, Palette.pulse, Palette.stress, Palette.heart][index])
                    .accessibilityHidden(true)
                Text(range(index, zones.cutoffs)).font(.footnote).foregroundStyle(Palette.secondaryText)
            }
            .accessibilityElement(children: .combine)
        }
        Text("Personal limits set \(zones.effective.formatted(date: .abbreviated, time: .shortened))")
            .font(.footnote).foregroundStyle(Palette.secondaryText)
    }

    private func range(_ index: Int, _ limits: [Int]) -> String {
        if index == 0 { return "Below \(limits[0]) bpm" }
        if index == 4 { return "\(limits[3]) bpm and above" }
        return "\(limits[index - 1])–\(limits[index] - 1) bpm"
    }

}

private func duration(_ seconds: Double) -> String {
    if seconds > 0 && seconds < 1 { return "<1 s" }
    return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds]))
}

struct LoadReview: View {
    struct Day: Identifiable {
        let window: DateInterval
        let ongoing: Bool
        let coverage: WindowCoverage.Summary
        var id: DateInterval { window }
    }
    enum Subject {
        case workout(RunRecord, RunLog)
        case day(Day)
    }

    let subject: Subject
    let database: LiveDatabase
    @Environment(Receiver.self) private var receiver: Receiver?
    @State private var input = ""
    @State private var request: Int?
    @State private var profile: Edwards.Profile?
    private var result: Double? { profile?.load }
    @State private var checkedDay: WindowCoverage.Summary?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @FocusState private var editing: Bool

    private var maximum: Int? {
        guard let value = Int(input), Edwards.maximumRange.contains(value) else { return nil }
        if case let .workout(run, _) = subject {
            guard let peak = run.effort?.high, value >= peak else { return nil }
        }
        return value
    }

    private var unavailable: String? {
        switch subject {
        case .workout(let run, _):
            if run.storedBand == true {
                return "This workout uses saved band history. Workout load needs a continuous phone recording."
            }
            if !run.hasLinkedReadings {
                return "This workout has no continuous link to saved MG readings. Keep Save live readings on and finish without pausing, or add a past workout from a recording."
            }
            if run.seconds < 60 || (run.effort?.tracked ?? 0) < run.seconds * 0.95 {
                return "Load requires at least one active minute and MG readings covering 95% of the workout. Missing time stays uncounted."
            }
        case .day(let day):
            let summary = checkedDay ?? day.coverage
            if summary.overlap { return "Some recordings overlap. Froop can’t determine which heart rate to use." }
            if summary.seconds < 60 { return "At least one minute of covered MG time is needed." }
        }
        return nil
    }

    @ViewBuilder private var context: some View {
        switch subject {
        case .workout(let run, _):
            Section {
                Label(run.sport.title, systemImage: run.sport.symbol).font(.headline)
                LabeledContent("Active time", value: duration(run.seconds))
                LabeledContent("MG coverage", value: duration(run.effort?.tracked ?? 0))
            } header: {
                Text(run.start.workoutTime())
            }
        case .day(let day):
            let summary = checkedDay ?? day.coverage
            let date = day.window.start.formatted(date: .abbreviated, time: .omitted)
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    if let result {
                        Text("Edwards load for recorded time").font(.subheadline)
                        loadValue(result)
                    }
                    Label(summary.partial ? "Partial coverage" : "Full coverage for this period",
                          systemImage: summary.partial ? "circle.lefthalf.filled" : "checkmark.circle")
                        .font(.headline).foregroundStyle(Palette.activity)
                    ProgressView(value: summary.seconds, total: day.window.duration)
                        .tint(Palette.activity).accessibilityHidden(true)
                    LabeledContent("MG coverage", value: duration(summary.seconds))
                    if summary.storedSeconds > 0 {
                        LabeledContent("From band history", value: duration(summary.storedSeconds))
                    }
                    LabeledContent("Uncovered", value: duration(summary.missing))
                }
                .padding(.vertical, 6)
            } header: {
                if day.ongoing {
                    Text("\(date) through \(day.window.end.workoutTime(showDate: false))")
                } else {
                    Text(date)
                }
            } footer: {
                Text("Includes workouts and everyday activity. Only recorded time counts. Gaps stay empty.")
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                context
                if let receiver, let active = receiver.strainMaximum, !receiver.relaying, !FeatureContext(day: .now).sample {
                    Section("Strain this session") {
                        Button("Stop using \(active) bpm as your maximum") { receiver.strainMaximum = nil }
                    }
                }
                if let unavailable {
                    Text(unavailable)
                } else {
                    Section {
                        LabeledContent("Max HR") {
                            TextField("bpm", text: $input)
                                .keyboardType(.numberPad)
                                .focused($editing)
                                .multilineTextAlignment(.trailing)
                                .accessibilityLabel("Measured maximum heart rate in beats per minute")
                                .onChange(of: input) {
                                    request = nil
                                    profile = nil
                                    checkedDay = nil
                                    failed = false
                                }
                        }
                        if !input.isEmpty && maximum == nil {
                            Text("Use a whole number from 100 to 240 bpm at least as high as the recorded peak.")
                                .font(.footnote)
                        } else if checkedDay?.exceedsMaximum == true {
                            Text("An MG reading exceeded this maximum. Check the recordings and your measured maximum.")
                                .font(.footnote)
                        }
                        Button("Calculate load") { editing = false; request = maximum }
                            .disabled(maximum == nil || request != nil)
                    } footer: {
                        Text("Use only a previously measured maximum from this MG. Leave it blank if unknown. This entry is temporary.")
                    }
                    if let result, checkedDay == nil {
                        Section("Edwards training load") {
                            loadValue(result)
                            Text("More time at a higher heart rate adds more load. Compare similar coverage using the same maximum. Muscle work is excluded.")
                        }
                    } else if failed {
                        Text("Couldn’t verify the original readings. Check the recording and try again.")
                    } else if request != nil && checkedDay == nil {
                        ProgressView("Checking saved MG readings…")
                    }
                }
                if let profile, let score = profile.recordedStrain, let request {
                    Section("Experimental strain") {
                        LabeledContent("Recorded effort", value: "\(score.formatted(.number.precision(.fractionLength(1)))) / 21")
                        Text("This estimate covers recorded heart rate only. It leaves out gaps and strength work.")
                        if let receiver, receiver.strainMaximum != request, !receiver.relaying, !FeatureContext(day: .now).sample {
                            Button("Use \(request) bpm for Strain this session") {
                                receiver.strainMaximum = request
                            }
                        }
                    }
                }
                if let profile {
                    switch subject {
                    case let .workout(run, _):
                        LoadBreakdown(profile: profile, length: run.source == .timer ? profile.lastReceipt : run.seconds,
                                      start: nil, sinceFirst: run.source == .timer)
                    case let .day(day):
                        LoadBreakdown(profile: profile, length: day.window.duration, start: day.window.start)
                    }
                }
                Section("How this works") {
                    Text("Each observed minute earns 1 to 5 points in ten-percentage-point bands starting at 50% of maximum heart rate. Below 50% adds zero.")
                    if case .day = subject {
                        Text("Compare periods with similar coverage and the same maximum. A lower value may mean less time recorded.")
                    }
                    Text("This independent estimate measures cardiovascular effort only. WHOOP Strain and recovery guidance remain unavailable.")
                }
            }
            .privacySensitive()
            .opacity(phase == .active ? 1 : 0)
            .accessibilityHidden(phase != .active)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task(id: request) {
                guard let request else { return }
                failed = false
                do {
                    switch subject {
                    case .workout(let run, let log):
                        let value = try await database.workoutLoadProfile(run, log: log, maximum: request)
                        if !Task.isCancelled && self.request == request { profile = value }
                    case .day(let day):
                        guard receiver?.relaying != true, !FeatureContext(day: day.window.start).sample,
                              let summary = try await database.dailyCoverage(
                            in: day.window, maximum: request
                        ) else { throw LiveDatabase.Failure.storage }
                        guard !Task.isCancelled && self.request == request else { return }
                        checkedDay = summary
                        profile = summary.loadProfile
                    }
                } catch {
                    if !Task.isCancelled && self.request == request {
                        failed = true
                        self.request = nil
                    }
                }
            }
        }
    }

    private func loadValue(_ value: Double) -> some View {
        Text("\(value.formatted(.number.precision(.fractionLength(1)))) weighted min")
            .font(.title2.bold().monospacedDigit())
            .foregroundStyle(Palette.action)
    }

    private var title: String {
        if case .day = subject { return "Daily aerobic load" }
        return "Aerobic load"
    }
}

private struct LoadBreakdown: View {
    let profile: Edwards.Profile
    let length: TimeInterval
    let start: Date?
    var sinceFirst = false
    @State private var cursor: Double?

    private func label(_ seconds: TimeInterval) -> String {
        if let start { return start.addingTimeInterval(seconds).workoutTime(showDate: false) }
        return duration(seconds)
    }

    var body: some View {
        let keys = profile.slots.keys.sorted()
        let end = length
        let index = cursor.map { max(0, min(Int($0 / profile.width), Int(ceil(end / profile.width)) - 1)) }
            ?? keys.last ?? 0
        let offset = Double(index) * profile.width
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(label(offset)) – \(label(min(end, offset + profile.width)))").font(.headline.monospacedDigit())
                if let slot = profile.slots[index] {
                    Text("\(duration(slot.seconds)) recorded · \((slot.weightedSeconds / 60).formatted(.number.precision(.fractionLength(1)))) weighted min")
                        .foregroundStyle(Palette.activity)
                } else {
                    Text("No recorded time").foregroundStyle(Palette.secondaryText)
                }
                Chart {
                    ForEach(keys, id: \.self) { key in
                        if let slot = profile.slots[key] {
                            let x = Double(key) * profile.width
                            if slot.weightedSeconds > 0 {
                                RectangleMark(xStart: .value("Start", x), xEnd: .value("End", min(end, x + profile.width)),
                                              yStart: .value("Base", 0.0), yEnd: .value("Weighted minutes", slot.weightedSeconds / 60))
                                    .foregroundStyle(Palette.activity.opacity(index == key ? 1 : 0.62))
                                    .accessibilityLabel(label(x))
                            } else {
                                RuleMark(xStart: .value("Start", x), xEnd: .value("End", min(end, x + profile.width)), y: .value("Zero", 0.0))
                                    .lineStyle(StrokeStyle(lineWidth: 3)).foregroundStyle(Palette.activity)
                                    .accessibilityLabel("\(label(x)), zero weighted minutes")
                            }
                        }
                    }
                    RuleMark(x: .value("Selected", offset + min(end - offset, profile.width) / 2))
                        .foregroundStyle(Palette.secondaryText).lineStyle(StrokeStyle(dash: [3, 3]))
                }
                .chartXScale(domain: 0...end)
                .chartXAxis(.hidden)
                .inspectTime($cursor).frame(height: 136)
                HStack {
                    Text(label(0))
                    Spacer()
                    Text(label(end))
                }.font(.caption.monospacedDigit()).foregroundStyle(Palette.secondaryText)
            }.font(.subheadline).padding(.vertical, 6)
        } header: {
            Text("Load · \(Int(profile.width / 60)) min intervals")
        } footer: {
            if sinceFirst { Text("Elapsed time starts at the first linked reading and ends at the last.") }
            Text("Tap an interval to inspect it. A flat blue mark means zero load. Blank intervals have no recorded time.")
        }
        Section {
            ForEach(profile.secondsByWeight.indices.reversed(), id: \.self) { weight in
                let seconds = profile.secondsByWeight[weight]
                HStack {
                    Text(weight == 0 ? "Below 50%" : weight == 5 ? "90–100%" : "\(40 + weight * 10)–<\(50 + weight * 10)%")
                        .frame(minWidth: 84, alignment: .leading)
                    ProgressView(value: seconds, total: max(length, seconds)).tint(Palette.activity).accessibilityHidden(true)
                    Text(duration(seconds))
                    Text("×\(weight)").foregroundStyle(Palette.secondaryText)
                }
                .font(.subheadline.monospacedDigit()).accessibilityElement(children: .combine)
            }
        } header: {
            Text("Time by % of max HR")
        } footer: {
            Text("Each multiplier weights recorded minutes in that band. These bands are independent of your saved heart rate zones.")
        }
    }
}
