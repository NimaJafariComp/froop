import SwiftUI

@main
struct PulseApp: App {
    @UIApplicationDelegateAdaptor(PulseDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup { Dashboard(receiver: delegate.receiver) }
    }
}

@MainActor
private final class PulseDelegate: NSObject, UIApplicationDelegate {
    let receiver = Receiver()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        receiver.prepareForRestoration()
        return true
    }
}

enum PulseAppearance: String, CaseIterable {
    case dark = "Dark", light = "Light", system = "System"

    var scheme: ColorScheme? {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

enum PulseTab: Hashable {
    case today, activity, sleep, health, more
    case live, band, apps, community
}

extension Binding where Value == Date? {
    var dayOffset: Binding<Int> {
        Binding<Int> {
            guard let selected = self.wrappedValue else { return 0 }
            let calendar = Calendar.current
            return Swift.min(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: .now),
                                                  to: calendar.startOfDay(for: selected)).day ?? 0)
        } set: { value in
            let calendar = Calendar.current
            self.wrappedValue = value < 0 ? calendar.date(byAdding: .day, value: value, to: calendar.startOfDay(for: .now)) : nil
        }
    }
}

private struct Dashboard: View {
    @Environment(\.scenePhase) private var phase
    let receiver: Receiver
    @State private var coachSession = CoachSession()
    @State private var heartWriter = HealthWriter()
    @State private var strava = StravaConnection()
    @AppStorage("pulse.appearance") private var appearance = PulseAppearance.dark
    @State private var selectedTab = PulseTab.today
    @State private var healthPath: [HealthOverview.Page] = []
    @State private var morePath: [PulseTab] = []
    // Today follows midnight. An explicitly selected past day stays on that date.
    @State private var homeDay: Date?
    @State private var sleepDay: Date?
    @State private var activityDay: Date?

    @State private var showStrain = false
    @State private var prepareWorkout = false

    // Device and sharing links push inside More, keeping the five tab roots alive.
    private var route: Binding<PulseTab> {
        Binding(get: { selectedTab }, set: { destination in
            switch destination {
            case .live, .band, .apps, .community:
                morePath = [destination]
                selectedTab = .more
            case .more:
                morePath = []
                selectedTab = .more
            default:
                selectedTab = destination
            }
        })
    }

    var body: some View {
        let homeOffset = $homeDay.dayOffset
        let sleepOffset = $sleepDay.dayOffset
        let activityOffset = $activityDay.dayOffset
        TabView(selection: $selectedTab) {
            HomeView(receiver: receiver, tab: route, healthPath: $healthPath,
                     sleepOffset: sleepOffset, activityOffset: activityOffset, showStrain: $showStrain, prepareWorkout: $prepareWorkout,
                     offset: homeOffset)
                .toolbar(.hidden, for: .tabBar).tag(PulseTab.today)
            RunsView(receiver: receiver, strava: strava, tab: route, offset: activityOffset, showStrain: $showStrain, prepareWorkout: $prepareWorkout)
                .toolbar(.hidden, for: .tabBar).tag(PulseTab.activity)
            SleepOverview(receiver: receiver, tab: route, offset: sleepOffset)
                .toolbar(.hidden, for: .tabBar).tag(PulseTab.sleep)
            HealthOverview(receiver: receiver, tab: route, path: $healthPath)
                .toolbar(.hidden, for: .tabBar).tag(PulseTab.health)
            NavigationStack(path: $morePath) {
                LifeMenu(homeOffset: homeOffset.wrappedValue, tab: route)
                    .navigationDestination(for: PulseTab.self) { destination in
                        switch destination {
                        case .live: Monitor(receiver: receiver)
                        case .band: BandDataView(receiver: receiver)
                        case .apps: IntegrationsView(strava: strava)
                        case .community: CommunityView(tab: route)
                        default: EmptyView()
                        }
                    }
            }
            .toolbar(.hidden, for: .tabBar).tag(PulseTab.more)
        }
        .lifeDock(tab: route)
        .environment(receiver)
        .environment(heartWriter)
        .environment(coachSession)
        .task { await strava.restore() }
        #if targetEnvironment(simulator) && DEBUG && PULSE_SIM_BRIDGE
        .task { await receiver.relayIfRequested() }
        #endif
        .preferredColorScheme(appearance.scheme)
        .tint(Palette.action)
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .accessibilityHidden(phase != .active)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            receiver.unlocked(active: phase == .active)
            if phase == .active { coachSession.unlocked(receiver) }
        }
        .onChange(of: phase, initial: true) { _, next in
            if next == .background { coachSession.background(); receiver.enteredBackground() }
            if next == .active { receiver.enteredForeground(); coachSession.foreground(receiver) }
        }
    }
}

private struct Monitor: View {
    @AppStorage("froop.sensorDiagnostics") private var showDiagnostics = false
    let receiver: Receiver

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PrecisionLayout.sectionGap) {
                if receiver.session.hasNotifications || receiver.relaying {
                    TimelineView(.animation(minimumInterval: 0.25, paused: !receiver.session.hasNotifications)) { _ in
                        let now = ContinuousClock.now
                        reading(receiver.session.current(at: now), at: now)
                    }
                } else {
                    BandSetupGuide(status: receiver.connectionStatus(at: .now), active: receiver.active,
                                   canSelect: !receiver.nearby.isEmpty)
                }
                controls
                if !receiver.active { device }
                if !receiver.relaying {
                    TimelineView(.periodic(from: .now, by: 1)) { clock in
                        BandBattery(source: receiver.batterySource, active: receiver.active, now: clock.date)
                    }
                    recordingOptions
                    RecordingControls(recorder: receiver.recorder, sessionActive: receiver.active, automatic: receiver.automaticallyRecords)
                    SensorLinkRow(receiver: receiver)
                }
                if receiver.active {
                    sessionSummary
                    device
                }
            }
            .padding(.horizontal, PrecisionLayout.margin)
            .padding(.bottom, 24)
        }
        .background { LifeBackdrop() }
        .navigationTitle("Live")
    }

    private func reading(_ sample: HeartRate?, at now: ContinuousClock.Instant) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Heart rate", systemImage: "heart.fill")
                .font(.headline)
                .foregroundStyle(Palette.heart)
            PrecisionValue(value: sample.map { String($0.bpm) } ?? "—", unit: "bpm", size: 76)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(sample.map { "\($0.bpm) beats per minute" } ?? "No current reading")
            if !receiver.session.trend.isEmpty {
                HeartRateTrace(session: receiver.session, now: now)
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Label(receiver.connectionStatus(at: now),
                      systemImage: sample == nil ? "circle.dashed" : "waveform.path.ecg")
                    .font(.body.weight(.medium))
                    .monospacedDigit()
                if let sample, !receiver.relaying {
                    if sample.contact == false {
                        Text("Check that the sensor sits flat against your wrist.")
                    }
                    if showDiagnostics && !sample.rrTicks.isEmpty {
                        Text("Beat intervals · \(sample.rrTicks.map(String.init).joined(separator: " · ")) ticks")
                            .monospacedDigit()
                        Text("Raw timing from this broadcast. Tick length is unconfirmed.")
                            .font(.footnote)
                    }
                } else if sample == nil && !receiver.relaying && receiver.session.signalIssue(at: now) == nil {
                    Text("Waiting for your next heart rate reading…")
                }
            }
            .font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.primary)
        .precisionPanel()
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(receiver.nearby.keys.sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
                Button {
                    receiver.select(id)
                } label: {
                    Label(receiver.nearby[id] ?? "MG", systemImage: "sensor.tag.radiowaves.forward")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .privacySensitive()
            }
            Button {
                if receiver.active { receiver.stopFromControls() } else { receiver.scan() }
            } label: {
                Label(receiver.sensors.running ? "Stop signal check" : receiver.active ? "Stop" : "Find my MG",
                      systemImage: receiver.active ? "stop.fill" : "antenna.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Palette.action)
            .foregroundStyle(Palette.night)
            if receiver.active {
                Text(receiver.sensors.running ? "Keep Froop open until the signal check closes. Heart rate will continue." :
                     receiver.relaying ? "Test relay. Readings may be simulated and cannot be recorded." :
                     receiver.automaticallyRecords ? "Stop ends this session and turns off automatic recording." :
                     receiver.backgroundEnabled ? "Froop can keep listening in the background. Gaps are possible." :
                     "Switching apps or locking your phone ends live monitoring.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var recordingOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            if receiver.automaticallyRecords || receiver.session.count > 0 || receiver.settingError != nil {
                Toggle("Connect and record automatically", isOn: Binding(
                    get: { receiver.automaticallyRecords },
                    set: receiver.setAutomatic
                ))
                .tint(Palette.green)
                Text("Froop looks for your MG when you open the app and waits for it after a lost signal. Readings stay on this iPhone. Stop turns this off.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let error = receiver.settingError {
                Label(error, systemImage: "exclamationmark.triangle").font(.subheadline)
                Button("Clear automatic recording") { receiver.setAutomatic(false) }
            }
            if receiver.session.count > 0 {
                Toggle("Keep listening in background", isOn: Binding(
                    get: { receiver.backgroundEnabled }, set: receiver.setBackground
                ))
                    .tint(Palette.green)
                Text(backgroundExplanation)
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if receiver.backgroundEnabled && receiver.recorder.recording {
                Label(receiver.recorder.prepared ? "Background storage ready" : "Preparing background storage…",
                      systemImage: receiver.recorder.prepared ? "lock.shield" : "clock")
                    .font(.subheadline)
                Text("While Froop is in the background, new readings go to a separate protected file. Open Froop to add them to history. iOS may interrupt capture.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var backgroundExplanation: String {
        guard receiver.automaticallyRecords else { return "For this session only. Automatic recording remembers this choice." }
        guard receiver.backgroundEnabled else { return "Listening stops when you leave Froop. This choice is saved for your MG." }
        guard receiver.restorationRegistered else {
            return "Background listening is on. Froop can request connection recovery from iOS on the next app launch."
        }
        return "Froop can resume if iOS restores this connection. Open Froop after a force quit or if recording stops."
    }

    private var sessionSummary: some View {
        GroupBox("This session") {
            VStack(spacing: 12) {
                LabeledContent("Readings", value: "\(receiver.session.count)")
                if showDiagnostics, receiver.recorder.recording, receiver.recorder.pending == 0, let span = receiver.recorder.longestProtectedSpan {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Last period with iPhone data locked")
                        if span.count > 1 {
                            let duration = span.duration < 1 ? "<1 s" : Duration.seconds(Int(span.duration))
                                .formatted(.units(allowed: [.hours, .minutes, .seconds]))
                            let step = span.largestGap < 0.001 ? "<0.001" : span.largestGap.formatted(.number.precision(.fractionLength(0...3)))
                            Text("The longest stretch had \(span.count) readings over \(duration). Up to \(step) s between readings.")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Text("Only isolated readings were saved.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
                BeatIntervalSummary(quality: receiver.session.intervalQuality)
                LabeledContent("Gaps of 5 seconds or more", value: "\(receiver.session.gaps)")
                if showDiagnostics {
                    LabeledContent("Rejected", value: "\(receiver.session.rejected)")
                    LabeledContent("Reconnect attempts", value: "\(receiver.session.reconnects)")
                }
            }
            .padding(.top, 8)
        }
    }

    private var device: some View {
        GroupBox("Band and firmware") {
            VStack(alignment: .leading, spacing: 14) {
                LabeledContent("Installed firmware", value: receiver.firmwarePending ? "Reading…" : receiver.firmware ?? "—")
                if let error = receiver.firmwareError {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                }
                if receiver.canRefreshFirmware {
                    Button { receiver.refreshFirmware() } label: {
                        Label("Read version from MG", systemImage: "arrow.clockwise")
                            .frame(minHeight: 44)
                    }
                    .accessibilityHint("Checks the installed version without changing your band.")
                }
                Divider()
                DisclosureGroup("Pairing and updates") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Froop receives the Bluetooth heart rate broadcast. A live reading doesn’t confirm WHOOP pairing or a history sync.")
                            .font(.subheadline)
                        Text("For first-time pairing, wake the MG on its charger. When the light flashes blue, choose Pair New Device in WHOOP and select WHOOP 5.0. Complete pairing in the WHOOP app.")
                            .font(.subheadline)
                        Text("Only WHOOP can confirm update eligibility. In the WHOOP app, open Device Settings, then Advanced Settings and Firmware Check.")
                            .font(.subheadline)
                        Text("Check that your data has synced first. WHOOP asks for at least 20% battery and a nearby phone. An update may interrupt recording for up to 10 minutes.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if receiver.active {
                            Text("Stop this session before switching to WHOOP.")
                                .font(.subheadline.bold())
                        } else {
                            Link("MG pairing guide", destination: URL(string: "https://support.whoop.com/s/article/Setting-Up-Your-WHOOP-4-0")!)
                                .frame(minHeight: 44)
                            Link(destination: URL(string: "https://apps.apple.com/app/id933944389")!) {
                                Label("WHOOP on the App Store", systemImage: "arrow.up.right.square")
                                    .frame(minHeight: 44)
                            }
                            Link(destination: URL(string: "https://support.whoop.com/s/article/WHOOP-3-0-and-4-0-How-to-Update-Your-Product-s-Firmware")!) {
                                Label("Firmware update guide", systemImage: "book")
                                    .frame(minHeight: 44)
                            }
                            Link("MG firmware release notes", destination: URL(string: "https://support.whoop.com/s/article/WHOOP-5-0-MG-Firmware-Release-Notes")!)
                                .frame(minHeight: 44)
                        }
                    }
                    .padding(.top, 8)
                }
                .frame(minHeight: 44)
            }
            .padding(.top, 8)
        }
    }
}

struct HeartRateTrace: View {
    let session: LiveSession
    let now: ContinuousClock.Instant

    var body: some View {
        let points = session.trend.filter { now - $0.time <= .seconds(60) }
        if let low = points.map(\.bpm).min(), let high = points.map(\.bpm).max() {
            Canvas { context, size in
                let span = max(Double(high - low), 12)
                let mid = (Double(low) + Double(high)) / 2
                for fraction in [0.2, 0.5, 0.8] {
                    var grid = Path()
                    grid.move(to: CGPoint(x: 0, y: size.height * fraction))
                    grid.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
                    context.stroke(grid, with: .color(Palette.secondaryText.opacity(0.28)),
                                   style: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                }
                var path = Path()
                var start: CGPoint?
                var last = CGPoint.zero
                for (index, point) in points.enumerated() {
                    let age = (now - point.time) / .seconds(1)
                    let x = (1 - age / 60) * (size.width - 10) + 5
                    let y = size.height / 2 - (Double(point.bpm) - mid) / span * (size.height - 12)
                    let position = CGPoint(x: x, y: y)
                    if start == nil {
                        start = position
                        path.move(to: position)
                    } else {
                        path.addLine(to: position)
                    }
                    last = position
                    // Close each fill separately so a lost signal stays blank even below the line.
                    if index == points.count - 1 || points[index + 1].startsSegment, let first = start {
                        var fill = path
                        fill.addLine(to: CGPoint(x: x, y: size.height))
                        fill.addLine(to: CGPoint(x: first.x, y: size.height))
                        fill.closeSubpath()
                        context.fill(fill, with: .linearGradient(
                            Gradient(colors: [Palette.heart.opacity(0.42), Palette.heart.opacity(0.01)]),
                            startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                        context.stroke(path, with: .color(Palette.heart),
                                       style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                        if first == position {
                            context.fill(Path(ellipseIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4)), with: .color(Palette.heart))
                        }
                        path = Path()
                        start = nil
                    }
                }
                context.fill(Path(ellipseIn: CGRect(x: last.x - 4, y: last.y - 4, width: 8, height: 8)),
                             with: .color(Palette.heart))
            }
            .frame(height: 95)
            .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("60s ago")
                    Spacer()
                    Text("\(low)–\(high) bpm").fontWeight(.semibold)
                    Spacer()
                    Text("Now")
                }
                Text("Last minute · \(low)–\(high) bpm")
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(Palette.secondaryText)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Last minute, \(low) to \(high) beats per minute")
        }
    }
}
