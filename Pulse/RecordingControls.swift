import Charts
import SwiftUI

struct RecordingControls: View {
    let recorder: LiveRecorder
    let sessionActive: Bool
    let automatic: Bool
    @State private var history = false

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if !automatic && (sessionActive || recorder.saving) {
                    Toggle("Save live readings", isOn: Binding(
                        get: { recorder.recording },
                        set: { enabled in
                            if enabled { recorder.start() } else { recorder.finish() }
                        }
                    ))
                    .disabled(!sessionActive || (recorder.saving && !recorder.recording))
                    Text("Your iPhone saves your heart rate, any intervals your band shares between beats and the time each reading arrives. Turn on background listening to keep recording while your phone is locked. Interruptions can leave gaps.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if recorder.saving && recorder.pending > 0 {
                    LabeledContent("Waiting for history", value: "\(recorder.pending)")
                }
                if recorder.saving {
                    LabeledContent(recorder.recording ? "Readings saved" : "Finishing…", value: "\(recorder.saved)")
                }
                if let error = recorder.failure {
                    Label(error, systemImage: "exclamationmark.triangle").font(.subheadline)
                }
                Button {
                    history = true
                } label: {
                    HStack {
                        Label("Recording history", systemImage: "clock.arrow.circlepath")
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.bold()).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                }
                .sheet(isPresented: $history) { RecordingHistory(recorder: recorder) }
            }
        }
    }
}

struct RecordingHistory: View {
    let recorder: LiveRecorder
    private var database: LiveDatabase { recorder.database }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var sessions: [Recording]?
    @State private var deleting: Recording?
    @State private var failed = false

    private func row(_ session: Recording) -> some View {
        NavigationLink {
            RecordingDetail(database: database, recording: session).id(session.id)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(session.start.formatted()).font(.headline)
                Text("\(session.low)–\(session.high) bpm").monospacedDigit()
                Text("\(session.count) readings · \(session.breaks) breaks")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
        .swipeActions(allowsFullSwipe: false) {
            Button("Delete", role: .destructive) { deleting = session }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if failed {
                        Text("Couldn’t access recordings. Unlock your phone and reopen History.")
                    } else if let sessions {
                        if sessions.isEmpty {
                            ContentUnavailableView("No recordings yet", systemImage: "waveform",
                                                   description: Text("Completed recordings appear here. In Live, connect your MG and enable recording."))
                        }
                        ForEach(sessions) { session in row(session) }
                    } else {
                        ProgressView("Loading recordings…")
                    }
                } footer: {
                    Text("Only live readings received by this phone are saved. Froop cannot fill time away from the band. Swipe left to delete a recording.")
                }
            }
            .navigationTitle("History")
            .toolbar { Button("Done") { dismiss() } }
            .alert("Delete this recording?", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }
            ), presenting: deleting) { item in
                Button("Delete", role: .destructive) {
                    Task {
                        do {
                            try await database.delete(item.id)
                            sessions?.removeAll { $0.id == item.id }
                        } catch { failed = true }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { item in
                Text("Remove \(item.count) heart readings and any raw MG signals from \(item.start.formatted()) on this iPhone. Saved workout summaries will remain. This cannot be undone.")
            }
        }
        .task(id: recorder.saving) {
            do { sessions = try await recorder.completed() } catch { failed = true }
        }
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .accessibilityHidden(phase != .active)
        .onChange(of: phase) { _, next in
            if next == .background { deleting = nil; sessions = nil; dismiss() }
        }
    }
}

private struct RecordingRateOverview: View {
    let coverage: ReceiptCoverage
    let elapsed: TimeInterval
    @State private var position: Double?

    private func time(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: elapsed >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    private var index: Int {
        coverage.rateBucket(at: position ?? coverage.peak?.elapsed ?? 0, span: elapsed)
    }

    private var interval: String {
        let span = coverage.rateSpan(at: index)
        let width = elapsed / Double(coverage.rateRanges.count)
        return "\(time(Double(span.lowerBound) * width))–\(time(Double(span.upperBound) * width))"
    }

    private var reading: String {
        guard let range = coverage.rateRanges[index] else { return "No readings" }
        return range.lowerBound == range.upperBound ? "\(range.lowerBound) bpm" : "\(range.lowerBound)–\(range.upperBound) bpm"
    }

    var body: some View {
        let ranges = coverage.rateRanges
        let width = elapsed / Double(ranges.count)
        VStack(alignment: .leading, spacing: 10) {
            if let peak = coverage.peak {
                Text("Your highest reading was **\(peak.bpm) bpm**, \(time(peak.elapsed)) into the recording.")
            }
            Chart {
                ForEach(ranges.indices, id: \.self) { index in
                    if let range = ranges[index] {
                        let x = (Double(index) + 0.5) * width
                        if range.lowerBound == range.upperBound {
                            PointMark(x: .value("Elapsed seconds", x), y: .value("bpm", range.lowerBound))
                                .symbolSize(12)
                                .foregroundStyle(Palette.heart)
                        } else {
                            RuleMark(x: .value("Elapsed seconds", x),
                                     yStart: .value("Lowest bpm", range.lowerBound),
                                     yEnd: .value("Highest bpm", range.upperBound))
                                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                                .foregroundStyle(Palette.heart)
                        }
                    }
                }
                if let position {
                    RuleMark(x: .value("Selected time", position)).foregroundStyle(.secondary)
                }
            }
            .chartXScale(domain: 0...elapsed)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis(.hidden)
            .chartXSelection(value: Binding(get: { position }, set: { value in
                if let value { position = max(0, min(elapsed, value)) }
            }))
            .chartGesture { proxy in
                SpatialTapGesture().onEnded { proxy.selectXValue(at: $0.location.x) }
                    .simultaneously(with: DragGesture(minimumDistance: 24).onChanged { drag in
                        if abs(drag.translation.width) > abs(drag.translation.height) {
                            proxy.selectXValue(at: drag.location.x)
                        }
                    })
            }
            .frame(height: 150)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Heart rate over the recording")
            .accessibilityValue("\(interval), \(reading)")
            .accessibilityAdjustableAction { direction in
                let span = coverage.rateSpan(at: index)
                let next: Int
                switch direction {
                case .increment: next = span.upperBound
                case .decrement: next = span.lowerBound - 1
                @unknown default: return
                }
                if ranges.indices.contains(next) { position = (Double(next) + 0.5) * width }
            }
            HStack {
                Text(time(0))
                Spacer()
                Text(time(elapsed))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            if position != nil {
                LabeledContent(interval, value: reading)
                    .monospacedDigit()
                Button("Show peak") { position = coverage.peak?.elapsed }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
            } else {
                Text("Each mark shows the heart rates recorded in that part of the session. Blank spaces mean no readings.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

private struct RecordingDetail: View {
    @AppStorage("froop.sensorDiagnostics") private var showDiagnostics = false
    let database: LiveDatabase
    let recording: Recording
    @State private var readings: [PhoneReceipt] = []
    @State private var transfers: [LiveDatabase.HistoryTransfer] = []
    @Environment(HealthWriter.self) private var writer
    @State private var coverage: ReceiptCoverage?
    @State private var intervals: IntervalQuality?
    @State private var checkFailed = false
    @State private var confirmShare = false
    @State private var sharing: Task<Void, Never>?
    @State private var failed = false

    var body: some View {
        List {
            Section {
                Text(recording.start.formatted(date: .abbreviated, time: .standard)).font(.headline)
                Text("\(recording.low)–\(recording.high) bpm")
                    .font(.largeTitle.bold().monospacedDigit())
                    .foregroundStyle(Palette.action)
                if let coverage, recording.elapsed >= 60 {
                    RecordingRateOverview(coverage: coverage, elapsed: recording.elapsed)
                }
                LabeledContent("Readings", value: "\(recording.count)")
                if let intervals { BeatIntervalSummary(quality: intervals) }
                else if coverage != nil { Text("Beat interval details unavailable.").font(.subheadline) }
                LabeledContent("Recording gaps", value: "\(recording.breaks)")
                LabeledContent("Duration", value: Duration.seconds(recording.elapsed).formatted(.time(pattern: .hourMinuteSecond)))
            }
            .foregroundStyle(.primary)
            .listRowBackground(Palette.forest)
            if !transfers.isEmpty {
                Section {
                    NavigationLink {
                        SavedBandReadings(database: database, recording: recording.id, transfers: transfers)
                    } label: {
                        Label("Readings saved on your band", systemImage: "clock.arrow.circlepath")
                    }
                }
                .listRowBackground(Palette.forest)
            }
            if showDiagnostics {
                Section {
                    NavigationLink {
                        SavedSensors(database: database, recording: recording)
                    } label: {
                        Label("Saved MG signals", systemImage: "waveform.path")
                    }
                }
            }
            if let coverage {
                if recording.elapsed > 0 {
                    Section {
                        LabeledContent("Time covered", value: duration(coverage.seconds))
                        HStack(alignment: .bottom, spacing: 2) {
                            ForEach(coverage.bars.indices, id: \.self) { i in
                                let fraction = min(1, max(0, coverage.bars[i]))
                                Capsule()
                                    .fill(fraction > 0 ? Palette.action : Color.secondary)
                                    .frame(height: 3 + 33 * fraction)
                            }
                        }
                        .frame(height: 36, alignment: .bottom)
                        .accessibilityHidden(true)
                        LabeledContent("Uncovered", value: duration(max(0, recording.elapsed - coverage.seconds)))
                        if coverage.gaps > 0 {
                            LabeledContent("Longest gap", value: duration(coverage.longest))
                            gapDetails(coverage)
                        }
                    } header: {
                        Text("Signal coverage")
                    } footer: {
                        Text("Each bar shows how much of that part of the recording has uninterrupted readings up to two seconds apart.")
                    }
                }
                Section {
                    Button {
                        confirmShare = true
                    } label: {
                        Label("Send heart rate to Apple Health", systemImage: "heart.fill")
                    }
                    .disabled(sharing != nil || writer.busy)
                    .alert("Share \(recording.count) readings?", isPresented: $confirmShare) {
                        Button("Send") {
                            sharing = Task {
                                await writer.shareHeartRate(recording, from: database)
                                sharing = nil
                            }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Share heart rate from \(recording.start.formatted()) using the times your iPhone received it. Beat intervals and other sessions stay private. Deleting this recording won’t remove the copy in Health.")
                    }
                    if recording.id == writer.recordingID { Text(writer.status).font(.subheadline) }
                    if let sharing {
                        Button("Stop export", role: .cancel) { sharing.cancel() }
                    }
                } footer: {
                    Text("Keep Froop open. You can check the latest transfer status in Band.")
                }
            } else if checkFailed {
                Text("Check the recording’s timestamps. Coverage and Apple Health export are unavailable.")
            } else if !failed {
                ProgressView("Checking recording…")
            }
            Section {
                if failed {
                    Text("Couldn’t load the readings. Unlock your phone and reopen History.")
                } else if !readings.isEmpty {
                    if readings.count > 1 {
                        Chart(readings) { point in
                            PointMark(x: .value("Elapsed seconds", point.elapsed),
                                      y: .value("bpm", point.bpm))
                                .foregroundStyle(Color.accentColor)
                        }
                        .chartXAxisLabel("Seconds since recording began")
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(height: 175)
                    }
                    ForEach(readings) { point in
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(point.received.formatted(date: .omitted, time: .standard),
                                           value: "\(point.bpm) bpm")
                            if showDiagnostics && !point.rrBytes.isEmpty {
                                Text("Beat intervals · \(point.intervalTicks) ticks")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            if point.startsSegment {
                                Label("First reading after a break", systemImage: "pause.circle")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .monospacedDigit()
                    }
                } else {
                    ProgressView()
                }
            } header: {
                Text("Latest \(min(100, recording.count)) readings")
            } footer: {
                Text("Times show when this iPhone received each reading. An interrupted signal, a rejected reading or more than two seconds between readings can leave a gap.")
            }
        }
        .navigationTitle("Live recording")
        .interactiveDismissDisabled(sharing != nil)
        .navigationBarBackButtonHidden(sharing != nil)
        .onDisappear { sharing?.cancel() }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { readings = try await database.recent(in: recording.id) }
            catch { failed = true; return }
            do {
                let checked = try await recording.checkHeartRate(in: database)
                intervals = try? await database.intervalQuality(for: recording)
                coverage = checked
            } catch { checkFailed = true }
            transfers = (try? await database.historyTransfers(in: recording.id)) ?? []
        }
    }

    private func gapDetails(_ coverage: ReceiptCoverage) -> some View {
        DisclosureGroup {
            if coverage.gaps > coverage.recentGaps.count {
                Text("Showing the latest \(coverage.recentGaps.count) gaps.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(coverage.recentGaps.reversed()) { gap in
                VStack(alignment: .leading, spacing: 6) {
                    Label(duration(gap.seconds), systemImage: "pause.circle")
                        .font(.headline).foregroundStyle(Palette.sleep)
                    Text("Last reading · \(receiptTime(gap.before))")
                    Text("Resumed · \(receiptTime(gap.after))")
                    if gap.clusterCount > 0 {
                        Text("\(gap.clusterCount) readings arrived less than 0.1 seconds apart when the signal resumed. The gap stays uncovered.")
                            .foregroundStyle(.secondary)
                    }
                }
                .monospacedDigit()
                .font(.subheadline)
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
            }
        } label: {
            LabeledContent("Gap details", value: "\(coverage.gaps)")
                .frame(minHeight: 44)
        }
    }

    private func receiptTime(_ date: Date) -> String {
        let text = date.formatted(date: .abbreviated, time: .standard)
        return date.workoutZone.map { "\(text) \($0)" } ?? text
    }

    private func duration(_ seconds: Double) -> String {
        if seconds < 0.001 { return "0 s" }
        if seconds < 1 { return "<1 s" }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds]))
    }
}

struct BeatIntervalSummary: View {
    let quality: IntervalQuality

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                if quality.withRR > 0 {
                    LabeledContent("Intervals received", value: "\(quality.intervals)")
                    LabeledContent("Readings without intervals", value: "\(quality.missingRR)")
                    LabeledContent("Continuous stretches", value: "\(quality.segments)")
                    LabeledContent("Time covered", value: Duration.seconds(quality.coveredSeconds)
                        .formatted(.units(allowed: [.hours, .minutes, .seconds])))
                    LabeledContent("Longest stretch", value: Duration.seconds(quality.longestStretch)
                        .formatted(.units(allowed: [.hours, .minutes, .seconds])))
                    Text("A stretch ends when a reading is missing beat timing or more than two seconds pass between readings.")
                } else {
                    Text("Your MG sent heart rate without enough information to measure the time between beats.")
                }
                if quality.malformed + quality.invalidTime + quality.noContact > 0 {
                    Label("Unusable readings excluded", systemImage: "exclamationmark.triangle")
                }
                Text("This recording can’t show HRV or assess your heart rhythm. A gap means data is missing. It doesn’t mean your heart skipped a beat.")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.vertical, 8)
        } label: {
            LabeledContent("With beat intervals", value: "\(quality.withRR) of \(quality.packets)")
                .frame(minHeight: 44)
        }
    }
}
