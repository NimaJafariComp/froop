import Accessibility
import SwiftUI

struct StressCard: View {
    let receiver: Receiver
    let date: Date
    let active: Bool
    @State private var reading: String?
    let open: () -> Void
    private var sample: Bool { FeatureContext(day: .now).sample }

    private var caption: String {
        if sample { return "Explore the sample timeline and workouts." }
        return reading ?? "See how your pulse and beat timing changed."
    }

    var body: some View {
        let day = Calendar.current.dateInterval(of: .day, for: date)
        let visible = active && !sample && !receiver.relaying
        let refresh = Calendar.current.isDateInToday(date)
            ? Calendar.current.dateInterval(of: .minute, for: date)?.start : day?.start
        Button(action: open) {
            VStack(spacing: 14) {
                Divider()
                HStack(spacing: 14) {
                    Image(systemName: "gauge.with.dots.needle.33percent")
                        .font(.title2).foregroundStyle(Palette.stress)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Stress Monitor").font(.headline)
                        Text(caption)
                            .font(.subheadline).foregroundStyle(Palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Palette.secondaryText)
                }
                Divider()
            }
            .multilineTextAlignment(.leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Stress Monitor")
        .accessibilityValue(caption)
        .task(id: visible ? refresh : nil) {
            reading = nil
            guard visible, let day, let estimate = try? await StressTimeline.estimate(
                day: day, through: .now, database: receiver.recorder.database, workouts: []),
                !Task.isCancelled else { return }
            if let last = estimate.spans.last {
                let score = last.value.formatted(.number.precision(.fractionLength(1)))
                let time = last.time.end.formatted(date: .omitted, time: .shortened)
                reading = "\(score) of 3 · \(last.level.rawValue) at \(time)\nExperimental · \(estimate.source)"
            } else if estimate.priorDays < 3 {
                reading = "Learning your usual rhythm · \(estimate.priorDays) of 3 days"
            } else {
                reading = "No complete minutes of beat timing for this day."
            }
        }
        .accessibilityHint("See what’s missing or start guided breathing")
    }
}

struct BreathingMinute: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: ContinuousClock.Instant?
    @State private var held = Duration.zero

    private func elapsed(_ now: ContinuousClock.Instant) -> Duration {
        min(.seconds(60), held + (start.map { now - $0 } ?? .zero))
    }

    private func pause() {
        held = elapsed(.now)
        start = nil
    }

    var body: some View {
        VStack(spacing: 18) {
            LifeHeader(title: "Guided breathing", close: { dismiss() })
            ScrollView {
                TimelineView(.animation(minimumInterval: reduceMotion ? 0.25 : 1.0 / 30, paused: start == nil)) { _ in
                    let elapsedTime = elapsed(.now)
                    let seconds = Int(elapsedTime.components.seconds)
                    let done = seconds == 60
                    let progress = (elapsedTime / .seconds(1)).truncatingRemainder(dividingBy: 10)
                    let cue = done ? "Done" : start == nil ? (held == .zero ? "Ready" : "Paused") : progress < 5 ? "Inhale" : "Exhale"
                    VStack(spacing: 22) {
                        Text("One minute · Five seconds in, five out").font(.subheadline)
                        Circle().fill(.teal.opacity(0.16)).frame(width: 200, height: 200)
                            .scaleEffect(reduceMotion ? 1 : 0.88 - 0.12 * cos(progress * .pi / 5))
                            .overlay {
                                VStack {
                                    Text(cue).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.6)
                                    Text("\(60 - seconds) sec").monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                                }
                            }
                            .onChange(of: cue) { _, next in
                                if phase == .active { AccessibilityNotification.Announcement(next).post() }
                            }
                        HStack(spacing: 16) {
                            if !done {
                                Button(start != nil ? "Pause" : held == .zero ? "Start" : "Resume") {
                                    if start == nil { start = .now } else { pause() }
                                }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                            }
                            Button(done ? "Done" : "Stop") { dismiss() }.buttonStyle(.bordered).controlSize(.large)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .onChange(of: done) { _, finished in if finished { pause() } }
                }
            }
        }
        .padding(.horizontal, 16)
        .onChange(of: phase) { _, next in if next != .active { pause() } }
    }
}

struct StrainRecoveryCard: View {
    let today: Date
    @Binding var offset: Int
    let daySignal: WindowCoverage.Summary?
    let nightSignal: WindowCoverage.Summary?
    @Environment(\.dynamicTypeSize) private var type
    @State private var info = false

    var body: some View {
        VStack(spacing: 7) {
            Button { info = true } label: {
                HStack {
                    Text("Strain & Recovery").lifeCaption()
                    Spacer()
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("About Strain and Recovery")
            let columns = type >= .xxLarge ? 3 : 7
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: columns)) {
                ForEach(NightWindow.offsets(including: offset), id: \.self) { day in
                    let date = Calendar.current.date(byAdding: .day, value: day, to: today) ?? today
                    Button { offset = day } label: {
                        VStack(spacing: 4) {
                            Text(date, format: .dateTime.weekday(.narrow)).font(.caption)
                            Text(date, format: .dateTime.day()).font(.subheadline.weight(.semibold))
                        }
                        .padding(.vertical, 5).frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(day == offset ? Palette.night : Palette.secondaryText)
                        .background(day == offset ? Palette.action : .clear, in: Capsule())
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                    .accessibilityAddTraits(day == offset ? .isSelected : [])
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                if let groups = daySignal?.zoneGroups, groups.lower + groups.upper > 0 {
                    Label("Time in your heart rate zones", systemImage: "bolt.fill").foregroundStyle(Palette.activity)
                    LabeledContent("Zones 1–3", value: NightWindow.duration(groups.lower))
                    LabeledContent("Zones 4–5", value: NightWindow.duration(groups.upper))
                    if daySignal?.partial == true {
                        Text("Only recorded time counts toward your zones.").foregroundStyle(Palette.secondaryText)
                    }
                }
                if let nightSignal, (nightSignal.checkedIntervalSeconds ?? 0) > 0 {
                    Label("Overnight beat timing", systemImage: "heart.fill").foregroundStyle(Palette.pulse)
                    BeatStretchNote(summary: nightSignal)
                    Text("Recovery needs confirmed sleep and a personal baseline.").foregroundStyle(Palette.secondaryText)
                } else {
                    Text("Choose a day to review your recordings.").foregroundStyle(Palette.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(.subheadline).privacySensitive()
        }
        .padding(.vertical, 10)
        .buttonStyle(.plain)
        .alert("Strain & Recovery", isPresented: $info) {
            Button("Done", role: .cancel) {}
        } message: {
            Text("Select a day to review it on Today. Strain uses a 0–21 scale and Recovery uses 0–100%. Froop has no validated scores for these days.")
        }
    }
}
