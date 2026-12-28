import SwiftUI

struct CalibrationSampleLabel: View {
    var body: some View {
        Label("Sample data", systemImage: "flask").font(.caption.bold()).foregroundStyle(Palette.stress)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PrecisionLayout.margin)
    }
}

struct CalibrationLink: View {
    let feature: CalibrationTimeline.Feature
    let day: Date
    var compact = false
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            if compact {
                Image(systemName: "circle.dashed").frame(minWidth: 44, minHeight: 44)
            } else {
                Label("Meaning & calibration", systemImage: "circle.dashed")
                    .font(.subheadline.bold()).frame(minHeight: 44)
            }
        }
        .accessibilityLabel("Meaning and calibration for \(feature.title)")
        .accessibilityIdentifier("requirements.\(feature.id)")
        .sheet(isPresented: $showing) { CalibrationDetail(feature: feature, day: day) }
    }
}

struct CalibrationDetail: View {
    typealias T = CalibrationTimeline
    let feature: T.Feature
    let day: Date
    @State private var impact = false
    @State private var breathing = false
    @State private var healthspan = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            let snapshot = FeatureContext(day: day).calibration(now: clock.date)
            let item = snapshot.progress(feature, impact: impact)
            VStack(spacing: 0) {
                LifeHeader(title: feature.title, close: { dismiss() })
                HStack {
                    if snapshot.sample { CalibrationSampleLabel() }
                    Spacer()
                    Text(snapshot.reportingDay, format: .dateTime.month().day().year())
                        .foregroundStyle(Palette.secondaryText).padding(.trailing, PrecisionLayout.margin)
                }.font(.caption.bold()).padding(.bottom, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if feature == .behaviorInsights {
                            Picker("Insight", selection: $impact) {
                                Text("General").tag(false)
                                Text("Recovery impact").tag(true)
                            }.pickerStyle(.segmented)
                        }
                        if !snapshot.sample && OvernightCalibration.supports(feature) {
                            OvernightCalibration(day: day, now: clock.date, feature: feature)
                            Text("WHOOP reference requirements").font(.headline)
                        } else {
                            overview(item)
                        }
                        FeatureExplanation(feature: feature)
                        RecordedBandInputs(feature: feature, context: FeatureContext(day: day))
                        if !snapshot.sample, item.referenceOnly, let route = feature.measurementRoute {
                            MeasurementSourceNote(route: route)
                        }
                        if feature == .sleepDetection { sleepLearning(item) }
                        else if !item.requirements.isEmpty { requirements(item) }
                        if !item.missing.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(item.referenceOnly ? "What’s required" : "Still needed").font(.headline)
                                ForEach(item.missing, id: \.self) { input in
                                    Label(input.title, systemImage: "circle.dashed")
                                }
                            }
                        }
                        if !item.referenceOnly, item.requirements.contains(where: \.nightBased) {
                            nights(snapshot.timeline(for: feature), item: item)
                        }
                        if let history = item.history { LabeledContent("Comparison history", value: history.title) }
                        if let refresh = item.refresh { LabeledContent("Usual update", value: refresh.title) }
                        if let date = item.reminderDate, item.evidence != .expired {
                            LabeledContent("Cuff reminder", value: date.formatted(date: .abbreviated, time: .omitted))
                            Text("A reminder doesn’t invalidate a reading.").foregroundStyle(Palette.secondaryText)
                        }
                        if feature == .healthspan {
                            Button("Understanding Healthspan", systemImage: "person.2") { healthspan = true }
                                .frame(minHeight: 44)
                        }
                        if feature == .breathing, item.canShowResult {
                            Button("Open breathing guide", systemImage: "wind") { breathing = true }
                                .buttonStyle(.bordered).controlSize(.large)
                        }
                        if feature != .breathing && feature != .autoDetection {
                            Text(item.basis.explanation).font(.footnote).foregroundStyle(Palette.secondaryText)
                        }
                    }
                    .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, PrecisionLayout.margin).padding(.bottom, 32)
                }
            }
        }
        .padding(.top, 16).background(Palette.night)
        .presentationDragIndicator(.visible)
        .privacySensitive().opacity(phase == .active ? 1 : 0).accessibilityHidden(phase != .active)
        .sheet(isPresented: $breathing) { BreathingMinute() }
        .sheet(isPresented: $healthspan) { HealthspanInfo() }
    }

    private func overview(_ item: T.Progress) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 14) {
                if let step = item.ringRequirement {
                    CalibrationRing(count: step.current, target: step.target, diameter: 64)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Label(item.status, systemImage: feature.icon)
                        .font(.title3.bold()).foregroundStyle(item.canShowResult ? Palette.action : Palette.sleep)
                        .accessibilityAddTraits(.isHeader)
                    if let step = item.ringRequirement {
                        Text(step.caption(reference: false)).font(.footnote.monospacedDigit())
                    }
                }
            }
            if let age = feature.minimumAge {
                Text("The minimum age is \(age). Other requirements may apply.")
            }
            if item.referenceOnly || feature == .autoDetection || feature == .classification {
                if let explanation = feature.setupNote { Text(explanation) }
            }
            if item.referenceOnly {
                if item.basis != .unavailable, item.basis != .historical {
                    Text("There’s no personal result for this day yet.").foregroundStyle(Palette.secondaryText)
                }
            } else if feature == .sleepDetection && item.canShowResult {
                Text("You can review this night now. Additional nights help refine the estimate.")
            } else if let action = item.action {
                Text(action.instruction).fontWeight(.medium)
            } else if item.phase == .syncing {
                Text("This date is still syncing. Check again when the recording arrives.")
            } else if item.phase == .pending {
                Text("Check again when processing finishes. There’s no confirmed finish time.")
            } else if feature == .breathing {
                Text("Follow a one-minute timer on this phone. The guide works without a stress reading.")
            }
            if let streak = item.streak { Text("Collection streak · \(streak) days") }
            if let level = item.level { Text("Level · \(String(describing: level).capitalized)") }
        }
    }

    @ViewBuilder private func sleepLearning(_ item: T.Progress) -> some View {
        if let first = item.requirements.first, let learning = item.requirements.last {
            VStack(alignment: .leading, spacing: 12) {
                Text("First result").font(.headline)
                Text("You can see a result after one eligible main sleep.")
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                Text("Learning · Up to \(learning.target) days").font(.headline)
                if !item.referenceOnly {
                    LabeledContent("Eligible main sleeps", value: String(first.current))
                    if first.current > 0 {
                        LabeledContent("Time since first sleep", value: "\(learning.current) \(learning.unit.label(learning.current))")
                    }
                }
                Text("Usable nights vary. Time alone doesn’t confirm accuracy.")
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(Palette.secondaryText)
            }.precisionPanel()
        }
    }

    private func requirements(_ item: T.Progress) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(item.referenceOnly ? "How calibration works" : item.evidence == .expired ? "New calibration" : "Your progress").font(.headline)
            ForEach(item.requirements.indices, id: \.self) { index in
                let step = item.requirements[index]
                if index != 0 { Divider() }
                VStack(alignment: .leading, spacing: 6) {
                    Text(step.stage.title).font(.caption.bold()).foregroundStyle(Palette.secondaryText)
                    Text(step.caption(reference: item.referenceOnly || item.evidence == .expired)).font(.headline.monospacedDigit())
                    if !item.referenceOnly && item.evidence != .expired {
                        SleepMarks(count: step.target, credited: step.current)
                        if step.remaining == 0 {
                            Label("Count reached", systemImage: "checkmark").foregroundStyle(Palette.action)
                        } else if let forecast = step.forecast {
                            Text(forecast).foregroundStyle(Palette.secondaryText)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if feature == .behaviorInsights {
                Text("Each answer must be for the same question. Skipping a day doesn’t count as “No”.").font(.footnote)
            }
        }.precisionPanel()
    }

    private func nights(_ timeline: T, item: T.Progress) -> some View {
        let span = item.requirements.first(where: \.nightBased)?.windowDays
        let limit = span ?? 7
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(0..<limit, id: \.self) { offset in
                    if let date = timeline.calendar.date(byAdding: .day, value: -offset, to: timeline.calendar.startOfDay(for: timeline.asOf)) {
                        LabeledContent {
                            Text(credit(timeline.credit(on: date, for: feature)))
                        } label: {
                            Text(date, format: .dateTime.month().day())
                        }
                        .font(.footnote).accessibilityElement(children: .combine)
                    }
                }
                Text(feature == .sleepConsistency ? "A gap restarts the count. Only the nights since the last gap count toward your streak." : "Only one main sleep per day can count. Naps earn no credit.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            }.padding(.top, 10)
        } label: {
            Text(span == nil ? "Last seven nights" : "Last \(limit) nights").frame(minHeight: 44)
        }
        .accessibilityIdentifier("calibration.nights")
    }

    private func credit(_ credit: T.NightCredit) -> String {
        switch credit {
        case .noMainSleep: "No main sleep"
        case .conflicting: "Conflicting records"
        case .rejected: "Sleep failed quality checks"
        case .excluded: "More information needed"
        case .sleep: "Sleep only"
        case .recovery: "Sleep and recovery"
        }
    }
}

struct CalibrationRing: View {
    let count: Int
    let target: Int
    var diameter: CGFloat = 52

    var body: some View {
        let credited = min(max(0, count), target)
        let color = credited == target ? Palette.action : Palette.sleep
        ZStack {
            Circle().stroke(Palette.secondaryText.opacity(0.22), lineWidth: 4)
            if credited > 0 && target > 0 {
                Circle().trim(from: 0, to: CGFloat(credited) / CGFloat(target))
                    .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Text("\(credited)/\(target)").font(.system(size: diameter * 0.25, weight: .bold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65).padding(4)
        }
        .frame(width: diameter, height: diameter).padding(3)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(credited) of \(target)")
    }
}

struct FeatureExplanation: View {
    let feature: CalibrationTimeline.Feature

    var body: some View {
        Text(feature.meaning)
            .font(.subheadline)
            .foregroundStyle(Palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MeasurementSourceNote: View {
    let route: MeasurementRoute

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(route.timing.rawValue) · \(route.input.rawValue)")
                .font(.subheadline.weight(.semibold))
            Text(route.explanation).font(.footnote).foregroundStyle(Palette.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
