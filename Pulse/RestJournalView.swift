import SwiftUI

struct RestJournalView: View {
    let receiver: Receiver
    let night: DateInterval
    let openBand: () -> Void
    private let log = RunLog()
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var entries: [RestWindow] = []
    @State private var draft: RestWindow?
    @State private var selected: UUID?
    @State private var failed = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if failed {
                    ContentUnavailableView("Log unavailable", systemImage: "lock",
                                           description: Text("Unlock this iPhone and reopen Sleep."))
                } else {
                    Text("Log when you fell asleep and minutes awake for a diary estimate. Review MG heart rate separately.")
                        .foregroundStyle(.secondary)
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                    layout {
                        add("Log bedtime", kind: .main)
                        add("Log nap", kind: .nap)
                    }
                    if let schedule = RestSchedule(entries) { comparison(schedule) }
                    if entries.isEmpty {
                        ContentUnavailableView("No times logged", systemImage: "bed.double",
                            description: Text("Choose a past window with MG readings to start your log."))
                    } else {
                        Text("Your log").font(.title2.bold())
                        ForEach(entries) { entry in
                            Button { selected = entry.id } label: {
                                row(entry)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Palette.night)
        .navigationTitle("Bedtimes & naps")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            do { entries = try log.restWindows(); failed = false }
            catch { entries = []; failed = true }
        }
        .sheet(item: $draft) { item in
            RestEditor(receiver: receiver, log: log, original: nil, seed: item) {
                entries = $0
            }
        }
        .navigationDestination(item: $selected) { id in
            if let entry = entries.first(where: { $0.id == id }) {
                RestDetail(receiver: receiver, entry: entry, openBand: openBand) { revised in
                    entries = revised
                    if !revised.contains(where: { $0.id == id }) { selected = nil }
                }
            }
        }
    }

    private func add(_ title: String, kind: RestWindow.Kind) -> some View {
        Button {
            draft = kind == .main
                ? RestWindow(kind: kind, start: night.start, onset: nil, end: night.end, zoneID: TimeZone.current.identifier)
                : RestWindow.napEnding(on: night.end)
        } label: {
            Label(title, systemImage: kind == .main ? "moon.fill" : "sun.max.fill")
                .font(.headline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, 4)
                .foregroundStyle(kind == .main ? Palette.night : Palette.sleep)
                .background(kind == .main ? Palette.sleep : Palette.upper, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func row(_ entry: RestWindow) -> some View {
        HStack(spacing: 14) {
            Image(systemName: entry.kind == .main ? "moon.fill" : "sun.max.fill")
                .foregroundStyle(Palette.sleep).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.kind == .main ? "Main rest" : "Nap").font(.headline)
                Text("\(entry.start.workoutTime()) – \(entry.end.workoutTime())")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("\(NightWindow.duration(entry.interval.duration)) in bed")
                    .monospacedDigit().foregroundStyle(Palette.sleep)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .padding(16)
        .background(Palette.forest, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }

    private func comparison(_ schedule: RestSchedule) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Schedule changes", systemImage: "clock").font(.headline).foregroundStyle(Palette.sleep)
            LabeledContent("Bedtime", value: "\(schedule.bedMinutes) min")
            LabeledContent("Rise time", value: "\(schedule.riseMinutes) min")
            Text("Average change across \(schedule.pairs) \(schedule.pairs == 1 ? "pair" : "pairs") of consecutive wake dates. Uses local times in the week ending on your latest entry for main rest.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Palette.forest, in: RoundedRectangle(cornerRadius: 18))
    }
}

struct RestDetail: View {
    let receiver: Receiver
    let entry: RestWindow
    let openBand: () -> Void
    let changed: ([RestWindow]) -> Void
    @State private var edit: RestWindow?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(entry.kind == .main ? "Main rest" : "Nap").font(.title.bold())
                let sameDay = Calendar.current.isDate(entry.start, inSameDayAs: entry.end)
                Text("\(entry.start.workoutTime()) – \(entry.end.workoutTime(showDate: !sameDay))")
                    .font(.subheadline).foregroundStyle(Palette.secondaryText)
                LabeledContent("Time in bed", value: NightWindow.duration(entry.interval.duration))
                if let latency = entry.latency {
                    LabeledContent("Estimated time to fall asleep", value: NightWindow.duration(latency))
                }
                if let minutes = entry.awakeMinutes {
                    LabeledContent("Awake after falling asleep", value: "\(minutes) min")
                    SleepDiaryEstimate(entry: entry)
                        .padding(16)
                        .background(Palette.forest, in: RoundedRectangle(cornerRadius: 18))
                }
                Text("Your times appear in \(TimeZone.current.identifier.replacingOccurrences(of: "_", with: " ")). Heart rate comes from your MG.")
                    .font(.footnote).foregroundStyle(.secondary)
                DailyHeartRate(database: receiver.recorder.database, day: entry.interval, refresh: nil,
                               overnight: true, showEmpty: true, open: openBand)
                    .id(entry.interval)
            }
            .padding(16)
        }
        .background(Palette.night)
        .navigationTitle("Rest details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Edit") { edit = entry } }
        .sheet(item: $edit) { item in
            RestEditor(receiver: receiver, log: RunLog(), original: item, seed: item, changed: changed)
        }
    }
}

struct SleepDiaryEstimate: View {
    let entry: RestWindow

    var body: some View {
        if let sleep = entry.estimatedSleep, let efficiency = entry.estimatedEfficiency {
            VStack(alignment: .leading, spacing: 8) {
                Label("Sleep diary estimate", systemImage: "book.closed")
                    .font(.headline).foregroundStyle(Palette.sleep)
                LabeledContent("Time asleep", value: NightWindow.duration(sleep))
                LabeledContent("Sleep efficiency", value: efficiency.formatted(.percent.precision(.fractionLength(0...1))))
                Text("Efficiency is the share of time in bed you spent asleep, based on your entries.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .accessibilityElement(children: .combine)
        }
    }
}

struct DiaryBreakdown: View {
    let entry: RestWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            LifeHeader(title: "Sleep diary", close: { dismiss() })
                .padding(.top, 14)
            ScrollView {
                if let asleep = entry.estimatedSleep, let latency = entry.latency,
                   let awake = entry.awakeMinutes, let efficiency = entry.estimatedEfficiency {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(entry.end, format: .dateTime.weekday(.wide).month().day())
                            .environment(\.timeZone, TimeZone(identifier: entry.zoneID) ?? .current)
                            .font(.subheadline).foregroundStyle(Palette.secondaryText)
                        PrecisionValue(value: efficiency.formatted(.percent.precision(.fractionLength(0...1))),
                                       unit: "efficiency", size: 38)
                        ProgressView(value: efficiency).tint(Palette.sleep).accessibilityHidden(true)
                        VStack(spacing: 12) {
                            LabeledContent("Time in bed", value: NightWindow.displayTime(entry.interval.duration))
                            LabeledContent("Falling asleep", value: NightWindow.displayTime(latency))
                            LabeledContent("Awake after onset", value: NightWindow.displayTime(Double(awake) * 60))
                            Divider()
                            LabeledContent("Estimated time asleep", value: NightWindow.displayTime(asleep))
                                .fontWeight(.semibold).foregroundStyle(Palette.sleep)
                        }
                        .font(.subheadline.monospacedDigit())
                        .precisionPanel()
                        Text("Efficiency divides estimated time asleep by time in bed. Your diary supplies the times. Froop can’t tell how many times you woke up.")
                            .font(.footnote).foregroundStyle(Palette.secondaryText)
                    }
                    .padding(PrecisionLayout.margin)
                }
            }
        }
        .background(Palette.night)
        .privacySensitive()
    }
}
