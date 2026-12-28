import SwiftUI

struct BandDataView: View {
    @AppStorage("froop.sensorDiagnostics") private var showDiagnostics = false
    let receiver: Receiver
    @Environment(\.scenePhase) private var phase
    @Environment(HealthWriter.self) private var writer
    @State private var history = false
    @State private var retry = false
    @State private var sessions: [Recording]?
    @State private var transfer: LiveDatabase.BackgroundTransfer?
    @State private var failed = false

    var body: some View {
        let recorder = receiver.recorder
        let canRead = phase == .active && !history
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                source
                if !writer.status.isEmpty {
                    Label(writer.status, systemImage: "heart.fill").font(.subheadline)
                }
                if canRead, !receiver.relaying, !FeatureContext(day: .now).sample {
                    BandHistoryStatus(receiver: receiver)
                }
                if let failure = recorder.failure {
                    Label(failure, systemImage: "exclamationmark.triangle").font(.subheadline)
                }
                if recorder.saving {
                    LabeledContent(recorder.recording ? "Readings saved" : "Finishing…", value: "\(recorder.saved)")
                    Text("Open this session in History after recording stops.").foregroundStyle(.secondary)
                }
                if recorder.pending > 0 && recorder.saving {
                    ProgressView("Adding background readings…")
                } else if let transfer {
                    backgroundSummary(transfer)
                }
                NavigationLink {
                    BandTrends(receiver: receiver)
                } label: {
                    HStack {
                        Label("Heart rate trends", systemImage: "chart.xyaxis.line")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
                    }
                    .font(.headline)
                    .frame(minHeight: 44)
                }
                if failed {
                    ContentUnavailableView {
                        Label("Recordings unavailable", systemImage: "lock")
                    } description: {
                        Text("Unlock your iPhone, check available storage and try again. Froop will check for pending readings.")
                    } actions: {
                        Button("Try again") { retry.toggle() }.frame(minHeight: 44)
                    }
                } else if let sessions {
                    if let latest = sessions.first {
                        latestSession(latest)
                        if sessions.count > 1 {
                            Text("Previous sessions").font(.headline)
                            ForEach(sessions.dropFirst().prefix(4)) { item in
                                LabeledContent(item.start.formatted(), value: range(item))
                                    .font(.subheadline.monospacedDigit())
                            }
                        }
                        Button {
                            history = true
                        } label: {
                            Label("Review all recordings", systemImage: "clock.arrow.circlepath")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                    } else if !recorder.saving {
                        ContentUnavailableView("No saved sessions", systemImage: "waveform",
                            description: Text("Connect your MG in Live, then turn on automatic recording."))
                    }
                } else {
                    ProgressView("Loading recordings…").frame(maxWidth: .infinity)
                }
                Text("Session times show when your iPhone received each reading. If the connection drops, you’ll see a gap.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !receiver.relaying {
                    DisclosureGroup("Advanced") {
                        Toggle("Show sensor diagnostics", isOn: $showDiagnostics)
                            .accessibilityIdentifier("band.sensorDiagnostics")
                            .padding(.top, 8)
                        Text("See technical details in Live, recordings and health reports. This won’t start a recording or change your band.")
                            .font(.footnote).foregroundStyle(Palette.secondaryText)
                    }
                    .precisionPanel()
                    SensorLinkRow(receiver: receiver)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Palette.night)
        .navigationTitle("Band data")
        .privacySensitive()
        .sheet(isPresented: $history) { RecordingHistory(recorder: recorder) }
        .onChange(of: recorder.recoveryRevision) { retry.toggle() }
        .task(id: canRead ? [retry, recorder.saving] : nil) {
            sessions = nil
            transfer = nil
            failed = false
            guard canRead else { return }
            do {
                let rows = try await recorder.completed()
                let latest = await recorder.database.lastTransfer
                guard !Task.isCancelled else { return }
                transfer = latest
                sessions = rows
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .onDisappear {
            sessions = nil
            transfer = nil
        }
    }

    private func backgroundSummary(_ transfer: LiveDatabase.BackgroundTransfer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Background readings", systemImage: "checkmark.circle.fill")
                .font(.headline).foregroundStyle(Palette.action)
            Text(transfer.completed, format: .dateTime.year().month().day().hour().minute().second())
                .font(.subheadline).foregroundStyle(.secondary)
            LabeledContent("Added to History", value: transfer.added.formatted())
            if transfer.alreadySaved > 0 {
                LabeledContent("Already saved", value: transfer.alreadySaved.formatted())
            }
            Text("Last transfer on this iPhone. Only includes readings Froop received while listening.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .padding(16)
        .background(Palette.forest, in: RoundedRectangle(cornerRadius: 18))
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("WHOOP MG", systemImage: "sensor.tag.radiowaves.forward")
                .font(.headline).foregroundStyle(Palette.action)
            Group {
                if receiver.relaying {
                    Text("Simulator relay readings are temporary.")
                } else if receiver.active && receiver.session.hasNotifications {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let now = ContinuousClock.now
                        Text(receiver.session.current(at: now) == nil
                             ? receiver.connectionStatus(at: now) : "Receiving heart rate in Live")
                    }
                } else {
                    Text(receiver.connectionStatus(at: .now))
                }
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func range(_ session: Recording) -> String {
        session.low == session.high ? "\(session.low) bpm" : "\(session.low)–\(session.high) bpm"
    }

    private func latestSession(_ item: Recording) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Last saved session", systemImage: "heart.fill")
                .font(.headline).foregroundStyle(Palette.pulse)
            Text(range(item)).font(.largeTitle.bold().monospacedDigit())
            Text(item.start, format: .dateTime.year().month().day().hour().minute().second())
                .font(.subheadline).foregroundStyle(.secondary)
            Divider()
            LabeledContent("Heart rate readings", value: "\(item.count)")
            LabeledContent("With beat intervals", value: "\(item.withRR)")
            LabeledContent("Recording breaks", value: "\(item.breaks)")
        }
        .padding(20)
        .background(Palette.forest, in: RoundedRectangle(cornerRadius: 22))
    }
}

struct BandTrends: View {
    let receiver: Receiver
    var focusedDay: Date?
    var focusedBand = false
    @State private var band: Bool

    init(receiver: Receiver, focusedDay: Date? = nil, focusedBand: Bool = false) {
        self.receiver = receiver
        self.focusedDay = focusedDay
        self.focusedBand = focusedBand
        _band = State(initialValue: focusedBand)
    }
    @State private var conflicts = 0
    private var canReadBand: Bool { !receiver.relaying && !FeatureContext(day: .now).sample }
    private var usesBand: Bool { focusedDay == nil ? band : focusedBand }
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var span = RateTrend.Span.week
    @State private var first = Calendar.current.date(byAdding: .day, value: -6, to: .now) ?? .now
    @State private var last = Date.now
    @State private var result: RateTrend?
    @State private var failed = false
    @State private var through = Date.now

    private var period: DateInterval? {
        if let focusedDay {
            return RateTrend.Span.custom.interval(through: through, from: focusedDay, to: focusedDay)
        }
        return span.interval(through: through, from: first, to: last)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if focusedDay == nil {
                    Picker("Heart rate source", selection: $band) {
                        Text("iPhone recording").tag(false)
                        Text("Band history").tag(true)
                    }
                    .pickerStyle(.segmented)
                    rangePicker
                }
                if usesBand {
                    Text("Saved on your band · Shown by band time")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if conflicts > 0 {
                    Text("Conflicting band readings were left out.").font(.footnote)
                }
                if let period {
                    Text(dates(period))
                        .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                }
                if period == nil {
                    Text("Choose both dates in order, through today. Select up to \(RateTrend.maximumDays) days, including both dates.")
                } else if usesBand && !canReadBand {
                    Text("Band history is unavailable during sync or preview.")
                } else if failed {
                    Text("Couldn’t read recordings. Unlock this iPhone and refresh.")
                } else if let result, result.period == period {
                    if result.days.isEmpty {
                        ContentUnavailableView("No readings", systemImage: "heart.slash",
                            description: Text(usesBand ? "No usable band readings for this period." : "No iPhone recordings for this period. Check Band history for saved readings."))
                    } else {
                        chart(result)
                        let single = result.dayCount == 1
                        Text(single ? "15-minute ranges" : "Daily ranges")
                            .font(.title3.bold()).accessibilityAddTraits(.isHeader)
                        LazyVStack(spacing: 0) {
                            ForEach((single ? result.quarters : result.days).reversed(), id: \.start) { item in
                                if single {
                                    row(item, day: result.period)
                                } else {
                                    NavigationLink {
                                        BandTrends(receiver: receiver, focusedDay: item.start, focusedBand: usesBand)
                                    } label: {
                                        row(item, day: nil)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityHint("Inspect this day in 15-minute intervals")
                                }
                                Divider()
                            }
                        }
                    }
                } else {
                    ProgressView("Checking recorded days…")
                }
            }
            .padding()
            .padding(.bottom, PrecisionLayout.dockClearance)
        }
        .background(Palette.night)
        .navigationTitle("Heart rate trends")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Refresh", systemImage: "arrow.clockwise") { refresh() }
        }
        .privacySensitive()
        .onChange(of: phase) { _, next in
            if next == .active { refresh() } else { result = nil }
        }
        .onChange(of: band) { _, _ in refresh() }
        .onChange(of: canReadBand) { _, _ in refresh() }
        .onChange(of: receiver.archiveRevision) { _, _ in refresh() }
        .onChange(of: span) { _, _ in refresh() }
        .onChange(of: first) { _, _ in refresh() }
        .onChange(of: last) { _, _ in refresh() }
        .task(id: phase == .active ? through : nil) { await load() }
    }

    private var rangePicker: some View {
        VStack(spacing: 6) {
            if typeSize >= .xxLarge {
                Picker("Time range", selection: $span) {
                    ForEach(RateTrend.Span.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
            } else {
                choices([.today, .yesterday, .week, .month])
                choices([.quarter, .halfYear, .year, .custom])
            }
            if span == .custom {
                DatePicker("From", selection: $first, in: ...max(.now, first), displayedComponents: .date)
                DatePicker("Through", selection: $last, in: ...max(.now, last), displayedComponents: .date)
            }
        }
    }

    private func choices(_ options: [RateTrend.Span]) -> some View {
        HStack(spacing: 5) {
            ForEach(options, id: \.self) { option in
                Button { span = option } label: {
                    Text(option.rawValue).font(.caption.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.72)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(option == span ? Palette.activity : Color.primary)
                        .background(option == span ? Palette.activity.opacity(0.15) : Palette.forest, in: Capsule())
                        .overlay {
                            if option == span { Capsule().strokeBorder(Palette.activity) }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == span ? .isSelected : [])
            }
        }
    }

    private func dates(_ interval: DateInterval) -> String {
        let start = interval.start.formatted(date: .abbreviated, time: .omitted)
        let end = interval.end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted)
        let label = start == end ? start : "\(start) – \(end)"
        return through < interval.end ? "\(label) · through \(interval.clockTime(through, seconds: true))" : label
    }

    private func row(_ item: RateWindow, day: DateInterval?) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                 : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                if let day {
                    let end = min(day.end, through, item.start.addingTimeInterval(RateWindow.quarterHour))
                    Text("\(day.clockTime(item.start)) – \(day.clockTime(end, seconds: end == through))")
                } else {
                    Text(item.start, format: .dateTime.weekday().month().day().year())
                }
                Text(item.count == 1 ? "1 reading" : "\(item.count) readings")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(item.low == item.high ? "\(item.low) bpm" : "\(item.low)–\(item.high) bpm")
                .font(.headline.monospacedDigit())
            if day == nil {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 10).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func refresh() {
        result = nil
        conflicts = 0
        through = .now
    }

    private func load() async {
        guard phase == .active, let period else { return }
        failed = false
        do {
            let database = receiver.recorder.database
            if usesBand {
                guard canReadBand else { return }
                let saved = try await database.storedTrend(in: period, through: through)
                try Task.checkCancellation()
                conflicts = saved.conflicts
                result = saved.trend
            } else {
                let data = try await RateTrend.read(from: database, period: period, through: through)
                try Task.checkCancellation()
                result = data
            }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private func chart(_ trend: RateTrend) -> some View {
        let single = trend.dayCount == 1
        return VStack(alignment: .leading, spacing: 12) {
            Text("Recorded heart rate").lifeCaption().foregroundStyle(.secondary)
            if let low = trend.days.map(\.low).min(), let high = trend.days.map(\.high).max() {
                Text(low == high ? "\(low) bpm" : "\(low)–\(high) bpm")
                    .font(.title.bold().monospacedDigit())
            }
            if !single {
                Text("\(trend.days.count) of \(trend.dayCount) days with readings")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            RateChart(windows: single ? trend.quarters : trend.days, period: trend.period, through: through, daily: !single)
                .id(trend.period)
            Text(single
                 ? "Each mark shows the low and high in a 15-minute interval. Empty intervals have no saved readings."
                 : "Each mark shows a day’s low and high. One reading counts as a day. Gaps stay blank.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .background(Palette.forest, in: RoundedRectangle(cornerRadius: 18))
    }
}
