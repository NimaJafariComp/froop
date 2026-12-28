import SwiftUI

/// Today and Activity open the same saved session. Only the recorded active intervals count.
struct WorkoutDetail: View {
    let receiver: Receiver
    let record: RunRecord
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var reviewLoad = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: PrecisionLayout.sectionGap) {
                    summary
                    if let effort = record.effort {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Heart rate", systemImage: "heart.fill").font(.headline).foregroundStyle(Palette.heart)
                            RunHeartRateView(effort: effort, active: record.seconds)
                            Button("Review aerobic load", systemImage: "chart.bar") { reviewLoad = true }
                                .frame(minHeight: 44)
                        }.precisionPanel()
                    }
                    if let route = record.route {
                        RouteView(route: route, sport: record.sport) { EmptyView() }.precisionPanel()
                    }
                    if let sets = record.strengthSets {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("Logged sets", systemImage: "dumbbell").font(.headline)
                            ForEach(sets) { set in
                                LabeledContent(set.exercise) {
                                    if let weight = set.weight {
                                        Text("\(set.reps) × \(weight.formatted()) \(set.unit.title)")
                                    } else {
                                        Text("\(set.reps) reps · Bodyweight")
                                    }
                                }.font(.subheadline)
                            }
                        }.precisionPanel()
                    }
                }
                .padding(.horizontal, PrecisionLayout.margin).padding(.vertical, 12)
            }
            .background { LifeBackdrop() }
            .navigationTitle("Workout details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $reviewLoad) {
                LoadReview(subject: .workout(record, RunLog()), database: receiver.recorder.database)
            }
        }
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .accessibilityHidden(phase != .active)
    }

    private var summary: some View {
        let sameDay = Calendar.current.isDate(record.start, inSameDayAs: record.end)
        let elapsed = record.end.timeIntervalSince(record.start)
        return VStack(alignment: .leading, spacing: 10) {
            Label(record.sport.title, systemImage: record.sport.symbol)
                .font(.title2.weight(.semibold)).foregroundStyle(Palette.activity)
            Text("\(record.start.workoutTime()) – \(record.end.workoutTime(showDate: !sameDay))")
                .font(.subheadline).foregroundStyle(Palette.secondaryText)
            PrecisionValue(value: duration(record.seconds), unit: "active", size: 38)
            if elapsed - record.seconds >= 1 {
                Text("\(duration(elapsed)) elapsed · \(duration(elapsed - record.seconds)) paused")
                    .font(.subheadline).foregroundStyle(Palette.secondaryText)
            }
            Text(record.storedBand == true ? "Confirmed · Band history" : record.source == .timer ? "Timed with MG" : "Added from MG recording")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
            let context = FeatureContext(day: record.start)
            if !context.sample {
                Divider()
                NavigationLink {
                    FeaturePage("Moments", context: context) {
                        ShareComposer(record: record)
                    }
                } label: {
                    HStack {
                        Label("Create a private moment", systemImage: "photo.badge.plus")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }.font(.subheadline.weight(.semibold)).frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("workout.moment")
            }
        }
        .padding(.top, 5)
    }

    private func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], maximumUnitCount: 3))
    }
}
