import SwiftUI

enum Milestone: Identifiable, CaseIterable {
    case sleep, recovery, strain, stress, monitor, plans, vo2, healthspan

    var id: String { feature.id }

    var feature: CalibrationTimeline.Feature {
        switch self {
        case .sleep: .sleepInsights
        case .recovery: .recovery
        case .strain: .strainTarget
        case .stress: .stress
        case .monitor: .healthMonitor
        case .plans: .weeklyPlan
        case .vo2: .vo2Max
        case .healthspan: .healthspan
        }
    }

    var explanation: String { feature.meaning }
}

extension FeatureContext {
    @MainActor
    func calibration(now: Date) -> CalibrationSnapshot {
        #if DEBUG && targetEnvironment(simulator)
        if sample { return CalibrationSnapshot(exampleDay: day, now: now, gaps: gaps) }
        #endif
        return CalibrationSnapshot(day: day, now: now)
    }
}

struct CalibrationShortcut: View {
    let day: Date
    let open: () -> Void

    var body: some View {
        let snapshot = FeatureContext(day: day).calibration(now: .now)
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: "circle.dashed").font(.title3).foregroundStyle(Palette.sleep)
                VStack(alignment: .leading, spacing: 3) {
                    Text(snapshot.sample ? "Calibration · Sample" : "Calibration").font(.subheadline.bold())
                    Text(snapshot.sample ? snapshot.summary : "Nightly baselines and feature requirements").font(.footnote).foregroundStyle(Palette.secondaryText)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Palette.secondaryText)
            }
            .frame(minHeight: 52).multilineTextAlignment(.leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("calibration.today")
    }
}

struct CalibrationView: View {
    private typealias Item = CalibrationTimeline.Progress
    private typealias Feature = CalibrationTimeline.Feature
    let offset: Int
    let showHealth: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var selected: Feature?
    @State private var query = ""
    @State private var chosenDay: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            let day = chosenDay ?? Calendar.current.date(byAdding: .day, value: offset, to: clock.date) ?? clock.date
            let snapshot = FeatureContext(day: day).calibration(now: clock.date)
            VStack(spacing: 0) {
                LifeHeader(title: "Calibration Timeline", close: { dismiss() })
                dateBar(day, now: clock.date)
                if snapshot.sample { CalibrationSampleLabel() }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if query.isEmpty {
                            if snapshot.sample { introduction(snapshot) }
                            else { OvernightCalibration(day: day, now: clock.date) }
                        }
                        search
                        if !snapshot.sample {
                            Text("Feature requirements · Reference").font(.headline)
                        }
                        groups(snapshot.rows).id(query)
                        Button("View Health tab", systemImage: "arrow.right") {
                            dismiss()
                            showHealth()
                        }
                        .font(.subheadline.bold()).foregroundStyle(Palette.action).frame(minHeight: 44)
                    }
                    .padding(.horizontal, PrecisionLayout.margin).padding(.top, 10).padding(.bottom, 28)
                }
                .scrollDismissesKeyboard(.immediately)
            }
            .sheet(item: $selected) { feature in
                CalibrationDetail(feature: feature, day: day)
            }
        }
        .buttonStyle(.plain)
        .background { LifeBackdrop(timeline: true) }
        .privacySensitive().opacity(phase == .active ? 1 : 0).accessibilityHidden(phase != .active)
    }

    private func dateBar(_ day: Date, now: Date) -> some View {
        HStack {
            Button { chosenDay = Calendar.current.date(byAdding: .day, value: -1, to: day) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Previous day").accessibilityIdentifier("calibration.previous")
            Spacer()
            DatePicker("Reporting date", selection: Binding(get: { day }, set: { chosenDay = $0 }),
                       in: ...now, displayedComponents: .date)
                .labelsHidden().fixedSize()
            Spacer()
            Button { chosenDay = Calendar.current.date(byAdding: .day, value: 1, to: day) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Next day").accessibilityIdentifier("calibration.next")
            .disabled(Calendar.current.isDate(day, inSameDayAs: now))
        }
        .font(.subheadline.bold()).padding(.horizontal, PrecisionLayout.margin)
    }

    private func introduction(_ snapshot: CalibrationSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if snapshot.sample || snapshot.timeline.sleeps > 0 {
                let count = min(7, snapshot.timeline.sleeps)
                HStack(spacing: 15) {
                    CalibrationRing(count: count, target: 7, diameter: 68)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("First week").font(.title3.bold()).foregroundStyle(.primary)
                        Text("\(count) of 7 sleeps").font(.subheadline.bold().monospacedDigit())
                    }
                }
                Text("A night can count toward calibration even if you don’t get a Recovery score.")
            } else {
                Text("What counts?").font(.title3.bold()).foregroundStyle(.primary)
                Text("Calibration starts when Froop can detect a full night of sleep. Logging your bedtime or recording heart rate alone won’t count.")
            }
        }
        .font(.subheadline).foregroundStyle(Palette.secondaryText).fixedSize(horizontal: false, vertical: true)
    }

    private var search: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryText)
            TextField("Find a feature", text: $query).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                .accessibilityIdentifier("calibration.search")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 14).frame(minHeight: 46).background(Palette.forest, in: Capsule())
    }

    @ViewBuilder private func groups(_ items: [Item]) -> some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = items.filter { search.isEmpty || $0.feature.title.localizedStandardContains(search)
            || $0.feature.id.localizedCaseInsensitiveContains(search) }
        let sections = Dictionary(grouping: filtered, by: \.group)
        if filtered.isEmpty {
            ContentUnavailableView("No matching features", systemImage: "magnifyingglass")
        }
        ForEach(Item.Group.allCases, id: \.self) { group in
            if let members = sections[group] {
                let ordered = prioritized(members)
                if search.isEmpty && [.setup, .services, .unavailable, .unknown].contains(group) {
                    DisclosureGroup {
                        rows(ordered)
                    } label: {
                        Text(group.rawValue).font(.headline).frame(minHeight: 44)
                    }
                    .precisionPanel()
                } else {
                    Text(group.rawValue).font(.headline).accessibilityAddTraits(.isHeader)
                    rows(ordered).padding(.horizontal, 14)
                        .background(Palette.forest, in: RoundedRectangle(cornerRadius: PrecisionLayout.panelRadius))
                }
            }
        }
    }

    private func prioritized(_ members: [Item]) -> [Item] {
        let keys = Milestone.allCases.map(\.feature)
        return keys.compactMap { key in members.first { $0.feature == key } }
            + members.filter { !keys.contains($0.feature) }
    }

    private func rows(_ items: [Item]) -> some View {
        VStack(spacing: 0) {
            ForEach(items, id: \.feature) { item in
                if item.feature != items.first?.feature { Divider() }
                Button { selected = item.feature } label: {
                    HStack(spacing: 12) {
                        if item.group == .learning, let step = item.ringRequirement {
                            CalibrationRing(count: step.current, target: step.target, diameter: 38)
                        } else if let milestone = Milestone.allCases.first(where: { $0.feature == item.feature }) {
                            MilestoneArtwork(item: milestone).scaleEffect(0.64).frame(width: 44, height: 44)
                        } else {
                            Image(systemName: item.feature.icon).font(.title3).foregroundStyle(Palette.sleep)
                                .frame(width: 44)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.feature.title).font(.subheadline.bold())
                            Text(item.subtitle).font(.footnote.monospacedDigit()).foregroundStyle(Palette.secondaryText)
                            if item.group == .learning, item.ringRequirement == nil, item.feature != .sleepDetection, let next = item.next {
                                SleepMarks(count: next.target, credited: next.current)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Palette.secondaryText)
                    }
                    .frame(minHeight: 46).padding(.vertical, 12).multilineTextAlignment(.leading).contentShape(Rectangle())
                }
                .accessibilityLabel(item.feature.title).accessibilityValue(item.subtitle)
                .accessibilityHint("Show calibration details").accessibilityIdentifier("calibration.\(item.feature.id)")
            }
        }
    }
}

struct MilestoneArtwork: View {
    let item: Milestone
    var highlighted = false

    private var accent: Color {
        switch item {
        case .sleep: Palette.sleep
        case .recovery, .healthspan: Palette.pulse
        case .strain, .vo2, .plans: Palette.activity
        case .monitor: Palette.heart
        case .stress: Palette.stress
        }
    }

    var body: some View {
        ZStack {
            switch item {
            case .sleep:
                ForEach(0..<4) { level in
                    Image(systemName: "hexagon.fill").rotationEffect(.degrees(30))
                        .offset(y: CGFloat(3 - level) * 3)
                }
                Image(systemName: "moon.stars").font(.title2).foregroundStyle(Palette.night)
            case .recovery:
                Image(systemName: "sun.max.fill").font(.title2).offset(y: -19)
                Image(systemName: "mountain.2.fill").font(.system(size: 42)).offset(y: 7)
            case .strain:
                Image(systemName: "seal.fill")
                Image(systemName: "figure.arms.open").font(.title).foregroundStyle(Palette.night)
            case .stress:
                Circle().trim(from: 0.16, to: 0.84).stroke(lineWidth: 5)
                    .rotationEffect(.degrees(90)).frame(width: highlighted ? 84 : 58)
                if highlighted {
                    Circle().trim(from: 0.70, to: 0.80).stroke(accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .frame(width: 84, height: 84)
                }
                Image(systemName: "checkmark").font(.title.bold())
            case .monitor:
                Image(systemName: "magnifyingglass").bold()
                Image(systemName: "waveform.path.ecg").font(.title2).foregroundStyle(Palette.activity).offset(x: -9, y: -5)
            case .plans:
                ZStack {
                    Image(systemName: "clipboard.fill")
                    Image(systemName: highlighted ? "chart.xyaxis.line" : "list.bullet")
                        .font(.title2).foregroundStyle(Palette.night).offset(y: 4)
                }
                .rotationEffect(.degrees(12))
            case .vo2:
                Image(systemName: "rectangle.fill")
                Image(systemName: "chart.line.downtrend.xyaxis").font(.title2).foregroundStyle(Color.primary.opacity(0.5))
            case .healthspan:
                AgeOrb(emerald: true).frame(width: 52, height: 52)
                Image(systemName: "waveform").font(.title2).offset(y: 24)
            }
        }
        .font(.system(size: highlighted ? 74 : 53))
        .foregroundStyle(LinearGradient(colors: [accent, accent.opacity(0.34)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .compositingGroup().opacity(highlighted ? 1 : 0.88)
        .accessibilityHidden(true)
    }
}

struct HealthspanInfo: View {
    private var sample: (age: String, difference: String, pace: Double)?

    init() {}

    #if DEBUG && targetEnvironment(simulator)
    static var preview: Self {
        var view = Self()
        view.sample = ("28.1", "0.3", 1.1)
        return view
    }
    #endif

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(spacing: 0) {
            LifeHeader(title: "Healthspan", close: { dismiss() })
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(Milestone.healthspan.explanation)
                    Text(sample == nil ? "Froop can’t estimate your age or pace of aging yet."
                         : "Illustrative example only. These values are fictional.")
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Understanding Healthspan", systemImage: "person.2")
                            .font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                            .padding(.horizontal, 4).padding(.vertical, 10)
                        VStack(spacing: 38) {
                            example
                            AgePaceScale(pace: sample?.pace)
                        }
                        .padding(.horizontal, 12).padding(.bottom, 16).padding(.top, 84)
                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(12)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                }
                .font(.subheadline.weight(.medium)).lineSpacing(3).foregroundStyle(Color.primary.opacity(0.78))
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
        }
        .padding(.top, 20)
        .background { LifeBackdrop(timeline: false) }
        .presentationDetents([.fraction(0.89), .large])
        .presentationDragIndicator(.visible)
    }

    private var example: some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(spacing: 18)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            value(sample?.difference ?? "--", label: "Years Younger", color: Palette.activity)
            VStack(spacing: 2) {
                Text(sample?.age ?? "--").font(.title2.bold()).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                Text(sample == nil ? "Health age" : "Example age").lifeCaption().multilineTextAlignment(.center)
                    .dynamicTypeSize(...DynamicTypeSize.large)
            }
            .foregroundStyle(.white)
            .frame(minWidth: 104, minHeight: 104)
            .background { AgeOrb().frame(width: 104, height: 104) }
            value(sample.map { String($0.pace) } ?? "--", label: "Pace of Aging", color: .primary)
        }
        .foregroundStyle(.primary)
        .accessibilityElement(children: .combine)
    }

    private func value(_ number: String, label: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(number).font(.subheadline.bold()).foregroundStyle(color)
            Text(label).font(.caption2.bold()).tracking(0.7).textCase(.uppercase)
                .foregroundStyle(Color.primary.opacity(0.72)).lineLimit(size.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.7)
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

}

struct AgePaceScale: View {
    let pace: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Pace of Aging").lifeCaption()
            HStack {
                Text("Slow")
                Spacer()
                Text(pace.map { "\($0.formatted(.number.precision(.fractionLength(1...2))))×" } ?? "--").font(.title3.bold()).foregroundStyle(.primary)
                Spacer()
                Text("Fast")
            }
            Canvas { context, bounds in
                for tick in 0...80 {
                    let marker = pace.map { abs((1 + $0) * 20 - Double(tick)) < 0.5 } ?? false
                    let x = (bounds.width - 2) * Double(tick) / 80
                    let bar = CGRect(x: x, y: marker ? 0 : 4, width: 2, height: bounds.height - (marker ? 0 : 8))
                    context.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(Color.primary.opacity(marker ? 1 : 0.14)))
                }
            }
            .frame(height: 30)
            HStack {
                Text("-1.0×")
                Spacer()
                Text("1.0×")
                Spacer()
                Text("3.0×")
            }
        }
        .font(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pace of aging")
        .accessibilityValue(pace.map { "Example, \($0) times" } ?? "Unavailable")
    }
}

struct AgeOrb: View {
    var emerald = false

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            if emerald {
                let gradient = Gradient(colors: [.black, .black, .black, .black, .black,
                                                Palette.pulse.opacity(0.12), Palette.pulse.opacity(0.30), .clear])
                context.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)),
                             with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: radius))
                // Fixed polar coordinates keep the illustration still as live readings refresh.
                let count = radius > 80 ? 3600 : 720
                for i in 0..<count {
                    let angle = Double(i) * 2.399963
                    let wave = cos(angle * 4 + Double(i % 23) * 0.07) * 0.036
                    let depth = sin(Double(i) * 7.39)
                    let distance = radius * (0.81 + wave + depth * 0.091 + 0.067 * sin(Double(i) * 0.27))
                    let scale = i.isMultiple(of: 13) ? 0.018 : 0.009
                    let diameter = max(0.65, radius * scale * (1 + 0.3 * depth))
                    let dot = CGRect(x: center.x + distance * cos(angle), y: center.y + distance * sin(angle),
                                     width: diameter, height: diameter)
                    let tint = i.isMultiple(of: 6) ? Color.white : Palette.pulse
                    context.fill(Path(ellipseIn: dot), with: .color(tint.opacity(0.44 + 0.32 * cos(Double(i) * 1.77))))
                }
                return
            }
            let disk = Path(ellipseIn: CGRect(origin: .zero, size: size))
            context.fill(disk, with: .radialGradient(Gradient(colors: [.black, .black, Palette.activity.opacity(0.4)]),
                                                     center: center, startRadius: 0, endRadius: radius))
            for i in 1...740 {
                let z = Double(i) / 370 - 1
                let angle = Double(i) * 2.4
                let distance = radius * sqrt(1 - z * z) * (0.94 + 0.05 * cos(5 * angle))
                let point = CGRect(x: center.x + distance * cos(angle), y: center.y + distance * sin(angle),
                                   width: 1.2, height: 1.2)
                let tint = point.midY < center.y ? Palette.activity : Palette.action
                context.fill(Path(ellipseIn: point), with: .color(tint.opacity(0.12 + 0.65 * abs(z))))
            }
        }
        .background(.black, in: Circle())
        .shadow(color: .black, radius: 6)
        .accessibilityHidden(true)
    }
}

#if DEBUG && targetEnvironment(simulator)
#Preview("Healthspan · illustrative example") { HealthspanInfo.preview }
#endif

/// Froop's rolling comparisons are separate from the published milestone rules.
struct OvernightCalibration: View {
    typealias Feature = CalibrationTimeline.Feature
    let day: Date
    let now: Date
    var feature: Feature?
    @Environment(Receiver.self) private var receiver: Receiver?
    @Environment(\.scenePhase) private var phase

    private struct Request: Equatable {
        let day: Date
        let closed: Bool
        let breathingWindow: DateInterval?
        let revision, retry: Int
    }

    private struct Row {
        let feature: Feature
        let name: String
        let count: Int
        let result: String?
    }

    @State private var loaded: (key: Request, rows: [Row])?
    @State private var failed: Request?
    @State private var retry = 0

    static func supports(_ feature: Feature) -> Bool {
        [.sleepInsights, .sleepNeed, .sleepConsistency, .recovery, .hrv, .skinTemperature, .respiratoryRate].contains(feature)
    }

    private var request: Request? {
        guard phase == .active, let receiver, !receiver.relaying,
              let period = RateWindow.overnight(endingOn: day) else { return nil }
        return Request(day: Calendar.current.startOfDay(for: day),
                       closed: BandReceiptPeriod.observed(period, through: now) == period,
                       breathingWindow: feature == nil || feature == .respiratoryRate
                           ? BandReceiptPeriod.observed(period, through: now) : nil,
                       revision: receiver.archiveRevision, retry: retry)
    }

    var body: some View {
        let key = request
        VStack(alignment: .leading, spacing: 12) {
            Text("Your nightly baseline").font(.headline)
            if let key, loaded?.key == key, let rows = loaded?.rows {
                ForEach(rows, id: \.feature) { row in
                    HStack(spacing: 12) {
                        CalibrationRing(count: row.count, target: 3, diameter: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.name).font(.subheadline.bold())
                            Text(status(row, closed: key.closed)).font(.footnote).foregroundStyle(Palette.secondaryText)
                        }
                    }.accessibilityElement(children: .combine)
                }
                Text("Each comparison needs three usable nights in the previous seven. The selected night is kept separate.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            } else if key == nil {
                Text("Waiting for saved nights.")
            } else if failed == key {
                Button("Couldn’t read saved nights. Try again") { retry += 1 }
            } else {
                ProgressView("Checking saved nights…")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .precisionPanel()
        .task(id: key) {
            loaded = nil
            failed = nil
            guard let key, let receiver else { return }
            let database = receiver.recorder.database
            do {
                var rows = [Row]()
                if feature != .skinTemperature && feature != .respiratoryRate {
                    let nights = try await database.recoveryHistory(endingOn: key.day, days: 1, through: now, forCalibration: true)
                    guard let night = nights[key.day] else { failed = key; return }
                    if feature == nil || feature == .sleepInsights {
                        rows.append(Row(feature: .sleepInsights, name: "Sleep", count: night.sleepNights,
                                        result: night.sleep.map { "\($0)% sleep score" }))
                    }
                    if feature == .sleepNeed {
                        rows.append(Row(feature: .sleepNeed, name: "Sleep duration reference", count: night.sleepNights,
                                        result: night.durationReference.map { seconds in
                                            let minutes = Int((seconds / 60).rounded())
                                            return "\(minutes / 60) hr \(minutes % 60) min"
                                        }))
                    }
                    if feature == .sleepConsistency {
                        rows.append(Row(feature: .sleepConsistency, name: "Sleep timing", count: night.sleepNights,
                                        result: night.midpointDeviationMinutes.map { "\($0) min variation" }))
                    }
                    if feature == nil || feature == .recovery || feature == .hrv {
                        let source = night.current.fromBand ? "Band history" : "Phone recording"
                        let suffix = night.pulseNights == 0 && !night.current.hasPulse ? "" : " · " + source
                        if feature == .hrv {
                            rows.append(Row(feature: .hrv, name: "HRV used for Recovery" + suffix, count: night.pulseNights,
                                            result: night.usualVariability.map { "\(Int($0.rounded())) ms baseline" }))
                        } else {
                            rows.append(Row(feature: .recovery, name: "Recovery" + suffix,
                                            count: night.pulseNights, result: night.recovery.map { "\($0)% recovery" }))
                        }
                    }
                }
                if feature == nil || feature == .skinTemperature {
                    let reference = try await database.skinReference(endingOn: key.day)
                    let period = RateWindow.overnight(endingOn: key.day)
                    var result: String?
                    if key.closed, let period, reference.celsius != nil,
                       let current = try await database.nightCoverage(in: period).skinCelsius {
                        result = reference.caption(for: current)
                    }
                    rows.append(Row(feature: .skinTemperature, name: "Skin temperature", count: reference.count, result: result))
                }
                if feature == nil || feature == .respiratoryRate {
                    var reading: BreathingNight?
                    if let period = key.breathingWindow, period.duration > 0 {
                        reading = BreathingNight.phone(try await database.overnightCoverage(in: period))
                        if reading == nil { reading = try await database.bandBreathing(in: period) }
                    }
                    let week = try await database.breathingWeek(endingOn: key.day, current: reading)
                    let value = !key.closed || week.baseline == nil ? nil : reading.map {
                        $0.rate.formatted(.number.precision(.fractionLength(1))) + " br/min"
                    }
                    rows.append(Row(feature: .respiratoryRate, name: "Respiratory rate", count: week.prior.count, result: value))
                }
                if !Task.isCancelled { loaded = (key, rows) }
            } catch {
                if !Task.isCancelled { failed = key }
            }
        }
    }

    private func status(_ row: Row, closed: Bool) -> String {
        if let result = row.result { return result + " · Experimental" }
        if row.count < 3 { return row.count == 2 ? "1 more night needed" : "\(3 - row.count) more nights needed" }
        return closed ? "Baseline ready · No reading this night" : "Baseline ready · Night in progress"
    }
}
