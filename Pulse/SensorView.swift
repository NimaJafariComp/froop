import SwiftUI

extension StreamKind {
    var title: String {
        switch self {
        case .motion: "Motion and rotation"
        case .optical: "Optical waveforms"
        case .steps: "Step counter"
        case .pulse: "Beat intervals"
        case .ecg: "Live ECG"
        }
    }
}

struct SensorLinkRow: View {
    @AppStorage("froop.sensorDiagnostics") private var showDiagnostics = false
    let receiver: Receiver

    var body: some View {
        if showDiagnostics || receiver.sensors.running { link }
    }

    private var link: some View {
        NavigationLink {
            SensorView(receiver: receiver)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform.path").foregroundStyle(Palette.activity)
                VStack(alignment: .leading, spacing: 4) {
                    Text("MG signals").font(.headline)
                    Text(receiver.sensors.running ? receiver.sensors.status : "Experimental · Motion, optical, steps and wear")
                        .font(.footnote).foregroundStyle(Palette.secondaryText)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .precisionPanel()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("band.diagnosticsLink")
    }
}

struct SensorView: View {
    let receiver: Receiver
    @State private var wrist: SensorTrial.Wrist?
    @State private var kind = StreamKind.motion
    @State private var pending: StreamKind?
    @State private var failed = false
    @State private var saveAdditional = false
    @State private var confirmObservation = false
    @State private var confirm = false
    @State private var history = false

    var body: some View {
        let link = receiver.sensors
        ScrollView {
            VStack(alignment: .leading, spacing: PrecisionLayout.sectionGap) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Experimental", systemImage: "waveform.path").foregroundStyle(Palette.activity).font(.headline)
                    Text("These are raw band readings. They don’t count toward your health scores.")
                    if !link.status.isEmpty { Text(link.status).font(.callout.weight(.medium)) }
                    if link.running {
                        Button("Stop signal check") { link.stop() }.buttonStyle(.bordered)
                    } else if !SensorLink.windowReleased {
                        Text("New signal checks are paused. Open a recording to review saved signals.")
                            .foregroundStyle(Palette.secondaryText)
                    } else if failed {
                        Text("Can’t check the previous stop. Unlock this iPhone and reopen MG signals.")
                    } else if link.usedConnection {
                        Text("Reconnect your MG before the next check.")
                    } else if let pending {
                        Button("Finish stopping \(pending.title.lowercased())") { receiver.beginSensors(nil) }
                            .buttonStyle(.bordered).disabled(!receiver.canCheckSensors)
                    } else {
                        Picker("Signal", selection: $kind) {
                            ForEach(StreamKind.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .frame(minHeight: 44)
                        Text("One minute per signal. Froop also saves wear changes during the check. Keep Froop open until it confirms the stop.")
                        if kind == .ecg {
                            Picker("MG wrist", selection: $wrist) {
                                Text("Choose wrist").tag(nil as SensorTrial.Wrist?)
                                Text("Left").tag(SensorTrial.Wrist?.some(.left))
                                Text("Right").tag(SensorTrial.Wrist?.some(.right))
                            }
                            Text("Use an ECG clasp. Rest your arms and wait for the contact cue. This saves an experimental trace without a rhythm assessment.")
                        }
                        Toggle("Save unexpected sensor packet", isOn: $saveAdditional)
                        if saveAdditional {
                            Text("If the band sends a recognized extra packet, Froop saves it here and stops the check. It may include ECG or earlier health data. Froop won’t request history.")
                                .font(.footnote)
                        }
                        if !receiver.canCheckSensors || !receiver.recorder.recording {
                            Text("Connect the selected MG on 50.44.1.0 and record a live heart rate first.")
                                .foregroundStyle(Palette.secondaryText)
                        }
                        Button("Start signal check") { confirm = true }
                            .buttonStyle(.borderedProminent)
                            .disabled(!receiver.canCheckSensors || !receiver.recorder.recording || (kind == .ecg && wrist == nil))
                        Divider()
                        Text("Listen without requesting a signal").font(.headline)
                        Text("For up to six minutes, save supported packets the MG sends on its own. Keep Froop open. The band may send none.")
                        Button("Listen and save…") { confirmObservation = true }
                            .buttonStyle(.bordered)
                            .disabled(!receiver.canCheckSensors || !receiver.recorder.recording)
                    }
                }
                .font(.subheadline)
                .precisionPanel()
                if link.review.frames > 0 || link.review.gaps > 0 || link.running {
                    if let check = link.historyCheck {
                        switch check {
                        case .matchedCapture(let records, _):
                            Text("\(records) saved history records match the received packets byte for byte. This cannot confirm earlier or later coverage.")
                        case .summaryDiscontinuity:
                            Text("Saved packets match, but the band’s summary sequence has a break.")
                        default:
                            Text("Froop couldn’t confirm the saved transfer against the incoming packets.")
                        }
                    }
                    SensorPanels(review: link.review)
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        Label("Motion and rotation", systemImage: "move.3d")
                        Label("Optical waveforms", systemImage: "waveform.path")
                        Label("Step counter", systemImage: "shoeprints.fill")
                        Label("Wear changes", systemImage: "applewatch.side.right")
                        Label("Beat intervals", systemImage: "heart.text.square")
                    }
                    .labelStyle(.titleAndIcon).font(.subheadline.weight(.medium))
                    .precisionPanel()
                }
                if !link.running {
                    Button { history = true } label: {
                        Label("Recording history", systemImage: "clock.arrow.circlepath")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.bordered)
                }
            }
            .padding(PrecisionLayout.margin)
        }
        .background { LifeBackdrop() }
        .navigationTitle("MG signals")
        .sheet(isPresented: $history) { RecordingHistory(recorder: receiver.recorder) }
        .privacySensitive()
        .task(id: link.running) {
            guard SensorLink.windowReleased, !link.running else { return }
            do { pending = try SensorTrial.pending(in: SensorLink.folder); failed = false }
            catch { failed = true }
        }
        .confirmationDialog("Save incoming MG packets?", isPresented: $confirmObservation, titleVisibility: .visible) {
            Button("Listen and save on this iPhone") {
                receiver.beginSensorObservation()
                saveAdditional = false
            }
        } message: {
            Text("Only continue if Froop is the sole collector. This can save motion, optical, ECG, wear, pulse, steps, thermal events, battery, gauge, charger and storage reports, earlier health data and transfer markers with this recording. Froop won’t request history or start a stream.")
        }
        .confirmationDialog("Is Froop the only app using this MG?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Start and save \(kind.title.lowercased())") {
                receiver.beginSensors(kind, wrist: wrist, saveAdditional: saveAdditional)
                saveAdditional = false
            }
        } message: {
            Text("Only start during an agreed test window. The raw signals stay on this iPhone with this recording.")
        }
    }
}

struct SavedSensors: View {
    let database: LiveDatabase
    let recording: Recording
    @Environment(\.scenePhase) private var phase
    @State private var start: Int64 = 0
    @State private var page: [SensorReview]?
    @State private var selected = 0
    @State private var failed = false
    @State private var retry = false
    private let size = 120
    @State private var ends = [Int64]()
    @State private var jump: Int64?
    @State private var historyStatus: (ordinal: Int64, message: String, summaries: [StoredSummary], optical: SensorReview.HistoryOptics)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PrecisionLayout.sectionGap) {
                if let page, page.indices.contains(selected) {
                    let count = min(page.count, size)
                    VStack(alignment: .leading) {
                        Text("Experimental · \(recording.start.formatted())").font(.subheadline)
                        if !ends.isEmpty {
                            Menu("Review saved transfers", systemImage: "list.bullet") {
                                ForEach(ends, id: \.self) { ordinal in
                                    Button("Transfer ending at entry \(ordinal)") {
                                        if let index = page.prefix(count).firstIndex(where: { $0.markerOrdinal == ordinal }) {
                                            selected = index
                                        } else {
                                            jump = ordinal
                                            start = (ordinal - 1) / Int64(size) * Int64(size)
                                        }
                                    }
                                }
                            }
                        }
                        Stepper("Entry \(page[selected].packetOrdinal ?? start + Int64(selected) + 1)", value: $selected, in: 0...(count - 1))
                        if count > 1 {
                            Slider(value: Binding(get: { Double(selected) }, set: { selected = Int($0) }),
                                   in: 0...Double(count - 1), step: 1) { Text("Entry") }
                        }
                        if start > 0 || page.count > size {
                            HStack {
                                Button("Earlier") { start -= Int64(size) }.disabled(start == 0)
                                Spacer()
                                Button("Later") { start += Int64(size) }.disabled(page.count <= size)
                            }
                            .buttonStyle(.bordered)
                        }
                        Text("See readings up to this point. Totals start at entry \(page[0].packetOrdinal ?? start + 1).")
                            .font(.footnote).foregroundStyle(Palette.secondaryText)
                    }
                    .precisionPanel()
                    if case .end = page[selected].marker, let ordinal = page[selected].markerOrdinal {
                        Text(historyStatus.flatMap { $0.ordinal == ordinal ? $0.message : nil } ?? "Checking the saved transfer…")
                            .font(.footnote).precisionPanel()
                            .task(id: ordinal) {
                                historyStatus = nil
                                let result = try? await database.historyReview(in: recording.id, endingAt: ordinal)
                                guard !Task.isCancelled else { return }
                                let message: String
                                switch result?.check {
                                case .savedCount(let count):
                                    message = "\(count) entries saved. That matches your band’s count, but some readings may still be missing."
                                case .summaryDiscontinuity:
                                    message = "The count matches, but some readings are missing or out of order."
                                case .ambiguousEvent:
                                    message = "We couldn’t tell which transfer an event belongs to, so the total is uncertain."
                                case nil:
                                    message = "Couldn’t read the saved transfer. Reopen this recording to retry."
                                default:
                                    message = "We couldn’t confirm that every reading was saved."
                                }
                                historyStatus = (ordinal, message, result?.summaries ?? [], result?.optical ?? .init())
                            }
                        if let saved = historyStatus, saved.ordinal == ordinal, !saved.summaries.isEmpty {
                            StoredIntervalPanel(rows: saved.summaries, optical: saved.optical)
                                .id(ordinal)
                        }
                    }
                    SensorPanels(review: page[selected])
                } else if failed {
                    Text("Couldn’t read signals. Unlock your iPhone and try again.")
                    Button("Try again") { retry.toggle() }
                } else if page != nil {
                    ContentUnavailableView("No band signals saved", systemImage: "waveform.slash",
                        description: Text("Heart rate and any broadcast beat intervals stay with the recording."))
                } else {
                    ProgressView("Reading signals…")
                }
            }
            .padding(PrecisionLayout.margin)
        }
        .background { LifeBackdrop() }
        .navigationTitle("Saved MG signals")
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .task(id: phase == .active ? recording.id : nil) {
            ends = []
            guard phase == .active else { return }
            let markers = try? await database.historyEnds(in: recording.id)
            if !Task.isCancelled { ends = markers ?? [] }
        }
        .task(id: phase == .active ? [recording.id, start, retry ? 1 : 0] : nil) {
            page = nil
            historyStatus = nil
            failed = false
            guard phase == .active else { return }
            do {
                let values = try await database.sensorReplay(in: recording.id, after: start, limit: size + 1)
                guard !Task.isCancelled else { return }
                if let jump {
                    guard let index = values.prefix(size).firstIndex(where: { $0.markerOrdinal == jump }) else {
                        self.jump = nil
                        failed = true
                        return
                    }
                    selected = index
                    self.jump = nil
                } else {
                    selected = max(0, min(values.count, size) - 1)
                }
                page = values
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

struct BandHistoryStatus: View {
    let receiver: Receiver
    @Environment(\.scenePhase) private var phase
    @State private var latest: LiveDatabase.LatestHistory?
    @State private var loading = true
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        if phase == .active {
            VStack(alignment: .leading, spacing: 10) {
                Label("History from your band", systemImage: "clock.arrow.circlepath").font(.headline)
                if loading {
                    ProgressView("Checking saved readings…")
                } else if failed {
                    Button("Couldn’t open band history. Try again") { retry += 1 }
                } else {
                    switch latest {
                    case .none:
                        Text("No transfers saved yet. Live readings are kept in your iPhone recordings.")
                    case .unfinished(let date):
                        Text("Transfer started \(timestamp(date))")
                        Text("The last part hasn’t arrived. These readings won’t appear in your day yet.")
                    case .unverified(let date):
                        Text("Received \(timestamp(date))")
                        Text("Some readings may be missing or out of order. Froop left this transfer out of your day.")
                    case let .saved(recording, transfer, records, period):
                        Text("Received on iPhone \(timestamp(transfer.received))")
                        LabeledContent("Records saved", value: records.formatted())
                        if let period {
                            Text("Band time · \(timestamp(period.lowerBound)) – \(timestamp(period.upperBound))")
                            NavigationLink {
                                SavedBandReadings(database: receiver.recorder.database, recording: recording, transfers: [transfer])
                            } label: {
                                Label("Review this transfer", systemImage: "waveform.path.ecg")
                                    .frame(minHeight: 44)
                            }
                        }
                    }
                    Text("Saved heart rate can fill gaps in daily strain and zones. Froop doesn’t request missing history when your band reconnects.")
                        .font(.footnote).foregroundStyle(Palette.secondaryText)
                }
            }
            .font(.subheadline)
            .precisionPanel()
            .privacySensitive()
            .task(id: [receiver.archiveRevision, receiver.sensors.historyStartRevision, retry]) {
                loading = true
                failed = false
                do {
                    let result = try await receiver.recorder.database.latestHistory()
                    guard !Task.isCancelled else { return }
                    latest = result
                } catch {
                    guard !Task.isCancelled else { return }
                    failed = true
                }
                loading = false
            }
        }
    }

    private func timestamp(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .standard)
    }
}

struct SavedBandReadings: View {
    let database: LiveDatabase
    let recording: Int64
    let transfers: [LiveDatabase.HistoryTransfer]
    @Environment(\.scenePhase) private var phase
    @State private var selected: Int64?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PrecisionLayout.sectionGap) {
                if let transfer = transfers.first(where: { $0.id == selected }) ?? transfers.last {
                    if transfers.count > 1 {
                        Picker("Received on iPhone", selection: Binding(get: { transfer.id }, set: { selected = $0 })) {
                            ForEach(transfers.indices, id: \.self) { index in
                                let item = transfers[index]
                                Text("\(index + 1) · \(item.received.formatted(date: .abbreviated, time: .standard))").tag(item.id)
                            }
                        }
                        .pickerStyle(.menu)
                    } else {
                        Text("Received on iPhone \(transfer.received.formatted(date: .abbreviated, time: .standard))")
                    }
                    Text("This is when your iPhone received the readings. Your band may have recorded them earlier.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if phase == .active {
                        BandTransferSummary(database: database, recording: recording, end: transfer.id)
                            .id([recording, transfer.id])
                    }
                }
            }.padding(PrecisionLayout.margin)
        }
        .background { LifeBackdrop() }
        .navigationTitle("Band history")
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .accessibilityHidden(phase != .active)
    }
}

private struct BandTransferSummary: View {
    let database: LiveDatabase
    let recording: Int64
    let end: Int64
    @State private var saved: (rows: [StoredSummary], optical: SensorReview.HistoryOptics)?
    @State private var message: String?
    @State private var retry = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let saved {
                StoredIntervalPanel(rows: saved.rows, optical: saved.optical, diagnostics: false)
            } else if let message {
                Text(message)
                if failed { Button("Try again") { retry.toggle() } }
            } else {
                ProgressView("Reading your band history…")
            }
        }
        .task(id: retry) {
            message = nil
            failed = false
            do {
                let result = try await database.historyReview(in: recording, endingAt: end)
                guard !Task.isCancelled else { return }
                if !result.summaries.isEmpty {
                    saved = (result.summaries, result.optical)
                } else if case .savedCount = result.check {
                    message = "Your band didn’t include a heart rate summary this time."
                } else {
                    message = "Some readings may be missing or out of order. We can’t show a reliable summary."
                }
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
                message = "We couldn’t open these readings. Unlock your iPhone and try again."
            }
        }
    }
}

private struct StoredIntervalPanel: View {
    let rows: [StoredSummary]
    @State private var lower = 0
    @State private var upper: Int

    let diagnostics: Bool

    let optical: SensorReview.HistoryOptics

    init(rows: [StoredSummary], optical: SensorReview.HistoryOptics, diagnostics: Bool = true) {
        self.optical = optical
        self.diagnostics = diagnostics
        self.rows = rows
        _upper = State(initialValue: rows.count - 1)
    }

    var body: some View {
        Group {
            if diagnostics { DisclosureGroup("Explore this recording") { summary } }
            else { summary }
        }
        .precisionPanel()
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let selection = SensorReview.StoredSelection(rows[lower...upper], optical: optical) {
                if !diagnostics {
                    BandTimeline(selection: selection, rows: rows[lower...upper])
                        .id(lower...upper)
                }
                if let window = selection.fiveMinute {
                    if let rate = window.meanBPM {
                        LabeledContent("Average heart rate · 5 min", value: rate.formatted(.number.precision(.fractionLength(1))) + " bpm")
                    } else {
                        Text("We need a heart rate reading every second for this average. We could use \(window.rateSeconds) of 300.")
                    }
                    stateBar("Possible activity", systemImage: "figure.walk", seconds: window.activeSeconds,
                             color: Palette.activity) { $0.maverickActivityCode == 1 || $0.maverickActivityCode == 2 }
                    if window.unknownActivitySeconds > 0 {
                        LabeledContent("Activity unclear", value: duration(window.unknownActivitySeconds))
                    }
                    stateBar("Possible sleep", systemImage: "moon.fill", seconds: window.sleepCodeSeconds,
                             color: Palette.sleep) { $0.maverickState == .sleep }
                    Text("Your band can pick up movement during sleep. These times may overlap and don’t confirm sleep or rest.")
                        .foregroundStyle(.secondary)
                } else {
                    LabeledContent("Duration", value: duration(upper - lower + 1))
                    if let rate = selection.meanRate {
                        LabeledContent("Average heart rate", value: rate.formatted(.number.precision(.fractionLength(1))) + " bpm")
                        if selection.rateCount < upper - lower + 1 {
                            Text("Based on \(selection.rateCount) of \(upper - lower + 1) readings.")
                        }
                    } else {
                        Text("No usable heart rate readings in this section.")
                    }
                }
                if !diagnostics, selection.hasFullTemperatureCoverage {
                    Divider()
                    Label("Skin temperature", systemImage: "thermometer.medium").font(.headline)
                    let pattern = selection.thermal
                    if pattern.longestUnchanged == upper - lower + 1 {
                        Text("Your band reported the same value throughout this section.")
                    } else if pattern.longestUnchanged > 1 {
                        LabeledContent("Longest time unchanged", value: duration(pattern.longestUnchanged))
                    } else {
                        Text("Your band saved temperature values during this section.")
                    }
                    Text("Your band can repeat a previous value. We can’t tell how often it took a new reading.")
                        .foregroundStyle(.secondary)
                }
                if !diagnostics, selection.oxygenWindows.overTwentyInContext > 0 {
                    Divider()
                    Label("Blood oxygen", systemImage: "drop").font(.headline)
                    Text("Your band saved signals for this period, but Froop can’t confirm a blood oxygen reading.")
                        .foregroundStyle(.secondary)
                }
                if diagnostics {
                    details(selection)
                }
            } else {
                Text("There’s a gap or a timing issue here. Try a shorter section.")
            }
            DisclosureGroup("Choose a time range") {
                Text("Choose how much of the recording to review. Times start at the first saved reading.")
                endpoint(isEnd: false, index: $lower, bounds: 0...upper)
                endpoint(isEnd: true, index: $upper, bounds: lower...(rows.count - 1))
                if rows.count >= 300 && upper - lower != 299 {
                    Button("Select five minutes from here", systemImage: "timer") { upper = lower + 299 }
                        .disabled(lower + 299 >= rows.count)
                }
            }
        }
        .font(.subheadline)
    }

    private func stateBar(_ label: String, systemImage: String, seconds: Int, color: Color,
                          matches: (StoredSummary) -> Bool) -> some View {
        let flags = rows[lower...upper].map(matches)
        return VStack(spacing: 5) {
            LabeledContent {
                Text(duration(seconds))
            } label: {
                Label(label, systemImage: systemImage)
            }
            Canvas { context, size in
                let width = size.width / CGFloat(flags.count)
                var bars = Path()
                for index in flags.indices where flags[index] {
                    bars.addRect(CGRect(x: CGFloat(index) * width, y: 0, width: width, height: size.height))
                }
                context.fill(bars, with: .color(color))
            }
            .frame(height: 7)
            .background(.secondary.opacity(0.18), in: Capsule())
            .clipShape(Capsule())
            .accessibilityHidden(true)
        }
    }

    private func details(_ selection: SensorReview.StoredSelection) -> some View {
        let result = selection.segment
        return DisclosureGroup("Recording details") {
            LabeledContent("Reports where motion and selected state differ", value: String(selection.stateDifferences))
            Text("The band can choose a different state source. These flags don’t establish sleep stages.").font(.footnote)
            if let window = selection.fiveMinute {
                LabeledContent("Motion readings", value: "\(window.motionSeconds) of 300")
                LabeledContent("Band state changes", value: String(window.stateChanges))
            }
            DisclosureGroup("Heart rate and beat intervals") {
                LabeledContent("Rates in range", value: String(selection.fiveMinute?.rateSeconds ?? selection.rateCount))
                LabeledContent("Nonzero interval fields", value: String(selection.pulse.nonzeroFields))
                LabeledContent("Rates without intervals", value: String(selection.pulse.rateOnly))
                LabeledContent("Missing interval slots", value: String(selection.intervals.missingSlots))
                LabeledContent("Repeated reports", value: String(selection.intervals.repeats))
                LabeledContent("Longest screened run", value: "\(selection.intervals.longestReports) reports")
                Text(selection.fiveMinute == nil ? "This average uses readings from 25 to 250 bpm." : "A five-minute average needs a reading between 30 and 220 bpm every second.")
                Text("Repeated readings can interrupt the sequence. Beat timing hasn’t been verified.")
            }
            DisclosureGroup("Movement counter") {
                if let change = selection.counterChange {
                    LabeledContent("Counter increase", value: String(change))
                } else {
                    Text("Choose at least two consecutive reports with a stable counter source and no resets or large jumps.")
                }
                LabeledContent("Pairs with movement", value: String(selection.activityPairs))
                Text("The counter change covers only the selected seconds. Its accuracy as a step count remains unverified.")
            }
            LabeledContent("Reports with temperature in range", value: String(result.screenedSkinCount))
            TemperatureContinuityDetails(pattern: selection.thermal)
            if let mean = result.screenedSkin {
                LabeledContent("Experimental mean", value: SkinTemperature.fahrenheit(mean).formatted(.number.precision(.fractionLength(2))) + " °F")
            } else {
                Text("The average needs 300 reports with heart rate and temperature in range.")
            }
            StoredOxygenDetails(windows: selection.oxygenWindows)
            let alignment = selection.oxygenWindows.alignment
            if optical.disordered {
                Text("Optical readings are out of order or share a timestamp. Timing comparisons are unavailable.")
            } else if selection.oxygenWindows.complete > 0 {
                DisclosureGroup("Optical timing") {
                    LabeledContent("Same second", value: String(alignment.sameSecond))
                    LabeledContent("Exact timestamp", value: String(alignment.exactTicks))
                    LabeledContent("Runs with both boundaries", value: String(alignment.covered))
                    if let ticks = alignment.latestOffsetTicks {
                        LabeledContent("Latest optical offset", value: "\(ticks) ticks")
                        LabeledContent("Settings changed at start", value: String(alignment.entryChanges))
                        LabeledContent("Settings changed during run", value: String(alignment.interiorChanges))
                        LabeledContent("Settings changed at end", value: String(alignment.exitChanges))
                        Text("Offsets compare optical and summary headers at 32,768 ticks per second. They don’t establish when the light was measured or which wavelength was used.")
                    }
                }
            }
            LabeledContent("Oxygen codes in range", value: String(result.eligible82))
            if let mean = result.perReading82 {
                LabeledContent("Mean code", value: mean.formatted(.number.precision(.fractionLength(2))))
                LabeledContent("Ambiguous 98 codes included", value: String(result.ambiguous82))
            }
            Text("Stored values may repeat. The codes don’t establish an oxygen percentage.")
        }
    }

    private func duration(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
    }

    @ViewBuilder private func endpoint(isEnd: Bool, index: Binding<Int>, bounds: ClosedRange<Int>) -> some View {
        let label = isEnd ? "End" : "Start"
        let second = duration(Int(rows[index.wrappedValue].seconds) - Int(rows[0].seconds) + (isEnd ? 1 : 0))
        Stepper("\(label) · \(second)", value: index, in: bounds)
        if bounds.lowerBound < bounds.upperBound {
            Slider(value: Binding(get: { Double(index.wrappedValue) }, set: { index.wrappedValue = Int($0) }),
                   in: Double(bounds.lowerBound)...Double(bounds.upperBound), step: 1) {
                Text("\(label) time")
            }
            .accessibilityValue(second)
        }
    }
}

private struct BandTimeline: View {
    let selection: SensorReview.StoredSelection
    let rows: ArraySlice<StoredSummary>
    @State private var cursor: Int?

    private var data: SensorReview.StoredSelection.Timeline { selection.timeline }
    private var overlaps: [Range<Int>] { selection.oxygenWindows.alignment.overlaps }
    private var focus: Int { cursor ?? data.peakIndex ?? 0 }

    private func time(_ offset: Int) -> String {
        Duration.seconds(rows.startIndex + offset).formatted(.time(pattern: .minuteSecond))
    }

    private var reading: String {
        if let gap = data.gap(at: focus) {
            return "\(time(gap.lowerBound))–\(time(gap.upperBound)) · No readings"
        }
        return data.rates[focus].map { "\(time(focus)) · \($0) bpm" } ?? "No reading"
    }

    var body: some View {
        if let peak = data.peakIndex, let high = data.rates[peak], let low = data.rates.compactMap({ $0 }).min() {
            VStack(alignment: .leading, spacing: 10) {
                Label("Heart rate", systemImage: "heart.fill")
                    .font(.headline).foregroundStyle(Palette.heart)
                HStack(alignment: .firstTextBaseline) {
                    Text(low == high ? "\(high)" : "\(low)–\(high)").font(.title.bold().monospacedDigit())
                    Text("bpm").foregroundStyle(.secondary)
                }
                if let first = data.firstAverage, let last = data.lastAverage {
                    let delta = last - first
                    Text(abs(delta) < 1
                         ? "Your average heart rate was about the same in the first and last 30 seconds."
                         : "Your heart rate averaged \(Int(abs(delta).rounded())) bpm \(delta > 0 ? "higher" : "lower") in the last 30 seconds than in the first 30.")
                }
                HStack {
                    if cursor != nil {
                        Button("Show peak") { cursor = nil }
                            .buttonStyle(.borderless)
                            .frame(minHeight: 44)
                    } else {
                        Text("Peak").foregroundStyle(.secondary).frame(minHeight: 44)
                    }
                    Spacer()
                    Text(reading).monospacedDigit().bold()
                }.font(.caption)
                plot(low: low, high: high)
                HStack {
                    Text(time(0))
                    Spacer()
                    Text(time(rows.count))
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if data.rates.contains(nil) {
                    Text("Breaks in the line show where heart rate was unavailable.").font(.footnote)
                }
                if !overlaps.isEmpty {
                    Label("Shading shows where optical readings overlap a full 30-second report.", systemImage: "rectangle.fill")
                        .font(.footnote).foregroundStyle(Palette.activity)
                }
            }
        }
    }

    private func select(_ x: CGFloat, width: CGFloat) {
        cursor = data.index(at: Double(x / max(1, width)))
    }

    private func plot(low: Int, high: Int) -> some View {
        GeometryReader { proxy in
            Canvas { context, size in
                let width = size.width / CGFloat(rows.count)
                let span = CGFloat(max(high - low, 12))
                let mid = CGFloat(high + low) / 2
                func point(_ index: Int, _ bpm: Int) -> CGPoint {
                    CGPoint(x: (CGFloat(index) + 0.5) * width,
                            y: size.height / 2 - (CGFloat(bpm) - mid) * (size.height - 20) / span)
                }
                for range in overlaps {
                    let rect = CGRect(x: CGFloat(range.lowerBound) * width, y: 0,
                                      width: CGFloat(range.count) * width, height: size.height)
                    context.fill(Path(rect), with: .color(Palette.activity.opacity(0.22)))
                }
                for y in [10, size.height / 2, size.height - 10] {
                    var grid = Path()
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(grid, with: .color(.secondary.opacity(0.4)), style: StrokeStyle(lineWidth: 0.6, dash: [3, 4]))
                }
                var line = Path()
                var continuing = false
                for (index, value) in data.rates.enumerated() {
                    guard let value else { continuing = false; continue }
                    let p = point(index, value)
                    if continuing {
                        line.addLine(to: p)
                    } else {
                        line.move(to: p)
                        context.fill(Path(ellipseIn: CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3)), with: .color(Palette.heart))
                    }
                    continuing = true
                }
                context.stroke(line, with: .color(Palette.heart), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                let p = point(focus, data.rates[focus] ?? low)
                context.fill(Path(CGRect(x: p.x - 0.5, y: 0, width: 1, height: size.height)), with: .color(.secondary))
                if data.rates[focus] != nil {
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(.primary))
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                select(tap.location.x, width: proxy.size.width)
            })
            .simultaneousGesture(DragGesture(minimumDistance: 24).onChanged { drag in
                if abs(drag.translation.width) > abs(drag.translation.height) {
                    select(drag.location.x, width: proxy.size.width)
                }
            })
        }
        .frame(height: 130)
        .accessibilityElement()
        .accessibilityLabel("Heart rate by time in recording")
        .accessibilityValue(overlaps.contains { $0.overlaps(data.gap(at: focus) ?? focus..<(focus + 1)) } ? "\(reading), optical overlap" : reading)
        .accessibilityAdjustableAction { direction in
            let gap = data.gap(at: focus)
            switch direction {
            case .increment: cursor = min(rows.count - 1, gap?.upperBound ?? (focus + 1))
            case .decrement: cursor = max(0, (gap?.lowerBound ?? focus) - 1)
            @unknown default: break
            }
        }
    }
}

struct StoredOxygenDetails: View {
    let windows: SensorReview.Window.OxygenWindows

    var body: some View {
        if windows.complete > 0 {
            DisclosureGroup("Stored oxygen code windows") {
                LabeledContent("30 consecutive nonzero codes", value: String(windows.complete))
                LabeledContent("At least five codes in range", value: String(windows.candidates))
                LabeledContent("At least 21 codes in range", value: String(windows.overTwenty))
                LabeledContent("At least 21 in range during states 2 or 3", value: String(windows.overTwentyInContext))
                LabeledContent("Need 98 to reach 21 in states 2 or 3", value: String(windows.dependentOn98))
                Text("These counts compare saved reports with a rule from firmware 50.41.")
                LabeledContent("Marker pattern", value: String(windows.markers))
                LabeledContent("Channel transition pattern", value: String(windows.transitions))
                if let spacing = windows.latestSpacingSeconds, let gap = windows.latestGapSeconds {
                    LabeledContent("Uninterrupted pairs", value: String(windows.pairs))
                    LabeledContent("Last pair, start to start", value: "\(spacing) s")
                    LabeledContent("Time between those runs", value: "\(gap) s")
                    LabeledContent("Gaps of 570 seconds", value: String(windows.shortGap))
                    LabeledContent("Gaps of 1,170 seconds", value: String(windows.longGap))
                    Text("The band clock gives these times. We don’t know whether the firmware counts in seconds.")
                }
                LabeledContent("Pairs ending 1,199–1,200 seconds apart", value: String(windows.periodic))
                Text("Each window starts and ends with a zero. The two status patterns are separate hypotheses. Neither confirms an oxygen measurement.")
            }
        }
    }
}

struct TemperatureContinuityDetails: View {
    let pattern: SensorReview.ThermalContinuity

    var body: some View {
        DisclosureGroup("Temperature changes") {
            LabeledContent("Changes", value: String(pattern.changes))
            LabeledContent("Consecutive repeats", value: String(pattern.repeats))
            LabeledContent("Longest unchanged run", value: "\(pattern.longestUnchanged) s")
            LabeledContent("Repeats with a change in heart rate", value: String(pattern.repeatsWithPulseChange))
            LabeledContent("Repeats with a change in either auxiliary field", value: String(pattern.repeatsWithAuxiliaryChange))
            Text("The band can reuse a temperature even when other readings change. The number of new measurements is unknown.")
        }
    }
}

struct ThermalReportPanel: View {
    let report: SensorReview.ThermalReport

    var body: some View {
        VStack(alignment: .leading) {
            switch report {
            case .level(let event):
                Text("Temperature level · E17").font(.headline)
                LabeledContent("Payload bytes", value: String(event.size))
                Text("The sensor and units are unknown.")
            case .transition(let event):
                Text("Wear transition · E120").font(.headline)
                LabeledContent("State codes", value: "\(event.previous) → \(event.next)")
                LabeledContent("Duration code", value: String(event.duration))
                LabeledContent("Thermal code", value: String(event.thermal))
                Text("These codes can appear off wrist. Current contact and skin temperature remain unknown.")
            }
            LabeledContent("Band second", value: String(report.seconds))
        }
    }
}

struct PowerReportPanel: View {
    let report: SensorReview.PowerReport

    private func percent(_ tenths: UInt32) -> String {
        (Double(tenths) / 10).formatted(.number.precision(.fractionLength(1))) + "%"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Band second", value: String(report.seconds))
            switch report.value {
            case let .condition(pages, fill, level, flash, charge, wrist):
                LabeledContent("Reported battery", value: percent(UInt32(level)))
                LabeledContent("Charge code", value: String(charge))
                LabeledContent("Wrist code", value: String(wrist))
                LabeledContent("Reported pages", value: String(pages))
                LabeledContent("Fill field · tenths", value: String(fill))
                LabeledContent("Flash code", value: String(flash))
                Text("This report can’t confirm wrist contact or how many readings are available to sync.")
            case let .level(level, voltage, field, charge):
                LabeledContent("Reported battery", value: percent(level))
                if let voltage { LabeledContent("Reported voltage", value: "\(voltage) mV") }
                LabeledContent("Field 9", value: String(field))
                LabeledContent("Charge code", value: String(charge))
            case let .gauge(current, average, a, b, remaining):
                LabeledContent("Current code", value: String(current))
                LabeledContent("Average current code", value: String(average))
                LabeledContent("Gauge thermal codes", value: "\(a) · \(b)")
                LabeledContent("Remaining capacity code", value: String(remaining))
                Text("Gauge units are unverified. These codes don’t measure skin temperature.")
            case let .charger(status, flag):
                LabeledContent("Charger status code", value: String(status))
                if let flag { LabeledContent("Charger flag", value: String(flag)) }
            case .accessoryLevel: EmptyView()
            }
            Text("This saved report can’t confirm current charge or charging state.")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
        }
    }
}

private struct OpticalSettings: View {
    let frame: OpticalFrame

    var body: some View {
        DisclosureGroup("Optical configuration · R20") {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Rate code", value: String(frame.rateCode))
                LabeledContent("Header mode", value: String(frame.context[0]))
                LabeledContent("Possible rate · 50.41 layout", value: frame.maverickRateHz.map { "\($0) Hz" } ?? "Unknown")
                Text("Settings alone can’t confirm sample timing or identify wavelengths.")
                if frame.ambientCandidate { Text("Block 4 may measure ambient light.") }
                DisclosureGroup("What the light settings mean") {
                    Text("In the band’s power tests, input 1 is green, 2 and 3 form a red and infrared pair, 5 is background infrared and 6 is ambient light.")
                    Text("During normal wear the routing can change. Block 4 can carry input 6. The two columns in each block are detector readings.")
                }
                let sources = SensorReview.OpticalSource.blocks(frame)
                ForEach(frame.blocks.indices, id: \.self) { i in
                    let block = frame.blocks[i]
                    DisclosureGroup("Block \(i + 1) · \(block.a.samples.count) codes per detector") {
                        LabeledContent("Input group", value: String(frame.inputs[i]))
                        LabeledContent("Configuration", value: String(block.a.settings.configuration))
                        if i == 3 { LabeledContent("Route bit", value: String(block.a.settings.routeBit)) }
                        LabeledContent("Source screening", value: description(sources[i]))
                        detector("A", block.a, peer: block.b)
                        detector("B", block.b, peer: block.a)
                    }
                }
            }
        }
    }

    private func description(_ source: SensorReview.OpticalSource) -> String {
        switch source {
        case .empty: "No samples"
        case .unknownRate: "Unknown rate configuration"
        case .invalidClock: "Unqualified header timing"
        case .unscreened: "Detector or configuration check failed"
        case .noDrive: "Both drives off"
        case .bothDrives: "Both drives active"
        case .unknownSelector: "Unknown selector"
        case .selected(let code): "Single drive · selector \(code)"
        }
    }

    private func detector(_ name: String, _ slot: LiveCodes.Block.Slot, peer: LiveCodes.Block.Slot) -> some View {
        VStack(alignment: .leading) {
            Text("\(name) · Source \(slot.source) · Detector \(slot.detector)").font(.headline)
            LabeledContent("Drive", value: String(slot.settings.drive))
            LabeledContent("Peer source and drive", value: "\(peer.source) · \(peer.settings.drive)")
            LabeledContent("Range code", value: String(slot.settings.range))
            LabeledContent("Signed offset", value: String(slot.settings.offset))
        }
    }
}

private struct SummaryFields: View {
    let row: StoredSummary

    var body: some View {
        DisclosureGroup("Stored sensor fields") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Raw fields by byte offset. Sensor identity, units and timing remain experimental.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
                LabeledContent("Record index", value: String(row.index))
                LabeledContent("Band second", value: String(row.seconds))
                LabeledContent("Fraction code", value: String(row.fraction))
                LabeledContent("Processing words · 32, 36", value: "\(row.processing32) · \(row.processing36)")
                LabeledContent("Flags · 33, 36, 37", value: "\(row.flags33) · \(row.quality) · \(row.alternate37)")
                LabeledContent("Word and status · 38, 40", value: "\(row.word38) · \(row.status40)")
                LabeledContent("Motion · 41", value: String(row.motion41))
                if let axes = row.axes45 {
                    LabeledContent("Axes · 45, 49, 53", value: "\(axes.x) · \(axes.y) · \(axes.z)")
                } else {
                    LabeledContent("Axes · 45, 49, 53", value: "Outside expected range")
                }
                LabeledContent("Counter slots · 57, 61", value: "\(row.counter) · \(row.alternateCounter)")
                LabeledContent("Thermal · 69, 71", value: "\(row.thermalA) · \(row.thermalB)")
                let thermal = row.thermalHypothesis
                if let a = thermal.auxA {
                    LabeledContent("Auxiliary A · scaled", value: a.formatted(.number.precision(.fractionLength(1))))
                }
                if let b = thermal.auxB {
                    LabeledContent("Auxiliary B · scaled", value: b.formatted(.number.precision(.fractionLength(1))))
                }
                if thermal.auxA != nil || thermal.auxB != nil {
                    Text("The band stores these values in tenths. We can’t yet tell which sensor each comes from.").font(.footnote)
                }
                LabeledContent("Skin code · 73", value: row.skinUnavailable ? "Unavailable (−5000)" : String(row.skinSigned))
                LabeledContent("Status · 75, 77, 79", value: "\(row.status75) · \(row.status77) · \(row.status79)")
                LabeledContent("State · 81", value: String(row.state81))
                LabeledContent("Status · 104, 105", value: "\(row.status104) · \(row.status105)")
                LabeledContent("Mean codes · 106, 107", value: "\(row.mean106) · \(row.mean107)")
                LabeledContent("Signal · 108", value: row.signal108.map(String.init) ?? "Unavailable")
                LabeledContent("Signal · 109", value: row.signal109.map(String.init) ?? "Unavailable")
                LabeledContent("Raw diagnostics · 108, 109, 113", value: "\(row.raw108) · \(row.raw109) · \(row.raw113)")
                LabeledContent("Quality · 113", value: row.quality113.map { String($0) } ?? "Unavailable")
            }
        }
    }
}

struct SensorPanels: View {
    let review: SensorReview

    var body: some View {
        if let report = review.thermalReport {
            ThermalReportPanel(report: report).precisionPanel()
        }
        if let report = review.power {
            VStack(alignment: .leading) {
                Text("MG power report · E\(report.event)").font(.headline)
                PowerReportPanel(report: report)
            }.precisionPanel()
        }
        if let marker = review.marker {
            VStack(alignment: .leading) {
                switch marker {
                case .start(let version):
                    LabeledContent("History start", value: "\(version.x).\(version.y).\(version.z).\(version.w)")
                case .end(let count):
                    LabeledContent("History end · reported count", value: String(count))
                    Text("The band may include events in this count.").font(.footnote)
                }
            }.precisionPanel()
        }
        if let record = review.additional { packetDetail(record) }
        if !review.acceleration.isEmpty || !review.gyro.isEmpty {
            axes("Acceleration", review.acceleration, seconds: review.motionSeconds)
            axes("Rotation", review.gyro, seconds: review.motionSeconds)
        }
        if !review.optical.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Optical signals").font(.headline)
                Text("Raw counts per channel. Each trace has its own scale.").font(.footnote).foregroundStyle(Palette.secondaryText)
                ForEach(review.optical.indices, id: \.self) { i in
                    SignalTrace(name: review.opticalLabels[i], values: review.optical[i].map(Int.init), tint: Palette.pulse)
                }
                if let frame = review.liveOpticalFrame { OpticalSettings(frame: frame) }
                clock(review.opticalSeconds)
            }
            .precisionPanel()
        }
        if let value = review.stepCounter {
            VStack(alignment: .leading, spacing: 8) {
                Text("MG step counter").font(.headline)
                PrecisionValue(value: value.formatted(), unit: "raw count", size: 38)
                Text(review.stepChange.map { "+\($0) since the previous second" } ?? "No comparable previous second")
                Text("The counter can reset. This isn’t a daily total.").foregroundStyle(Palette.secondaryText)
                clock(review.stepSeconds)
            }
            .font(.subheadline).precisionPanel()
        }
        if review.pulseSeconds != nil {
            VStack(alignment: .leading, spacing: 8) {
                Text("MG beat intervals").font(.headline)
                if let rate = review.compactRate { LabeledContent("Band rate", value: "\(rate) bpm") }
                if let fields = review.compactFields { intervals(fields) }
                clock(review.pulseSeconds)
            }.precisionPanel()
        }
        VStack(alignment: .leading, spacing: 10) {
            Text("Wear changes").font(.headline)
            LabeledContent("Last put-on or take-off report", value: review.wearEvent.map { $0 ? "Put on" : "Taken off" } ?? "None received")
            if let flag = review.reportedOnBody {
                LabeledContent("Band flag", value: flag ? "On body" : "Off body")
            }
            clock(review.wearSeconds)
            Text("A past event can’t confirm current contact.").font(.footnote).foregroundStyle(Palette.secondaryText)
        }.font(.subheadline).precisionPanel()
        VStack(alignment: .leading, spacing: 10) {
            Text("Timing and quality").font(.headline)
            if let latest = review.latest {
                LabeledContent("Last phone receipt", value: latest.formatted(date: .omitted, time: .standard))
            }
            LabeledContent("Packets", value: review.frames.formatted())
            LabeledContent("Breaks", value: review.gaps.formatted())
            LabeledContent("Repeats", value: review.duplicates.formatted())
            LabeledContent("Rejected", value: review.rejected.formatted())
            LabeledContent("Unqualified packets", value: review.unscreened.formatted())
            if review.motionSeconds != nil && review.opticalSeconds != nil {
                LabeledContent("Matching motion and optical headers", value: review.alignedPairs.formatted())
            }
            Text("Band seconds come from packet headers. They don’t tell us exactly when a sample was taken.")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
        }.font(.subheadline.monospacedDigit()).precisionPanel()
    }

    @ViewBuilder private func intervals(_ fields: SensorReview.PulseFields) -> some View {
        let words = fields.words
        Text(words.isEmpty ? "No intervals in this packet" :
             words.map { $0 == 0 ? "Missing" : String($0) }.joined(separator: " · "))
        if fields.status == .boundary {
            Text("An interval equals a possible firmware limit. Clipping is uncertain.")
        }
        if let rate = fields.candidateBPM {
            LabeledContent("If measured in ms", value: "\(Int(rate.rounded())) bpm")
        }
        Text("The band can omit or limit intervals. The millisecond scale comes from firmware 50.41 and is unconfirmed on this MG.")
            .font(.footnote).foregroundStyle(Palette.secondaryText)
    }

    private func packetDetail(_ record: SensorReview.AdditionalRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(record.transport == .stored ? "Stored packet · R\(record.number)" : "Live packet · R\(record.number)").font(.headline)
            Text("Experimental interpretation from firmware 50.41. This packet alone can’t confirm a complete recording.")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
            switch record.detail {
            case .summary(let row):
                if let skin = row.thermalHypothesis.skin {
                    LabeledContent("Skin estimate", value: SkinTemperature.fahrenheit(skin).formatted(.number.precision(.fractionLength(2))) + " °F")
                    Text("The band may reuse a previous temperature.").font(.footnote)
                } else {
                    Text("Skin temperature unavailable")
                }
                LabeledContent("Oxygen code", value: String(row.code82))
                Text(row.ambiguousOxygenCode ? "98 can also mean a missing input. Oxygen percentage unavailable." :
                    "This code can include status flags. Oxygen percentage unavailable.").font(.footnote)
                LabeledContent("Selected state", value: String(describing: row.maverickState).capitalized)
                LabeledContent("Motion state", value: String(describing: row.maverickMotionState).capitalized)
                LabeledContent("Activity code", value: String(row.activity))
                LabeledContent("Cadence field", value: String(row.word59))
                LabeledContent("Counter flags", value: String(row.counterFlags))
                if let count = row.maverickIMUCounter {
                    LabeledContent("Motion counter", value: String(count))
                }
                if row.pulse > 0 { LabeledContent("Heart rate code", value: String(row.pulse)) }
                intervals(SensorReview.PulseFields(row))
                SummaryFields(row: row)
            case .electrical(let codes, let status):
                SignalTrace(name: status.r17 == nil ? "Raw ECG codes" : "Filtered ECG codes", values: codes, tint: Palette.pulse)
                LabeledContent("Samples", value: String(codes.count))
                if let flags = status.r17 {
                    LabeledContent("Progress code", value: String(status.progress))
                    LabeledContent("State and result codes", value: "\(status.state) · \(status.classifier)")
                    LabeledContent("Average and current rate codes", value: "\(status.averageCode) · \(status.liveCode)")
                    LabeledContent("Leads reported on", value: flags.leadsOn ? "Yes" : "No")
                    LabeledContent("Algorithm running", value: flags.algorithmRunning ? "Yes" : "No")
                    LabeledContent("Unreadable reason bits", value: String(flags.unreadableReason))
                    ForEach(flags.reportedReasons, id: \.rawValue) { reason in
                        switch reason {
                        case .lowAmplitude: Text("Low amplitude")
                        case .noise: Text("Noise")
                        case .unstable: Text("Unstable signal")
                        case .insufficientData: Text("Insufficient data")
                        }
                    }
                    if flags.unknownReasonBits != 0 {
                        LabeledContent("Unknown bits", value: String(flags.unknownReasonBits))
                    }
                } else {
                    LabeledContent("Samples with flags", value: String(status.sampleFlags.filter { $0 != 0 }.count))
                    let marks = status.sampleFlagCounts
                    LabeledContent("Lead flag · samples", value: String(marks.leadState))
                    LabeledContent("Sample status flag", value: String(marks.perSample))
                    if marks.reserved > 0 { LabeledContent("Other flags", value: String(marks.reserved)) }
                    let pairs = status.maverickLeadIQ
                    if !pairs.isEmpty {
                        DisclosureGroup("Lead diagnostics · signed I / Q codes") {
                            ForEach(pairs.indices, id: \.self) { i in
                                LabeledContent("Pair \(i + 1)", value: "\(pairs[i].x) / \(pairs[i].y)")
                            }
                        }
                    }
                }
                Text("Signal quality and voltage scale are unverified.").font(.footnote)
            case .optical(let row):
                OpticalSettings(frame: row)
                ForEach(row.blocks.indices, id: \.self) { i in
                    let block = row.blocks[i]
                    SignalTrace(name: "Channel \(i + 1)A", values: block.a.samples.map(Int.init), tint: Palette.pulse)
                    SignalTrace(name: "Channel \(i + 1)B", values: block.b.samples.map(Int.init), tint: Palette.pulse)
                }
            case .motion(let row):
                LabeledContent("Record index", value: String(record.index))
                LabeledContent("Header seconds · fraction code", value: "\(record.seconds) · \(row.fraction)")
                if !row.onGrid { Text("Fraction outside the expected sampling grid.") }
                storedAxes("Stored acceleration", row.acceleration)
                storedAxes("Stored rotation", row.gyro)
            case .research(let row):
                LabeledContent("Record type", value: String(row.subtype))
                LabeledContent("Flags", value: String(row.flags))
                if let time = row.embeddedSeconds, let fraction = row.embeddedFraction,
                   let order = SensorReview.BufferedClock(row) {
                    LabeledContent("Header seconds · fraction code", value: "\(row.seconds) · \(row.fraction)")
                    LabeledContent("Embedded seconds · fraction code", value: "\(time) · \(fraction)")
                    switch order {
                    case .earlier: Text("Embedded second precedes the header by \(row.seconds - time) s.")
                    case .sameSecond: Text("Both timestamps have the same whole second.")
                    case .later: Text("Embedded second follows the header by \(time - row.seconds) s.")
                    case .invalid: Text("The timestamp fields failed the range check.")
                    }
                    Text("Sample time and delivery delay remain unverified.").font(.footnote)
                }
                if let motion = row.motionSummary { LabeledContent("Motion summary · band units", value: String(motion)) }
                if let axes = row.axesSummary {
                    LabeledContent("Axis summary · XYZ", value: "\(axes.x) · \(axes.y) · \(axes.z)")
                }
                if let burst = row.compactBurst { LabeledContent("Burst code", value: String(burst)) }
                if let index = row.embeddedIndexLow { LabeledContent("Index low word", value: String(index)) }
                if let source = row.source { LabeledContent("Source code", value: String(source)) }
                if let steps = row.stepCount { LabeledContent("Step field", value: String(steps)) }
                if let cadence = row.cadence { LabeledContent("Cadence code", value: String(cadence)) }
                if let activity = row.activity { LabeledContent("Activity code", value: String(activity)) }
                if let v = row.signChanges { LabeledContent("Sign changes · XYZ", value: "\(v.x) · \(v.y) · \(v.z)") }
                if !row.acceleration.isEmpty { axes("Stored acceleration", row.acceleration, seconds: record.seconds) }
                ForEach(row.optical.indices, id: \.self) { i in
                    let column = row.optical[i]
                    SignalTrace(name: "Optical column \(i + 1)", values: column.prefix.map(Int.init), tint: Palette.pulse)
                    if column.clipped { LabeledContent("Ambiguous deltas", value: String(column.rails)) }
                    if column.prefix.count != column.deltas.count + 1 { Text("Incomplete column").font(.footnote) }
                }
            case .compact(let codes, let burst, let rails, let motion):
                if let motion { LabeledContent("Motion summary · band units", value: String(motion)) }
                if rails > 0 { LabeledContent("Ambiguous deltas", value: String(rails)) }
                LabeledContent("Record index", value: String(record.index))
                LabeledContent("Header fraction code", value: String(record.fraction))
                LabeledContent("Burst code", value: String(burst))
                SignalTrace(name: "Optical counts", values: codes.map(Int.init), tint: Palette.pulse)
                Text("\(codes.count) of 25 samples decoded")
            }
            clock(record.seconds)
        }.font(.subheadline).precisionPanel()
    }

    @ViewBuilder private func storedAxes(_ name: String, _ block: SensorReview.StoredMotion.Block) -> some View {
        LabeledContent(name, value: "\(block.samples.count) of 100")
        Text("Rate \(block.rate) Hz · Range code \(block.range) · Flags \(block.flags)").font(.footnote)
        if block.rails > 0 { LabeledContent("Axis values at limits", value: String(block.rails)) }
        if !block.samples.isEmpty { axes(name, block.samples, seconds: nil) }
    }

    private func axes(_ title: String, _ data: [SIMD3<Int16>], seconds: UInt32?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            Text("\(data.count) samples per axis · Raw counts").font(.footnote).foregroundStyle(Palette.secondaryText)
            ForEach(0..<3) { i in
                SignalTrace(name: ["X", "Y", "Z"][i], values: data.map { Int($0[i]) },
                            tint: [Palette.activity, Palette.action, Palette.sleep][i])
            }
            clock(seconds)
        }.precisionPanel()
    }

    @ViewBuilder private func clock(_ seconds: UInt32?) -> some View {
        if let seconds {
            Text("Band second \(String(seconds))").font(.caption.monospacedDigit()).foregroundStyle(Palette.secondaryText)
        }
    }
}

struct SignalTrace: View {
    let name: String
    let values: [Int]
    let tint: Color

    var body: some View {
        if let low = values.min(), let high = values.max() {
            VStack(spacing: 5) {
                LabeledContent(name, value: low == high ? "\(low)" : "\(low) to \(high)")
                    .font(.caption.weight(.medium).monospacedDigit())
                Canvas { context, size in
                    var path = Path()
                    for (index, value) in values.enumerated() {
                        let x = size.width * CGFloat(index) / CGFloat(max(1, values.count - 1))
                        let y = low == high ? size.height / 2 :
                            1 + (size.height - 2) * CGFloat(high - value) / CGFloat(high - low)
                        if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    context.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                }
                .frame(height: 40).accessibilityHidden(true)
            }
        }
    }
}
