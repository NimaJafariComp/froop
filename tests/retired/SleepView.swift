import SwiftUI

struct SleepView: View {
    let summary: SleepSummary

    var body: some View {
        if let latest = summary.blocks.first {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Recorded sleep", systemImage: "moon.fill")
                            .font(.headline)
                            .foregroundStyle(Palette.mint)
                        Text(duration(summary.total)).font(.title.bold().monospacedDigit())
                        Text("\(summary.window.lowerBound.formatted(date: .abbreviated, time: .shortened)) – \(summary.window.upperBound.formatted(date: .abbreviated, time: .shortened))")
                            .fixedSize(horizontal: false, vertical: true)
                        Text("From \(latest.source)")
                    }
                    .accessibilityElement(children: .combine)
                    Divider().overlay(.white.opacity(0.3))
                    Text("Each row starts at the time shown and covers 24 hours.")
                    ForEach(summary.rows) { row in
                        VStack(spacing: 5) {
                            LabeledContent {
                                Text(row.segments.isEmpty ? "No sleep shown" : duration(row.duration))
                                    .monospacedDigit()
                            } label: {
                                Text(row.start, format: .dateTime.month(.abbreviated).day().hour().minute())
                            }
                            Canvas { context, size in
                                let scale = size.width / SleepSummary.day
                                for segment in row.segments {
                                    let x = segment.start.timeIntervalSince(row.start) * scale
                                    let rect = CGRect(x: x, y: 0, width: segment.duration * scale, height: size.height)
                                    context.fill(Path(rect), with: .color(color(segment.stage)))
                                }
                            }
                            .frame(height: 12)
                            .background(.white.opacity(0.13), in: Rectangle())
                            .accessibilityHidden(true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Divider().overlay(.white.opacity(0.3))
                    ForEach(SleepStage.allCases, id: \.self) { stage in
                        if let seconds = summary.durations[stage] {
                            LabeledContent {
                                Text(duration(seconds)).monospacedDigit()
                            } label: {
                                HStack {
                                    Circle().fill(color(stage)).frame(width: 11, height: 11)
                                        .accessibilityHidden(true)
                                    Text(stage.rawValue)
                                }
                            }
                        }
                    }
                }
                .font(.subheadline)
                .padding(.vertical, 10)
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark)
                .listRowBackground(Palette.forest)
                DisclosureGroup("Recorded sleep intervals") {
                    ForEach(summary.blocks) { block in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(block.start..<block.end, format: .interval.day().month(.abbreviated).hour().minute())
                            Text(duration(block.duration)).font(.headline.monospacedDigit())
                            ForEach(block.segments) { segment in
                                LabeledContent {
                                    Text(duration(segment.duration)).monospacedDigit()
                                } label: {
                                    Text(segment.stage.rawValue)
                                    Text(segment.start..<segment.end,
                                         format: .interval.day().month(.abbreviated).hour().minute())
                                }
                                .font(.subheadline)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            } footer: {
                Text("Only the latest source with sleep records is shown. Blank areas include gaps, awake time and time in bed alone. A stage is unclear when its label is missing or conflicts with another label.")
            }
        } else {
            Section("Recorded sleep") {
                Text("No sleep intervals are visible for these seven days. Apple Health access may be limited.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds]))
    }

    private func color(_ stage: SleepStage) -> Color {
        switch stage {
        case .core: Palette.mint
        case .deep: Color(red: 0.48, green: 0.77, blue: 1)
        case .rem: Color(red: 1, green: 0.79, blue: 0.46)
        case .unclear: Color(white: 0.83)
        }
    }
}
