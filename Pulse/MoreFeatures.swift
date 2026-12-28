import Charts
import SwiftUI

struct MoreFeatures: View {
    let context: FeatureContext

    var body: some View {
        let snapshot = MoreSnapshot(context: context)
        VStack(alignment: .leading, spacing: 12) {
            heading("Band")
            FeatureRow(8, "Band history", "clock.arrow.circlepath", "Wear, charging, sync and gaps") {
                FeaturePage("Band history", context: context) { BandTimeline(snapshot: snapshot, context: context) }
            }
            FeatureRow(95, "Firmware update", "arrow.triangle.2.circlepath", "Before you update") {
                FeaturePage("Firmware update", context: context) { FirmwareChecklist(context: context) }
            }

            heading("Profile & account")
            FeatureRow(120, "Profile & units", "ruler") {
                FeaturePage("Profile & units", context: context) { ProfileUnits() }
            }
            FeatureRow(1, "Membership", "person.crop.circle.badge.checkmark") {
                FeaturePage("Membership", context: context) { MembershipReview() }
            }
            FeatureRow(121, "Family plan", "person.2") {
                FeaturePage("Family plan", context: context) { FamilySeats() }
            }
            FeatureRow(119, "Levels", "medal") {
                FeaturePage("Levels", context: context) { LifetimeProgress(snapshot: snapshot) }
            }

            heading("Privacy & data")
            FeatureRow(92, "Access & deletion", "lock.shield") {
                FeaturePage("Access & deletion", context: context) { DataRequest() }
            }
            FeatureRow(70, "Coach memory", "text.bubble") {
                FeaturePage("Coach memory", context: context) { if context.sample { CoachMemory() } else { CoachPreferences() } }
            }
            FeatureRow(77, "CSV files", "doc.text", "Plan an export or check column names") {
                FeaturePage("CSV files", context: context) { ArchiveReview(day: context.day) }
            }
            FeatureRow(93, "Web dashboard", "safari") {
                FeaturePage("Web dashboard", context: context) { WebComparison(day: context.day) }
            }

            heading("Connections")
            FeatureRow(80, "App access", "key", "Apple Health, Strava and partner permissions") {
                FeaturePage("App access", context: context) {
                    AccessReview()
                    heading("Partner connections")
                    ForEach(Partner.allCases) { partner in
                        FeatureRow(partner.rawValue, partner.name, partner.icon, partner.direction) {
                            FeaturePage(partner.name, context: context) {
                                PartnerReview(partner: partner, snapshot: snapshot)
                            }
                        }
                    }
                }
            }

            heading("Community")
            FeatureRow(85, "People", "person.badge.plus") {
                FeaturePage("People", context: context) { PeopleReview() }
            }
            FeatureRow(118, "Everyday Stats", "eye.slash", "Audience and Stealth Mode") {
                FeaturePage("Everyday Stats", context: context) { VisibilityReview() }
            }
            FeatureRow(86, "Teams", "person.3", "Leaderboard and privacy") {
                FeaturePage("Teams", context: context) { TeamReview(snapshot: snapshot) }
            }

            heading("On your iPhone")
            FeatureRow(104, "Widgets", "rectangle.grid.2x2") {
                FeaturePage("Widgets", context: context) { WidgetPreview(snapshot: snapshot) }
            }
            FeatureRow(105, "Workout Live Activity", "stopwatch") {
                FeaturePage("Workout Live Activity", context: context) { WorkoutSurface(snapshot: snapshot) }
            }
            FeatureRow(110, "Notifications", "bell") {
                FeaturePage("Notifications", context: context) { NotificationPreview() }
            }

            heading("Help")
            FeatureRow(94, "Support & services", "questionmark.circle", "Help, research and orders") {
                FeaturePage("Support & services", context: context) { ServiceReview() }
            }
            FeatureRow(103, "Priority phone support", "phone") {
                FeaturePage("Priority phone support", context: context) { PhoneReview() }
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).lifeCaption().foregroundStyle(Palette.secondaryText)
            .padding(.top, 16).accessibilityAddTraits(.isHeader)
    }
}

// These views consume a snapshot. They never read the band, account or recording stores.
private struct MoreSnapshot {
    struct Interval: Identifiable {
        let start: Date
        let end: Date
        let contact: Bool?
        let charging: Bool?
        let live: Bool
        let retrieved: Bool
        var id: Date { start }
    }
    struct RidePoint: Identifiable {
        let minute: Int
        let watts: Int
        let rpm: Int
        var id: Int { minute }
    }
    struct Standing: Identifiable {
        let name: String
        let week: Int
        let month: Int
        var id: String { name }
    }
    struct WeighIn: Identifiable {
        let day: Date
        let kilograms: Double
        let bodyFatPercent: Double?
        var id: Date { day }
    }

    var intervals: [Interval] = []
    var battery: Int?
    var batteryRead: Date?
    var partnerRide: [RidePoint] = []
    var scaleHistory: [WeighIn] = []
    var recoverySession: DateInterval?
    var standings: [Standing] = []
    var milestones: [Int] = []
    var elapsed: TimeInterval?
    var workoutBPM: Int?
    var distance: Double?

    init(context: FeatureContext) {
        #if DEBUG && targetEnvironment(simulator)
        guard context.sample else { return }
        let anchor = Calendar.current.startOfDay(for: context.day)
        func time(_ minutes: Int) -> Date { anchor.addingTimeInterval(Double(minutes) * 60) }
        intervals = [
            Interval(start: time(480), end: time(495), contact: true, charging: false, live: true, retrieved: false),
            Interval(start: time(495), end: time(525), contact: true, charging: true, live: true, retrieved: false),
            Interval(start: time(525), end: time(540), contact: nil, charging: nil, live: false, retrieved: true),
            Interval(start: time(540), end: time(550), contact: nil, charging: nil, live: false, retrieved: !context.gaps),
            Interval(start: time(550), end: time(570), contact: !context.gaps, charging: false, live: true, retrieved: false)
        ]
        battery = 68
        batteryRead = time(560)
        partnerRide = [126, 140, 210, 194, 162, 188, 137].enumerated().map {
            RidePoint(minute: $0.offset * 5, watts: $0.element, rpm: 62 + $0.element / 8)
        }
        scaleHistory = [67.5, 67.3, 67.7, 67.6, 67.8].enumerated().map {
            let date = Calendar.current.date(byAdding: .day, value: $0.offset - 4, to: anchor) ?? anchor
            return WeighIn(day: date, kilograms: $0.element, bodyFatPercent: context.gaps ? nil : 22.1)
        }
        elapsed = 1080
        if context.gaps {
            partnerRide.removeAll { (10...20).contains($0.minute) }
            return
        }
        recoverySession = DateInterval(start: time(580), end: time(595))
        standings = [Standing(name: "Rider A", week: 4, month: 16),
                     Standing(name: "Rider B", week: 5, month: 13)]
        milestones = [10, 25, 50]
        workoutBPM = 136
        distance = 3.2
        #endif
    }
}

private struct BandTimeline: View {
    let snapshot: MoreSnapshot
    let context: FeatureContext
    @Environment(Receiver.self) private var receiver: Receiver?
    @State private var index = 0
    @State private var showLate = true

    var body: some View {
        if !context.sample, let receiver, !receiver.relaying {
            BandHistoryStatus(receiver: receiver)
            TimelineView(.periodic(from: .now, by: 60)) { clock in
                if Calendar.current.isDate(context.day, inSameDayAs: clock.date) {
                    BandBattery(source: receiver.batterySource, active: receiver.active, now: clock.date)
                        .precisionPanel()
                }
            }
        } else if context.sample {
            example
        }
    }

    @ViewBuilder private var example: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Battery", systemImage: "battery.75percent").font(.headline)
            PrecisionValue(value: snapshot.battery.map(String.init) ?? "—", unit: "%", size: 38)
            if let time = snapshot.batteryRead {
                Text("Last read at \(time.formatted(date: .omitted, time: .shortened))")
            } else {
                Text("Check Live for the latest battery reading. A rising percentage alone can’t confirm charging.")
            }
        }
        .precisionPanel()

        Toggle("Include later band records", isOn: $showLate)
        VStack(alignment: .leading, spacing: 12) {
            Label("Recording coverage", systemImage: "clock").font(.headline)
            if let first = snapshot.intervals.first, let last = snapshot.intervals.last,
               snapshot.intervals.indices.contains(index) {
                let selected = snapshot.intervals[index]
                Chart(snapshot.intervals) { item in
                    if item.live || showLate && item.retrieved {
                        BarMark(xStart: .value("From", item.start), xEnd: .value("To", item.end),
                                y: .value("Source", item.live ? "iPhone" : "Band"))
                            .foregroundStyle(item.live ? Palette.heart : Palette.activity)
                    }
                    if item.charging == true {
                        BarMark(xStart: .value("From", item.start), xEnd: .value("To", item.end),
                                y: .value("Source", "Charging")).foregroundStyle(Palette.action)
                    }
                    if item.id == selected.id {
                        RuleMark(x: .value("Selected", item.start)).foregroundStyle(Color.primary)
                    }
                }
                .chartXScale(domain: first.start...last.end).frame(height: 138)
                Stepper(value: $index, in: 0...(snapshot.intervals.count - 1)) {
                    Text("\(selected.start.formatted(date: .omitted, time: .shortened)) – \(selected.end.formatted(date: .omitted, time: .shortened))")
                        .monospacedDigit().font(.headline)
                }
                LabeledContent("Contact", value: selected.contact.map { $0 ? "Detected" : "Check fit" } ?? "Unknown")
                LabeledContent("Charging", value: selected.charging.map { $0 ? "Yes" : "No" } ?? "Unknown")
                LabeledContent("Live on iPhone", value: selected.live ? "Received" : "Gap")
                LabeledContent("History", value: selected.live ? "Live only" : selected.retrieved && showLate ? "Retrieved later" : "Unresolved")
            } else {
                LabeledContent("Contact", value: "Unknown")
                LabeledContent("Charging", value: "Unknown")
                LabeledContent("Last band sync", value: "Unknown")
                Text(showLate ? "Froop hasn’t recovered the missing readings from your band." :
                        "See when your iPhone recorded readings in More → Band data.")
            }
        }
        .precisionPanel()
        Text("If your phone loses connection, the gap stays visible until Froop can recover those readings from your band.")
            .font(.footnote).foregroundStyle(Palette.secondaryText)
    }
}

private struct FirmwareChecklist: View {
    let context: FeatureContext
    @Environment(Receiver.self) private var receiver: Receiver?
    @State private var checked: Set<String> = []
    private let checks = ["I checked the version in Live", "Data has finished syncing", "The MG has at least 20% charge", "I can pause recording safely"]
    var body: some View {
        if !context.sample, let receiver, receiver.active, !receiver.relaying {
            LabeledContent("Connected MG firmware", value: receiver.firmwarePending ? "Reading…" : receiver.firmware ?? "Unavailable")
        }
        SelectionList(title: "Before opening WHOOP", choices: checks, selection: $checked)
        Label(checked.count == checks.count ? "Check eligibility in WHOOP" : "Review the remaining checks",
              systemImage: checked.count == checks.count ? "checkmark.circle" : "checklist").font(.headline)
        Text("Use Device Settings → Advanced Settings → Firmware Check in the official app. Confirm the new version after reconnecting. A disconnect alone doesn’t confirm installation.")
        Text("Find the official guide under More → Live → Pairing and updates. This checklist never changes your MG.")
            .font(.footnote).foregroundStyle(Palette.secondaryText)
    }
}

private struct PreviewPicker: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        if size >= .xxLarge {
            content.pickerStyle(.menu).frame(minHeight: 44)
        } else {
            content.pickerStyle(.segmented)
        }
    }
}

private struct SelectionList: View {
    let title: String
    let choices: [String]
    @Binding var selection: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            ForEach(choices, id: \.self) { item in
                Button {
                    if !selection.insert(item).inserted { selection.remove(item) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selection.contains(item) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selection.contains(item) ? Palette.action : Palette.secondaryText)
                        Text(item).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection.contains(item) ? .isSelected : [])
            }
        }
        .precisionPanel()
    }
}

private struct ProfileUnits: View {
    @State private var device = ""
    @State private var metric = true
    @State private var height = ""
    @State private var weight = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Device nickname").font(.headline)
            TextField("My MG", text: $device)
            Picker("Display units", selection: $metric) {
                Text("Metric").tag(true)
                Text("US customary").tag(false)
            }
            .modifier(PreviewPicker())
            Text("Enter values in metric units to preview both formats.").font(.subheadline)
            TextField("Height in cm", text: $height).keyboardType(.decimalPad)
            TextField("Weight in kg", text: $weight).keyboardType(.decimalPad)
        }
        .textFieldStyle(.roundedBorder).precisionPanel()
        VStack(alignment: .leading, spacing: 12) {
            Label(device.isEmpty ? "My MG" : device, systemImage: "sensor.tag.radiowaves.forward").font(.headline)
            LabeledContent("Height", value: format(height, factor: metric ? 1 : 1 / 2.54, unit: metric ? "cm" : "in"))
            LabeledContent("Weight", value: format(weight, factor: metric ? 1 : 1 / 0.45359237, unit: metric ? "kg" : "lb"))
            LabeledContent("Distance", value: metric ? "Kilometers" : "Miles")
            LabeledContent("Temperature", value: "Fahrenheit")
        }
        .precisionPanel()
    }

    private func format(_ input: String, factor: Double, unit: String) -> String {
        if input.isEmpty { return "—" }
        guard let number = try? Double(input, format: .number, lenient: false), number > 0,
              (number * factor).isFinite else { return "Enter a positive number" }
        return (number * factor).formatted(.number.precision(.fractionLength(0...1))) + " " + unit
    }
}

private struct MembershipReview: View {
    @State private var plan = "LIFE"
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Account status", systemImage: "person.crop.circle").font(.headline)
            LabeledContent("Membership", value: "Unknown")
            LabeledContent("Activation", value: "Unknown")
            LabeledContent("Renewal", value: "Unavailable")
            Text("Connecting your MG doesn’t identify your plan. Check the account in WHOOP.")
                .font(.subheadline).foregroundStyle(Palette.secondaryText)
        }
        .precisionPanel()
        Picker("Plan to review", selection: $plan) {
            ForEach(["One", "Peak", "LIFE"], id: \.self) { Text($0) }
        }
        .modifier(PreviewPicker())
        Text(plan == "LIFE" ? "Check eligibility for MG features and phone support in your region." :
                plan == "Peak" ? "Check which health insights your Peak account includes." :
                "Check which core activity, sleep and recovery features your One account includes.")
    }
}

private struct FamilySeats: View {
    @State private var seats = 2
    @State private var admin = true
    @State private var invites = 0

    var body: some View {
        Picker("Role", selection: $admin) {
            Text("Administrator").tag(true)
            Text("Member").tag(false)
        }
        .modifier(PreviewPicker())
        VStack(alignment: .leading, spacing: 14) {
            Stepper("Plan for \(seats) people", value: $seats, in: 2...6)
                .disabled(!admin)
                .onChange(of: seats) { _, value in invites = min(invites, value - 1) }
            HStack {
                ForEach(0..<seats, id: \.self) { index in
                    Image(systemName: index == 0 ? "person.crop.circle.fill" :
                             index <= invites ? "envelope.circle" : "circle.dashed")
                        .font(.title2).foregroundStyle(index == 0 ? Palette.action : Palette.secondaryText)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            if admin {
                Stepper("Invitations to draft · \(invites)", value: $invites, in: 0...(seats - 1))
                LabeledContent("Seats left", value: "\(seats - invites - 1)")
            } else {
                Label("The administrator manages billing and invitations.", systemImage: "creditcard")
            }
        }
        .precisionPanel()
        Label("Each member keeps a separate health account. Shared billing gives no access to anyone’s readings.", systemImage: "lock")
    }
}

private struct LifetimeProgress: View {
    let snapshot: MoreSnapshot
    @State private var latestFirst = true

    var body: some View {
        Label("Lifetime recoveries", systemImage: "medal").font(.headline)
        PrecisionValue(value: snapshot.milestones.last.map(String.init) ?? "—", unit: "qualifying days", size: 50)
        Text("Levels depend on qualifying recoveries across your account history. Recording streaks count something different.")
        DisclosureGroup("Milestone history") {
            if snapshot.milestones.isEmpty {
                Text("No account history is linked. Your current level is unknown.").padding(.top, 8)
            } else {
                Toggle("Newest first", isOn: $latestFirst)
                ForEach(latestFirst ? Array(snapshot.milestones.reversed()) : snapshot.milestones, id: \.self) { count in
                    Label("\(count) recoveries", systemImage: "flag").frame(minHeight: 44)
                }
            }
        }
        .precisionPanel()
    }
}

private struct DataRequest: View {
    @State private var local = true
    @State private var scopes: Set<String> = []
    @State private var confirm = false
    @State private var removal: String?

    var body: some View {
        Picker("Data owner", selection: $local) {
            Text("This iPhone").tag(true)
            Text("WHOOP account").tag(false)
        }
        .modifier(PreviewPicker())
        .onChange(of: local) { _, _ in scopes = []; removal = nil }
        SelectionList(title: "Include in request", choices: ["Recordings", "Activities", "Journal", "Profile"], selection: $scopes)
            .onChange(of: scopes) { _, _ in removal = nil }
        Text(local ? "Review saved data in Band data, Activity or Journal. Removing a local copy won’t change a partner’s copy." :
                "Only WHOOP can fulfill a request about your WHOOP account. Froop can’t submit one for you.")
        if !scopes.isEmpty {
            Text("Access request").font(.headline)
            Text(summary).precisionPanel()
            Button("Review deletion request", role: .destructive) { confirm = true }
                .frame(minHeight: 44)
                .confirmationDialog("Include these categories in a deletion draft?", isPresented: $confirm, titleVisibility: .visible) {
                    Button("Prepare deletion draft", role: .destructive) { removal = summary }
                } message: { Text(summary) }
            if let removal {
                Label("Draft only. Nothing was deleted or submitted.", systemImage: "doc")
                Text(removal)
                Button("Discard draft") { self.removal = nil }.frame(minHeight: 44)
            }
        }
    }

    private var summary: String {
        (local ? "This iPhone • " : "WHOOP account • ") + scopes.sorted().joined(separator: ", ")
    }
}

private struct CoachMemory: View {
    @State private var enabled = false
    @State private var input = ""
    @State private var note: String?

    var body: some View {
        Toggle("Allow context in this preview", isOn: $enabled)
        if let note {
            VStack(alignment: .leading, spacing: 12) {
                Label(enabled ? "Context in use" : "Context paused", systemImage: enabled ? "bubble.left" : "pause.circle").font(.headline)
                Text(note)
                Button("Edit note") { input = note }.disabled(!enabled).frame(minHeight: 44)
                Button("Forget note", role: .destructive) {
                    self.note = nil
                    input = ""
                }
                .frame(minHeight: 44)
            }
            .precisionPanel()
        }
        if enabled {
            TextField("A goal or coaching preference", text: $input, axis: .vertical).textFieldStyle(.roundedBorder)
            Button(note == nil ? "Add to preview" : "Replace note") {
                note = input.trimmingCharacters(in: .whitespacesAndNewlines)
                input = ""
            }
            .frame(minHeight: 44)
            .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } else {
            Text("No notes will be used while memory is paused.")
        }
        Text("Notes disappear when you leave this preview. They aren’t sent to a coaching service.")
            .font(.footnote).foregroundStyle(Palette.secondaryText)
    }
}

private struct ArchiveReview: View {
    let day: Date
    @State private var export = true
    @State private var days = 7
    @State private var fields: Set<String> = []
    @State private var header = ""
    private let options = ["activity", "sleep", "journal", "recovery"]

    var body: some View {
        Picker("Mode", selection: $export) {
            Text("Export").tag(true)
            Text("Import").tag(false)
        }
        .modifier(PreviewPicker())
        if export {
            Stepper("\(days) days ending on the selected date", value: $days, in: 1...365)
            Text(rangeEnding(day, days: days)).font(.subheadline)
            SelectionList(title: "Summary columns", choices: options, selection: $fields)
            Text("CSV header").font(.headline)
            Text((["date", "source"] + fields.sorted()).joined(separator: ",")).font(.body.monospaced()).precisionPanel()
            Text("Date and source are required. No file is created here.")
        } else {
            Text("Check a proposed Froop header").font(.headline)
            Text("Enter column names only. Never paste readings or account details.")
            TextField("date,source,activity", text: $header, axis: .vertical).textFieldStyle(.roundedBorder)
            Text(check).precisionPanel()
            Text("A future import must validate every row and keep the archive separate from MG measurements.")
        }
    }

    private var check: String {
        if header.isEmpty { return "Waiting for column names." }
        let columns = header.lowercased().components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let unique = Set(columns)
        if unique.count != columns.count { return "Duplicate column name. Keep only one of each." }
        if !unique.isSuperset(of: ["date", "source"]) { return "Include both date and source." }
        if !unique.isSubset(of: options + ["date", "source"]) { return "Unknown column. Check the export preview." }
        if unique.count < 3 { return "Add at least one summary column." }
        return "Header matches the preview. No rows were checked or imported."
    }
}

private func rangeEnding(_ day: Date, days: Int) -> String {
    let start = Calendar.current.date(byAdding: .day, value: 1 - days, to: day) ?? day
    return start.formatted(date: .abbreviated, time: .omitted) + " – " + day.formatted(date: .abbreviated, time: .omitted)
}

private struct WebComparison: View {
    let day: Date
    @State private var days = 7
    @State private var metrics: Set<String> = []

    var body: some View {
        Picker("Comparison window", selection: $days) {
            Text("7 days").tag(7)
            Text("30 days").tag(30)
            Text("90 days").tag(90)
        }
        .modifier(PreviewPicker())
        Text(rangeEnding(day, days: days)).font(.headline)
        SelectionList(title: "Compare on the web", choices: ["Sleep", "Strain", "Recovery", "Resting heart rate"], selection: $metrics)
        Label(metrics.count < 2 ? "Choose at least two measures." : "Comparison ready to review on a connected dashboard.",
              systemImage: "rectangle.split.2x1")
        Text("Froop has no authenticated web dashboard. No history is uploaded.").foregroundStyle(Palette.secondaryText)
    }
}

private struct AccessReview: View {
    @State private var health = true

    var body: some View {
        Picker("App", selection: $health) {
            Text("Apple Health").tag(true)
            Text("Strava").tag(false)
        }
        .modifier(PreviewPicker())
        VStack(alignment: .leading, spacing: 12) {
            Label(health ? "Froop to Apple Health" : "Froop to Strava", systemImage: "arrow.up.right").font(.headline)
            Text(health ? "Choose a heart rate session in Band data or an uninterrupted workout in Activity. Each write needs your confirmation." :
                    "Direct sharing sends workout type and times. A separate FIT file can include heart rate. Routes stay on your phone.")
            Divider()
            Text(health ? "Review Froop write access in Health. Froop never reads Apple Health." :
                    "Check More → Apps to review the activity write permission or revoke a configured connection.")
                .font(.subheadline).foregroundStyle(Palette.secondaryText)
        }
        .precisionPanel()
    }
}

private enum Partner: Int, CaseIterable, Identifiable {
    case naturalCycles = 63, peloton = 82, zwift = 83, form = 84, trainingPeaks = 96
    case withings = 97, clue = 98, hyperice = 100, cronometer = 101, pliability = 106
    var id: Int { rawValue }

    var name: String {
        switch self {
        case .naturalCycles: "Natural Cycles"
        case .peloton: "Peloton"
        case .zwift: "Zwift"
        case .form: "FORM"
        case .trainingPeaks: "TrainingPeaks"
        case .withings: "Withings"
        case .clue: "Clue Plus"
        case .hyperice: "Hyperice"
        case .cronometer: "Cronometer"
        case .pliability: "Pliability"
        }
    }

    var icon: String {
        switch self {
        case .naturalCycles, .clue: "thermometer.medium"
        case .peloton, .zwift: "bicycle"
        case .form: "figure.pool.swim"
        case .trainingPeaks: "mountain.2"
        case .withings: "scalemass"
        case .hyperice: "waveform"
        case .cronometer: "fork.knife"
        case .pliability: "figure.cooldown"
        }
    }

    var incoming: [String] {
        switch self {
        case .peloton: ["Class details", "Power", "Cadence"]
        case .zwift: ["Run or ride", "Power", "Cadence"]
        case .withings: ["Weight", "Body composition"]
        case .hyperice: ["Recovery session via Apple Health"]
        default: []
        }
    }

    var outgoing: [String] {
        switch self {
        case .naturalCycles: ["Overnight skin temperature"]
        case .peloton: ["Workout summary"]
        case .zwift: ["Sleep", "Strain", "Recovery"]
        case .form, .pliability: ["Recovery"]
        case .trainingPeaks: ["Sleep", "Recovery"]
        case .withings: []
        case .clue: ["Sleep", "Overnight skin temperature"]
        case .hyperice: ["Activity via Apple Health"]
        case .cronometer: ["Activity", "Sleep", "Recovery"]
        }
    }

    var direction: String {
        if incoming.isEmpty { return "From Froop" }
        if outgoing.isEmpty { return "To Froop" }
        return "Separate read and share permissions"
    }
}

private struct PartnerReview: View {
    let partner: Partner
    let snapshot: MoreSnapshot
    @State private var read: Set<String> = []
    @State private var send: Set<String> = []
    @State private var showGrant = false
    @State private var metric = true
    @State private var match = false

    var body: some View {
        Label("No connection in this preview", systemImage: "link.badge.plus").font(.headline)
        if !partner.incoming.isEmpty {
            SelectionList(title: "Receive from \(partner.name)", choices: partner.incoming, selection: $read)
        }
        if !partner.outgoing.isEmpty {
            SelectionList(title: "Share with \(partner.name)", choices: partner.outgoing, selection: $send)
        }
        switch partner {
        case .peloton, .zwift:
            RideReview(points: snapshot.partnerRide, peloton: partner == .peloton)
        case .withings:
            Picker("Scale units", selection: $metric) {
                Text("Kilograms").tag(true)
                Text("Pounds").tag(false)
            }
            .modifier(PreviewPicker())
            VStack(alignment: .leading, spacing: 12) {
                Label("Withings scale", systemImage: "scalemass").font(.headline)
                if let last = snapshot.scaleHistory.last {
                    let factor = metric ? 1.0 : 1 / 0.45359237
                    PrecisionValue(value: (last.kilograms * factor).formatted(.number.precision(.fractionLength(1))),
                                   unit: metric ? "kg" : "lb", size: 38)
                    Text(last.day, format: .dateTime.month().day()).font(.caption)
                    Chart(snapshot.scaleHistory) { point in
                        PointMark(x: .value("Day", point.day), y: .value(metric ? "kg" : "lb", point.kilograms * factor))
                            .foregroundStyle(Palette.activity)
                    }
                    .chartYScale(domain: .automatic(includesZero: false)).frame(height: 110)
                    LabeledContent("Body fat", value: last.bodyFatPercent.map { $0.formatted() + "%" } ?? "Unavailable")
                } else {
                    Text("No weigh-ins to compare. Each entry needs a date, time and unit of weight.")
                }
            }
            .precisionPanel()
        case .naturalCycles, .clue:
            Label("Temperature withheld", systemImage: "thermometer.medium").font(.headline)
            Text("You don’t have an overnight skin temperature reading yet. You can remove any field above before reviewing access.")
        case .form, .pliability:
            LabeledContent("Destination", value: partner == .form ? "Swim plan" : "Mobility session")
            Text("No Recovery score today. Keep the original intensity until \(partner.name) confirms a change.")
        case .hyperice:
            if let session = snapshot.recoverySession {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Hyperice via Apple Health", systemImage: "waveform").font(.headline)
                    LabeledContent("Session", value: session.start.formatted(date: .omitted, time: .shortened))
                    LabeledContent("Duration", value: Duration.seconds(Int(session.duration)).formatted(.units(allowed: [.minutes])))
                }
                .precisionPanel()
            } else {
                Text("No recovery sessions available from Apple Health.")
            }
            Toggle("Match by session time", isOn: $match)
            Text(match ? "An overlap needs review. Exclude activities originally written by Froop to avoid sending them back." :
                    "Keep sessions separate. No Apple Health read access is active in Froop.")
        case .trainingPeaks, .cronometer:
            LabeledContent("Destination", value: partner == .cronometer ? "Daily diary" : "Training calendar")
            Text("Review the selected day only. Missing summaries stay pending, even if an older day is available.")
        }
        DisclosureGroup("Review access", isExpanded: $showGrant) {
            VStack(alignment: .leading, spacing: 12) {
                if read.isEmpty && send.isEmpty {
                    Text("No fields selected.")
                } else {
                    if !read.isEmpty { Text("Receive " + read.sorted().joined(separator: ", ")) }
                    if !send.isEmpty { Text("Share " + send.sorted().joined(separator: ", ")) }
                    Button("Clear all selections") { read = []; send = [] }.frame(minHeight: 44)
                }
                Text("No grant or transfer has been made. Partner authorization is required.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
        }
        .precisionPanel()
    }
}

private struct RideReview: View {
    let points: [MoreSnapshot.RidePoint]
    let peloton: Bool
    @State private var power = true
    @State private var separate = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(peloton ? "Peloton class" : "Zwift ride").font(.headline)
            if let last = points.last { LabeledContent("Duration", value: "\(last.minute) min") }
            Picker("Ride measure", selection: $power) {
                Text("Power · W").tag(true)
                Text("Cadence · rpm").tag(false)
            }
            .modifier(PreviewPicker())
            if points.isEmpty {
                Text("No linked \(power ? "power" : "cadence") samples. Your MG workout stays unchanged.")
            } else {
                Chart(points) { point in
                    BarMark(x: .value("Minutes", point.minute),
                            y: .value(power ? "Watts" : "RPM", power ? point.watts : point.rpm))
                        .foregroundStyle(Palette.activity)
                }
                .frame(height: 128)
                Text("Minutes from start").font(.caption).foregroundStyle(Palette.secondaryText)
            }
            Toggle("Keep activities separate", isOn: $separate)
            if !separate {
                Text("Confirm matching start times and durations before associating records. Conflicts keep the original workout.")
            }
            if !peloton { Text("Without a recovery summary, keep the original training plan.") }
        }
        .precisionPanel()
    }
}

private let sharedStats = ["Activities", "Sleep", "Recovery", "Strain"]

private struct PeopleReview: View {
    @State private var alias = ""
    @State private var accept = false
    @State private var fields: Set<String> = []

    var body: some View {
        TextField("Person’s nickname", text: $alias).textFieldStyle(.roundedBorder)
        Picker("Request preview", selection: $accept) {
            Text("Decline").tag(false)
            Text("Allow").tag(true)
        }
        .modifier(PreviewPicker())
        if accept {
            SelectionList(title: "Visible to this person", choices: sharedStats, selection: $fields)
        }
        VStack(alignment: .leading, spacing: 10) {
            Label(alias.isEmpty ? "No person selected" : alias, systemImage: "person.circle").font(.headline)
            Text(alias.isEmpty || !accept || fields.isEmpty ? "No stats visible" : fields.sorted().joined(separator: ", "))
            Text("No request was sent or accepted. Sharing requires a confirmed identity and permissions.")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
        }
        .precisionPanel()
        .onChange(of: alias) { _, _ in fields = []; accept = false }
    }
}

private struct VisibilityReview: View {
    @State private var fields: Set<String> = []
    @State private var stealth = false
    @State private var hours = 24
    @State private var followers = false

    var body: some View {
        Toggle("Allow approved followers", isOn: $followers)
        SelectionList(title: "Everyday Stats", choices: sharedStats, selection: $fields)
        Toggle("Stealth Mode", isOn: $stealth)
        if stealth { Stepper("Hide for \(hours) hours", value: $hours, in: 1...72) }
        VStack(alignment: .leading, spacing: 10) {
            Label("Follower preview", systemImage: "eye").font(.headline)
            Text(stealth || !followers || fields.isEmpty ? "Hidden" : fields.sorted().joined(separator: ", "))
            if stealth { Text("After \(hours) hours, return to the selected audience.") }
            Text("Team and profile visibility can differ. Froop keeps sharing off without confirmed permissions.")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
        }
        .precisionPanel()
    }
}

private struct TeamReview: View {
    let snapshot: MoreSnapshot
    @State private var team = "Training group"
    @State private var week = true
    @State private var workouts = true
    @State private var privateRank = true

    var body: some View {
        Picker("Team preview", selection: $team) {
            ForEach(["Training group", "Friends"], id: \.self) { Text($0) }
        }
        Picker("Metric", selection: $workouts) {
            Text("Workouts").tag(true)
            Text("Recovery").tag(false)
        }
        .modifier(PreviewPicker())
        Picker("Period", selection: $week) {
            Text("Week").tag(true)
            Text("Month").tag(false)
        }
        .modifier(PreviewPicker())
        VStack(alignment: .leading, spacing: 12) {
            Label(team, systemImage: "person.3").font(.headline)
            if !workouts || snapshot.standings.isEmpty || team == "Friends" {
                Text("No current shared results. Rankings require team membership and comparable data for this period.")
            } else {
                let ranking = snapshot.standings.sorted { score($0) > score($1) }
                ForEach(Array(ranking.enumerated()), id: \.element.id) { index, entry in
                    LabeledContent("\(index + 1). \(entry.name)", value: "\(score(entry)) workouts")
                }
            }
            Toggle("Hide my results", isOn: $privateRank)
            Text(privateRank ? "Your row is hidden." : "Sharing would require a team grant.").font(.footnote)
        }
        .precisionPanel()
    }

    private func score(_ row: MoreSnapshot.Standing) -> Int { week ? row.week : row.month }
}

private struct WidgetPreview: View {
    let snapshot: MoreSnapshot
    @State private var locked = false
    @State private var content = "Battery"
    @State private var redact = true

    var body: some View {
        Picker("Placement", selection: $locked) {
            Text("Home Screen").tag(false)
            Text("Lock Screen").tag(true)
        }
        .modifier(PreviewPicker())
        Picker("Show", selection: $content) {
            ForEach(["Battery", "Charging", "Sleep", "Recovery", "Strain", "HRV", "Calories"], id: \.self) { Text($0) }
        }
        .pickerStyle(.menu)
        Toggle("Hide readings", isOn: $redact)
        VStack(alignment: .leading, spacing: 12) {
            Label(content, systemImage: redact ? "lock.fill" : "waveform.path.ecg").font(.headline)
            if redact {
                Text("Unlock to view").foregroundStyle(Palette.secondaryText)
            } else {
                if content == "Battery" {
                    PrecisionValue(value: snapshot.battery.map(String.init) ?? "—", unit: "%", size: locked ? 24 : 38)
                } else if content == "Charging", let charging = snapshot.intervals.last?.charging {
                    Text(charging ? "Charging" : "Not charging").font(.headline)
                } else {
                    Text("No reading yet")
                }
                if content == "Battery", let time = snapshot.batteryRead {
                    Text("As of \(time.formatted(date: .abbreviated, time: .shortened))").font(.caption)
                }
            }
            if !locked { Label("Froop", systemImage: "heart").font(.caption.bold()).foregroundStyle(Palette.action) }
        }
        .precisionPanel().frame(maxWidth: locked ? 194 : .infinity, alignment: .leading)
        LabeledContent("Opens", value: ["Battery", "Charging"].contains(content) ? "Band data" : "Selected day")
        Text("This in-app layout can’t be installed as a widget yet.").font(.footnote).foregroundStyle(Palette.secondaryText)
    }
}

private struct WorkoutSurface: View {
    let snapshot: MoreSnapshot
    @State private var compact = false
    @State private var paused = false
    @State private var pulse = false
    @State private var gps = false

    var body: some View {
        Picker("Layout", selection: $compact) {
            Text("Lock Screen").tag(false)
            Text("Dynamic Island").tag(true)
        }
        .modifier(PreviewPicker())
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: paused ? "pause.fill" : "figure.run").foregroundStyle(Palette.action)
                Text(paused ? "Paused" : "Workout").font(.headline)
                Spacer()
                Text(snapshot.elapsed.map { Duration.seconds(Int($0)).formatted(.time(pattern: .minuteSecond)) } ?? "—:—")
                    .font(.title3.bold().monospacedDigit())
            }
            if pulse {
                Label(snapshot.workoutBPM.map { "\($0) bpm" } ?? "No live pulse", systemImage: "heart.fill")
                    .foregroundStyle(Palette.heart)
            }
            if gps && !compact {
                if let distance = snapshot.distance, distance > 0, let elapsed = snapshot.elapsed {
                    LabeledContent("Distance", value: "\(distance.formatted()) km")
                    LabeledContent("Pace", value: Duration.seconds(Int(elapsed / distance)).formatted(.time(pattern: .minuteSecond)) + " /km")
                } else {
                    Text("Distance and pace need a phone route.")
                }
            }
        }
        .precisionPanel()
        Toggle("Preview paused state", isOn: $paused)
        Toggle("Include heart rate", isOn: $pulse)
        Toggle("Include distance and pace", isOn: $gps).disabled(compact)
        Text("This layout would open the workout timer. It doesn’t start a workout, request location or launch a Live Activity.")
            .font(.footnote).foregroundStyle(Palette.secondaryText)
    }
}

private struct NotificationPreview: View {
    @State private var summary = false
    @State private var disconnect = false
    @State private var redact = true
    @State private var time = Date.now

    var body: some View {
        Toggle("Daily summary", isOn: $summary)
        if summary { DatePicker("Delivery time", selection: $time, displayedComponents: .hourAndMinute) }
        Toggle("MG disconnected", isOn: $disconnect)
        Toggle("Hide details when locked", isOn: $redact)
        if summary {
            alert("Daily summary", when: time.formatted(date: .omitted, time: .shortened), detail: "Open Today to review your day.")
        }
        if disconnect {
            alert("MG disconnected", when: "On signal loss", detail: "Open Live to check your connection.")
        }
        Text("No alerts are scheduled. A daily summary needs fresh data. Disconnect alerts should appear once per interruption.")
            .font(.footnote).foregroundStyle(Palette.secondaryText)
    }

    private func alert(_ title: String, when: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(redact ? "Froop" : title, systemImage: "bell").font(.headline)
            Text(when).font(.caption).foregroundStyle(Palette.secondaryText)
            Text(redact ? "Unlock to view" : detail)
        }
        .precisionPanel()
    }
}

private struct ServiceReview: View {
    @State private var area = "Help"
    @State private var topic = "Device setup"
    @State private var consent: Set<String> = []
    @State private var order = false

    var body: some View {
        Picker("Service", selection: $area) {
            ForEach(["Help", "Research", "Orders"], id: \.self) { Text($0) }
        }
        .modifier(PreviewPicker())
        switch area {
        case "Research":
            SelectionList(title: "Before considering a study", choices: ["Review eligibility", "Check data use and retention", "Find withdrawal instructions"], selection: $consent)
            Text("This checklist gives no consent. Enrollment needs a specific study and its consent form.")
        case "Orders":
            Toggle("I already placed an order", isOn: $order)
            Text(order ? "Check the original order confirmation before requesting a replacement or return." :
                    "Check band compatibility, delivery region and final price with the seller before purchasing.")
        default:
            Picker("Topic", selection: $topic) {
                ForEach(["Device setup", "Account", "Firmware"], id: \.self) { Text($0) }
            }
            Text(topic == "Account" ? "Check your signed-in account in WHOOP before contacting support." :
                    topic == "Firmware" ? "Find official release notes and the update guide under More → Live → Pairing and updates." :
                    "Open More → Live and check Heart Rate Broadcast before starting a scan.")
        }
        Label("No open service connection. Nothing is submitted here.", systemImage: "lock").font(.footnote)
    }
}

private struct PhoneReview: View {
    @State private var region = ""
    @State private var request = "Band"
    var body: some View {
        Label("Priority eligibility unknown", systemImage: "phone.badge.checkmark").font(.headline)
        TextField("Service country or region", text: $region).textFieldStyle(.roundedBorder)
        Picker("Reason", selection: $request) {
            ForEach(["Band", "Account", "Order"], id: \.self) { Text($0) }
        }
        .modifier(PreviewPicker())
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Region", value: region.isEmpty ? "Choose a region" : region)
            Text(request == "Band" ? "Have your installed firmware version available." :
                    request == "Order" ? "Locate the order confirmation." : "Confirm which account needs help.")
            Text("Check support in the official WHOOP app for a verified contact in your region. No phone number is available here.")
        }
        .precisionPanel()
    }
}
