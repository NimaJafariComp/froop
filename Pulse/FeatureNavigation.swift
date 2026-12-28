import Charts
import SwiftUI

/// Example inputs are isolated from the selected MG and the recording store.
struct FeatureContext {
    let day: Date
    #if DEBUG && targetEnvironment(simulator)
    private var example: String? { UserDefaults.standard.string(forKey: "PulseSample") }
    var sample: Bool { example == "complete" || example == "gaps" }
    var gaps: Bool { example == "gaps" }
    #else
    var sample: Bool { false }
    var gaps: Bool { false }
    #endif
}

private extension EnvironmentValues {
    @Entry var calibrationFeature: CalibrationTimeline.Feature?
}

struct FeatureRow<Content: View>: View {
    let id: Int
    let title: String
    let icon: String
    let detail: String
    let destination: () -> Content

    init(_ id: Int, _ title: String, _ icon: String, _ detail: String = "",
         @ViewBuilder destination: @escaping () -> Content) {
        self.id = id
        self.title = title
        self.icon = icon
        self.detail = detail
        self.destination = destination
    }

    var body: some View {
        NavigationLink {
            destination().environment(\.calibrationFeature, CalibrationTimeline.Feature(number: id))
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.body.weight(.medium)).foregroundStyle(.tint).frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    if !detail.isEmpty {
                        Text(detail).font(.footnote).foregroundStyle(Palette.secondaryText)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Palette.secondaryText)
            }
            .multilineTextAlignment(.leading).frame(minHeight: 44).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(String(format: "feature.F%02d", id))
    }
}

/// Only the surrounding page reads coverage. Previews never receive these inputs as results.
struct RecordedBandInputs: View {
    @AppStorage("froop.sensorDiagnostics") private var showDiagnostics = false
    let feature: CalibrationTimeline.Feature
    let context: FeatureContext
    @Environment(Receiver.self) private var receiver: Receiver?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if !context.sample, phase == .active, let window = feature.receiptWindow ?? feature.packetWindow,
           let receiver, !receiver.relaying {
            TimelineView(.periodic(from: .now, by: 60)) { clock in
                if let interval = BandReceiptPeriod.interval(day: context.day, now: clock.date, overnight: window == .overnight) {
                    if feature == .restingHeartRate || feature == .skinTemperature {
                        StoredAverageView(database: receiver.recorder.database, interval: interval,
                                          metric: feature == .restingHeartRate ? .heartRate : .temperature)
                            .id(interval)
                    }
                    if feature == .respiratoryRate && showDiagnostics {
                        StoredOpticalView(database: receiver.recorder.database, interval: interval)
                            .id(interval)
                    }
                    if feature == .hrv {
                        StoredBeatView(database: receiver.recorder.database, interval: interval)
                            .id(interval)
                    }
                    if feature.receiptWindow != nil, ![.respiratoryRate, .bloodOxygen].contains(feature) || showDiagnostics {
                        BandWindowCoverageView(database: receiver.recorder.database, interval: interval,
                                               includeIntervals: feature.usesBeatIntervals)
                            .id(interval)
                    }
                    if feature == .bloodOxygen {
                        StoredOxygenView(database: receiver.recorder.database, interval: interval,
                                         revision: receiver.archiveRevision)
                    }
                    if feature.packetWindow != nil, showDiagnostics || feature == .restingHeartRate || feature == .ecg {
                        RecordedSensorInputs(database: receiver.recorder.database, interval: interval, feature: feature)
                            .id(interval)
                    }
                }
            }
            .id(receiver.archiveRevision)
        }
    }
}

private struct StoredOpticalView: View {
    let database: LiveDatabase
    let interval: DateInterval
    @State private var minutes: [LiveDatabase.OpticalMinute]?
    @State private var retry = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Light signals saved on your band", systemImage: "waveform.path")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.sleep)
            if failed {
                Button("Couldn’t load band history. Try again") { retry.toggle() }
            } else if let minutes {
                if minutes.isEmpty {
                    Text("No complete minute of steady light signals was saved for this night.")
                } else {
                    let hours = Dictionary(grouping: minutes) {
                        Int($0.start.timeIntervalSince(interval.start) / 3600)
                    }
                    Text("\(minutes.count) min recorded")
                        .font(.headline.monospacedDigit()).foregroundStyle(.primary)
                    Chart(hours.keys.sorted(), id: \.self) { hour in
                        let start = interval.start.addingTimeInterval(Double(hour) * 3600)
                        let count = hours[hour]?.count ?? 0
                        let midpoint = start.addingTimeInterval(min(3600, interval.end.timeIntervalSince(start)) / 2)
                        BarMark(x: .value("Hour", midpoint),
                                y: .value("Minutes", count), width: .fixed(12))
                            .foregroundStyle(Palette.sleep)
                            .accessibilityLabel(Text(start, format: .dateTime.hour().minute()))
                            .accessibilityValue("\(count) minutes")
                    }
                    .chartXScale(domain: interval.start...interval.end)
                    .frame(height: 105)
                    Text("Bars show minutes per hour with a steady recording. Gaps are left out.")
                    LabeledContent("With six matching channels", value: "\(minutes.filter(\.sixSlots).count) min")
                        .foregroundStyle(.primary)
                    Text("These signals can also change with movement. Froop can’t reliably tell which changes came from breathing during sleep.")
                }
            } else { ProgressView("Checking band history…") }
        }
        .font(.footnote).foregroundStyle(Palette.secondaryText)
        .precisionPanel().privacySensitive()
        .task(id: retry) {
            failed = false
            let saved = try? await database.storedOpticalMinutes(in: interval)
            guard !Task.isCancelled else { return }
            minutes = saved
            failed = saved == nil
        }
    }
}

private struct StoredBeatView: View {
    let database: LiveDatabase
    let interval: DateInterval
    @State private var minutes: [LiveDatabase.BeatMinute]?
    @State private var failed = false
    @State private var retry = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Beat timing saved on your band", systemImage: "heart.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.heart)
            if failed {
                Button("Couldn’t load band history. Try again") { retry.toggle() }
            } else if let minutes {
                if minutes.isEmpty {
                    Text("No minute had an interval in every report. HRV can still use minutes with fewer beats if their timing is consistent.")
                } else {
                    let matched = minutes.filter(\.consistent).count
                    Text("\(matched) of \(minutes.count) min matched")
                        .font(.headline.monospacedDigit()).foregroundStyle(.primary)
                    Chart(minutes, id: \.start) { minute in
                        PointMark(x: .value("Band time", minute.start),
                                  y: .value("Timing", minute.consistent ? "Matched" : "Mismatch"))
                            .foregroundStyle(minute.consistent ? Palette.action : Palette.stress)
                            .symbolSize(20)
                    }
                    .chartXScale(domain: interval.start...interval.end)
                    .chartYAxis { AxisMarks(position: .leading) }
                    .frame(height: 96)
                    Text("Each dot is a full minute. Froop compares the beat count with your heart rate and the time between beats with your band’s clock.")
                    if matched < minutes.count {
                        let count = minutes.filter { !$0.countMatches }.count
                        let timing = minutes.filter { !$0.timingMatches }.count
                        if count > 0 { LabeledContent("Beat count differed", value: "\(count) min") }
                        if timing > 0 { LabeledContent("Timing differed", value: "\(timing) min") }
                    }
                    Text("This chart requires an interval in every report. Experimental HRV uses five or more clear minutes and can also include slower rhythms. Neither check confirms sleep or skin contact.")
                }
            } else { ProgressView("Checking beat timing…") }
        }
        .font(.footnote).foregroundStyle(Palette.secondaryText)
        .precisionPanel().privacySensitive()
        .task(id: retry) {
            failed = false
            let saved = try? await database.storedBeatMinutes(in: interval)
            guard !Task.isCancelled else { return }
            minutes = saved
            failed = saved == nil
        }
    }
}

private struct StoredOxygenView: View {
    let database: LiveDatabase
    let interval: DateInterval
    let revision: Int
    private struct Request: Equatable {
        let interval: DateInterval
        let revision: Int
        let retry: Bool
    }
    @State private var loaded: (Request, [LiveDatabase.OxygenReport])?
    @State private var retry = false
    @State private var failed = false

    var body: some View {
        let request = Request(interval: interval, revision: revision, retry: retry)
        VStack(alignment: .leading, spacing: 10) {
            Label("Overnight reports", systemImage: "moon.stars")
                .font(.headline).foregroundStyle(.primary)
            if failed {
                Button("Couldn’t load band history. Try again") { retry.toggle() }
            } else if let loaded, loaded.0 == request {
                let reports = loaded.1
                if reports.isEmpty {
                    Text("No complete 30-second reports were saved for this night.")
                } else {
                    if let estimate = LiveDatabase.OxygenEstimate(reports) {
                        Label("Experimental oxygen estimate", systemImage: "drop")
                            .foregroundStyle(.primary)
                        PrecisionValue(value: estimate.percent.formatted(.number.precision(.fractionLength(1))), unit: "%", size: 34)
                        Text("Based on \(estimate.seconds) seconds across \(estimate.reports) qualifying 30-second windows. Each window contributes its middle value.")
                        Text("This estimate comes from an unconfirmed band field. Don’t use it for medical decisions.")
                        Text("Each window needs at least five sleep readings between 70 and 100. A window containing only code 98 is ambiguous and is skipped.")
                    } else {
                        Text("No qualifying oxygen estimate for this night.")
                    }
                    if let comparison = LiveDatabase.OxygenComparison(reports) {
                        Text("Stricter code check · \(comparison.reportMean, specifier: "%.1f")")
                            .font(.subheadline.bold()).foregroundStyle(.primary)
                        Text("These codes are experimental. They can’t tell you whether your oxygen level is normal.")
                        let codes = reports.compactMap(\.sleepMedian)
                        let low = (codes.min() ?? comparison.reportMean) - 1
                        let high = (codes.max() ?? comparison.reportMean) + 1
                        Chart(reports, id: \.start) { report in
                            if let code = report.sleepMedian {
                                PointMark(x: .value("Band time", report.start), y: .value("Band code", code))
                                    .foregroundStyle(Palette.activity)
                                    .accessibilityLabel(Text(report.start, format: .dateTime.hour().minute()))
                                    .accessibilityValue("Band code \(code, specifier: "%.1f")")
                            }
                        }
                        .chartXScale(domain: interval.start...interval.end, range: .plotDimension(padding: 6))
                        .chartXAxis {
                            AxisMarks(values: .stride(by: .hour, count: 3)) {
                                AxisGridLine()
                                AxisValueLabel(format: .dateTime.hour())
                            }
                        }
                        .chartYScale(domain: low...high, range: .plotDimension(padding: 6))
                        .frame(height: 118)
                        Text("Each dot is the middle code in one 30-second report. Each report carries equal weight.")
                        DisclosureGroup("Compare calculations") {
                            LabeledContent("Average of report medians", value: comparison.reportMean.formatted(.number.precision(.fractionLength(2))))
                            LabeledContent("Average of all accepted codes", value: comparison.readingMean.formatted(.number.precision(.fractionLength(2))))
                            Text("The second method gives more weight to reports with more usable readings. Both use \(comparison.seconds) readings from \(comparison.reports) reports.")
                        }.foregroundStyle(.primary)
                    } else {
                        Text("No report passed the stricter code check.")
                    }
                    Text("The separate code check requires 21 usable seconds per report and always skips code 98.")
                    DisclosureGroup("Recording details") {
                        let paired = reports.filter(\.opticalMatch).count
                        let supported = reports.filter { $0.sleepMedian != nil && $0.opticalMatch }.count
                        LabeledContent("Complete reports", value: reports.count.formatted())
                        LabeledContent("Matching light signals", value: paired.formatted())
                        LabeledContent("Also passed overnight checks", value: supported.formatted())
                        Text("Matching times alone can’t identify the light wavelengths.")
                    }
                }
            } else { ProgressView("Checking band history…") }
        }
        .font(.subheadline).foregroundStyle(Palette.secondaryText)
        .precisionPanel().privacySensitive()
        .task(id: request) {
            failed = false
            do {
                let saved = try await database.storedOxygenReports(in: interval)
                if !Task.isCancelled { loaded = (request, saved) }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

private struct StoredAverageView: View {
    let database: LiveDatabase
    let interval: DateInterval
    let metric: LiveDatabase.FiveMinuteMetric
    private var pulse: Bool { metric == .heartRate }

    private func displayMean(_ block: LiveDatabase.StoredAverage) -> Double {
        pulse ? block.mean : SkinTemperature.fahrenheit(block.mean)
    }
    private var tint: Color { pulse ? Palette.heart : Palette.stress }
    @State private var cursor: Date?
    @State private var blocks: [LiveDatabase.StoredAverage]?
    @State private var failed = false
    @State private var retry = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(pulse ? "Heart rate saved on your band" : "Band temperature · Experimental",
                  systemImage: pulse ? "heart.fill" : "thermometer.medium")
                .font(.subheadline.weight(.semibold)).foregroundStyle(tint)
            if failed {
                Button("Couldn’t load band history. Try again") { retry.toggle() }
            } else if let blocks {
                if let latest = blocks.last {
                    let target = cursor ?? latest.start
                    let point = blocks.min { abs($0.start.timeIntervalSince(target)) < abs($1.start.timeIntervalSince(target)) } ?? latest
                    Text("\(displayMean(point), specifier: "%.1f") \(pulse ? "bpm" : "°F") · \(point.start, format: .dateTime.hour().minute())")
                        .font(.headline).monospacedDigit().foregroundStyle(.primary)
                    Chart {
                        ForEach(blocks, id: \.start) { block in
                            PointMark(x: .value("Start", block.start), y: .value(pulse ? "Heart rate" : "Band temperature", displayMean(block)))
                                .foregroundStyle(tint)
                                .accessibilityLabel(Text(block.start, format: .dateTime.hour().minute()))
                                .accessibilityValue(Text("\(displayMean(block), specifier: "%.1f") \(pulse ? "beats per minute" : "degrees Fahrenheit")"))
                        }
                        RuleMark(x: .value("Selected", point.start))
                            .foregroundStyle(tint.opacity(0.6)).accessibilityHidden(true)
                    }
                    .chartXScale(domain: interval.start...interval.end)
                    .chartYScale(domain: .automatic(includesZero: false))
                    .inspectTime($cursor)
                    .frame(height: 126)
                    Text("Each dot averages five minutes on your band’s clock. Tap to see the nearest average.")
                    if pulse {
                        Text("These averages include times you may have been awake. Froop needs to confirm sleep and skin contact to show resting heart rate.")
                    } else {
                        if blocks.contains(where: \.unchanged) {
                            Text("Some values stayed the same for five minutes. Your band may have repeated a reading.")
                        }
                        Text("Froop can’t confirm skin contact or the temperature scale yet. The comparison is experimental and doesn’t trigger health alerts.")
                    }
                } else {
                    Text("No complete five-minute stretches saved for this night. Keep your band snug overnight and sync in the morning.")
                }
            } else { ProgressView("Checking band history…") }
        }
        .font(.footnote).foregroundStyle(Palette.secondaryText)
        .precisionPanel().privacySensitive()
        .task(id: retry) {
            failed = false
            let saved = try? await database.storedAverages(metric, in: interval)
            guard !Task.isCancelled else { return }
            blocks = saved
            failed = saved == nil
        }
    }
}

private struct RecordedSensorInputs: View {
    let database: LiveDatabase
    let interval: DateInterval
    let feature: CalibrationTimeline.Feature
    @State private var packets: SensorReview.Window?
    @State private var failed = false
    @State private var retry = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if failed {
                Button("Try loading your recordings again") { retry.toggle() }.frame(minHeight: 44)
            } else if feature == .restingHeartRate {
                if let pulse = packets?.pulseNeighbors.latestFiveMinute {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Five-minute average on iPhone", systemImage: "heart.fill")
                            .font(.headline).foregroundStyle(Palette.heart)
                        PrecisionValue(value: pulse.meanBPM.formatted(.number.precision(.fractionLength(1))),
                                       unit: "bpm", size: 34)
                        Text("Recorded \(pulse.received.formatted(date: .abbreviated, time: .shortened))")
                            .font(.subheadline)
                        Text("This is your average heart rate over five minutes. Froop can’t tell whether you were asleep and resting then.")
                            .font(.footnote).foregroundStyle(Palette.secondaryText)
                        if pulse.confirmedSeconds < 300 {
                            Text("Skin contact wasn’t confirmed for the full five minutes.")
                                .font(.footnote).foregroundStyle(Palette.secondaryText)
                        }
                    }
                    .precisionPanel().privacySensitive()
                }
            } else if let packets, hasSource(packets) || exclusions(packets.conflictsByInput) > 0 {
                let repeats = exclusions(packets.repeatsByInput)
                let conflicts = exclusions(packets.conflictsByInput)
                DisclosureGroup("Experimental MG packets") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Received on this iPhone from \(interval.start.formatted(date: .abbreviated, time: .shortened)) to \(interval.end.formatted(date: .abbreviated, time: .shortened)). Stored data may be older.")
                        if repeats + conflicts > 0 {
                            LabeledContent("Repeat copies skipped", value: String(repeats))
                            LabeledContent("Conflicting packets excluded", value: String(conflicts))
                            Text("Froop checks for repeats within each recording, route and packet format in this window. All versions of a conflicting record stay out of calculations.")
                        }
                        if hasSource(packets) { details(packets) }
                        if packets.invalid > 0 {
                            LabeledContent("Rejected packets", value: String(packets.invalid))
                        }
                        Text("These signals don’t count toward calibration or health scores.")
                            .foregroundStyle(Palette.secondaryText)
                    }
                    .font(.footnote).monospacedDigit().padding(.top, 8)
                }
                .font(.subheadline).precisionPanel().privacySensitive()
            }
        }
        .task(id: retry) {
            do {
                let result = try await database.sensorWindow(in: interval)
                guard !Task.isCancelled else { return }
                packets = result
                failed = false
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private func exclusions(_ counts: [SensorReview.StoredInput: Int]) -> Int {
        let inputs: [SensorReview.StoredInput]
        switch feature {
        case .skinTemperature, .hrv, .respiratoryRate: inputs = [.summary]
        case .bloodOxygen: inputs = [.summary, .optical]
        case .bloodPressure: inputs = [.optical]
        case .steps: inputs = [.summary, .steps]
        case .sleepDetection, .autoDetection: inputs = [.summary, .motion]
        case .ecg: inputs = [.electrical]
        default: return 0
        }
        return inputs.reduce(0) { $0 + counts[$1, default: 0] }
    }

    private func hasSource(_ p: SensorReview.Window) -> Bool {
        switch feature {
        case .wear: p.power.latest[29] != nil || p.lastTransition != nil
        case .disconnectedRecording: p.power.latest[29] != nil
        case .battery, .charging: !p.power.latest.isEmpty
        case .skinTemperature: p.summaries > 0 || p.lastTransition != nil || p.lastLevel != nil
        case .bloodOxygen: p.summaries + p.opticalPackets + p.storedOptics.packets > 0
        case .hrv, .respiratoryRate: p.summaries + p.pulsePackets + p.quietSpanCount > 0
        case .ecg: p.liveECG.raw + p.storedECG.raw + p.liveECG.filtered + p.storedECG.filtered > 0
        case .steps: p.stepPackets + p.summaries + p.researchSteps > 0
        case .sleepDetection: p.summaries + p.motionPackets + p.storedMotion + p.researchMotion + p.pulsePackets + p.wearEvents > 0
        case .autoDetection: p.summaries + p.motionPackets + p.storedMotion + p.researchMotion + p.pulsePackets + p.wearEvents > 0
        case .bloodPressure: p.opticalPackets + p.storedOptics.packets > 0
        default: false
        }
    }

    @ViewBuilder private func pulseWear(_ p: SensorReview.Window) -> some View {
        LabeledContent("Compact pulse packets", value: String(p.pulsePackets))
        LabeledContent("Reporting on-body", value: String(p.onBodyPulsePackets))
        Text("These reports describe individual moments. They can’t confirm contact during a motion window.")
    }

    @ViewBuilder private func pulseComparison(_ report: SensorReview.PulseComparison) -> some View {
        LabeledContent("Nonzero interval fields", value: String(report.nonzeroFields))
        LabeledContent("Pulse without intervals", value: String(report.rateOnly))
        if report.incomplete > 0 { LabeledContent("Reports with missing fields", value: String(report.incomplete)) }
        if report.atLimit > 0 { LabeledContent("At a possible limit", value: String(report.atLimit)) }
        if report.rejected > 0 { LabeledContent("Other exclusions", value: String(report.rejected)) }
        if let difference = report.meanAbsoluteDifference {
            LabeledContent("Reports compared", value: String(report.compared))
            LabeledContent("Mean absolute difference", value: difference.formatted(.number.precision(.fractionLength(1))) + " bpm")
        }
    }

    @ViewBuilder private func storedActivity(_ p: SensorReview.Window) -> some View {
        if p.summaries > 0 {
            DisclosureGroup("Stored activity fields") {
                LabeledContent("Activity codes 0 · 1 · 2", value: "\(p.activityCodes[0]) · \(p.activityCodes[1]) · \(p.activityCodes[2])")
                LabeledContent("Other activity codes", value: String(p.activityCodes[3]))
                LabeledContent("Unrecognized cadence fields", value: String(p.unknownCadence))
                LabeledContent("Alternate counter position", value: String(p.alternateSources))
                LabeledContent("Unknown counter source", value: String(p.summaries - p.storedCounterReports))
                LabeledContent("Pairs with movement", value: String(p.activityPairs))
                Text("Each pair spans one band second with activity code 1 or 2 and a counter rise of 1–4. These counts can’t confirm steps or a workout.")
            }
        }
    }

    private func opticalTiming(_ timing: SensorReview.Window.OpticalTiming, title: String) -> some View {
        DisclosureGroup(title) {
            LabeledContent("Possible 25 Hz · packets", value: String(timing.configured25))
            LabeledContent("Possible 50 Hz · packets", value: String(timing.configured50))
            LabeledContent("Unknown configuration", value: String(timing.unknown))
            LabeledContent("Stable one-second pairs · 25 codes", value: String(timing.stable25))
            LabeledContent("Stable one-second pairs · 50 codes", value: String(timing.stable50))
            LabeledContent("Screened packets", value: String(timing.screenedPackets))
            LabeledContent("One distinct source selector", value: String(timing.singleSelector))
            LabeledContent("Multiple distinct selectors", value: String(timing.multipleSelectors))
            let pair = timing.pairActivity
            DisclosureGroup("Intermittent light · blocks 2 and 3") {
                LabeledContent("Both blocks active", value: "\(pair.pairedFrames) packets")
                LabeledContent("Two separate sources", value: "\(pair.screenedFrames) packets")
                LabeledContent("Longest run", value: "\(pair.longestRun) packets")
                LabeledContent("Complete bursts", value: String(pair.boundedRuns))
                if pair.boundedRuns > 0 {
                    LabeledContent("Longest complete burst", value: "\(pair.longestBoundedRun) packets")
                }
                Text("A complete burst starts and ends with both blocks quiet. The light colors are still unknown.")
            }
            let runs = timing.longestRuns
            if timing.excludedSegments > 0 {
                LabeledContent("Segments withheld for header order", value: String(timing.excludedSegments))
            }
            if !runs.isEmpty {
                Text("Longest runs by block pair").font(.headline)
                ForEach(runs.keys.sorted { ($0.rate, $0.first, $0.second) < ($1.rate, $1.first, $1.second) }, id: \.self) { path in
                    let length = runs[path, default: 0]
                    LabeledContent("Blocks \(path.first) + \(path.second) · \(path.rate) codes",
                                   value: length == 1 ? "Isolated packet" : "\(length) packets · \(length - 1) s span")
                }
                Text("Each pair uses its own screened detectors. Spans measure time between band headers and can overlap.")
            }
            Text("Only blocks with one active drive and two screened detectors contribute. Different selectors don’t establish red and infrared light.")
            Text("Pairs have consecutive band timestamps, matching routes and screened counts. The rate comes from the 50.41 layout. Individual sample timing remains unverified.")
        }
    }

    private func bufferedTiming(_ timing: SensorReview.Window.BufferedTiming, tag: Int) -> some View {
        DisclosureGroup("Buffered R22 · type \(tag) · \(timing.total) packets") {
            LabeledContent("Earlier embedded second", value: String(timing.earlier))
            LabeledContent("Same whole second", value: String(timing.sameSecond))
            LabeledContent("Later embedded second", value: String(timing.later))
            LabeledContent("Invalid timestamp fields", value: String(timing.invalid))
            LabeledContent("Repeated embedded timestamps", value: String(timing.repeatedKeys))
            LabeledContent("Unique screened columns", value: String(timing.uniqueScreened))
            Text(tag == 5 ? "The delayed profile requires flags 0x80, an earlier embedded second and 25 in-range codes with variation." :
                 "The screen checks 50 in-range codes with variation and timestamp ranges. No time order is established for type 9.")
            Text("Repeated timestamps on one route in a recording are excluded from the unique count. Packet times don’t establish sample timing.")
        }
    }

    @ViewBuilder private func opticalMotion(_ p: SensorReview.Window) -> some View {
        let stored = p.storedOptics
        if stored.packets > 0 {
            DisclosureGroup("Stored optical packets · \(stored.packets)") {
                LabeledContent("R20 · R22 · R26", value: "\(stored.r20) · \(stored.r22) · \(stored.r26)")
                LabeledContent("Decoded codes", value: String(stored.codes))
                LabeledContent("At range limits", value: String(stored.atLimit))
                LabeledContent("R20 codes outside range", value: String(stored.outside))
                LabeledContent("Incomplete delta columns", value: String(stored.incomplete))
                LabeledContent("Ambiguous differences", value: String(stored.ambiguous))
                if p.buffered5.total > 0 { bufferedTiming(p.buffered5, tag: 5) }
                if p.buffered9.total > 0 { bufferedTiming(p.buffered9, tag: 9) }
                if stored.r26 > 0 {
                    DisclosureGroup("Compact optical timing · R26") {
                        let t = p.compactTiming
                        LabeledContent("Full packets with usable timestamps", value: String(t.projected))
                        LabeledContent("Additional packets at the same rounded millisecond", value: String(t.collisions))
                        LabeledContent("Invalid fractions", value: String(t.invalid))
                        LabeledContent("Partial packets excluded", value: String(t.partial))
                        LabeledContent("Burst code unchanged · advanced · other", value: "\(t.same) · \(t.advanced) · \(t.other)")
                        let matches = p.compactMatches
                        LabeledContent("Paired with R18", value: "\(matches.pairs) of \(matches.eligible)")
                        if matches.pairs > 0 {
                            LabeledContent("Motion bits agree", value: String(matches.motion))
                            LabeledContent("Status words agree", value: String(matches.status))
                            LabeledContent("Low flag bits agree", value: String(matches.flags))
                        }
                        Text("Pairs share a record index and device second in one uninterrupted segment. Agreement doesn’t establish simultaneous sampling.")
                        Text("Rounding can hide differences within each uninterrupted segment. Froop keeps the original packets and compares burst codes only on consecutive headers.")
                    }
                }
                Text("Stored codes are excluded from live comparisons.")
            }
        }
        LabeledContent("Live optical packets", value: String(p.opticalPackets))
        if p.opticalPackets > 0 { opticalTiming(p.liveTiming, title: "Live optical timing") }
        if stored.r20 > 0 { opticalTiming(p.storedTiming, title: "Stored optical timing") }
        if p.motionPackets > 0 && p.opticalPackets > 0 {
            LabeledContent("Paired four-second windows", value: String(p.opticalWindows))
            if let group = p.opticalComparison {
                Text("Segment with the most pairs · \(group.quietCount) quiet windows and \(group.otherCount) other windows")
                if let quiet = group.quietCorrelation {
                    LabeledContent("Quiet correlation", value: quiet.formatted(.number.precision(.fractionLength(2))))
                }
                if let other = group.otherCorrelation {
                    LabeledContent("Other correlation", value: other.formatted(.number.precision(.fractionLength(2))))
                }
                if let advantage = group.controlAdvantage {
                    LabeledContent("Quiet advantage over controls", value: advantage.formatted(.number.precision(.fractionLength(2))))
                }
                Text("Correlation compares changes in two optical channels. Controls use a time shift and two channels with zero drive settings. Each group needs six windows. Agreement alone can’t establish accuracy.")
            }
        }
    }

    private func electricalTiming(_ label: String, _ timing: SensorReview.Window.ElectricalContinuity) -> some View {
        DisclosureGroup(label) {
            LabeledContent("Full packets", value: String(timing.full))
            LabeledContent("Partial packets with samples", value: String(timing.partial))
            LabeledContent("Longest run of full packets", value: String(timing.longest))
            if timing.invalidPhase > 0 { LabeledContent("Invalid header fractions", value: String(timing.invalidPhase)) }
            if timing.excludedSegments > 0 { LabeledContent("Segments withheld for header order", value: String(timing.excludedSegments)) }
        }
    }

    @ViewBuilder private func electricalReports(_ label: String, _ reports: SensorReview.Window.ElectricalReports) -> some View {
        if reports.raw + reports.filtered > 0 {
            Text(label).font(.subheadline.bold())
            if let samples = reports.reviewSamples {
                SignalTrace(name: "Last qualifying ECG · uncalibrated", values: samples, tint: Palette.pulse)
                Text("One uninterrupted contact attempt. Values are band codes, without a voltage scale or rhythm assessment.")
            } else if let codes = reports.filteredBlock {
                SignalTrace(name: "Filtered · one packet", values: codes, tint: Palette.pulse)
            }
            if let codes = reports.rawBlock {
                SignalTrace(name: "Raw · one packet", values: codes, tint: Palette.pulse)
            }
            if reports.filteredBlock != nil || reports.rawBlock != nil {
                Text("Experimental signal codes in sample order. Single packets can’t establish a rhythm or a voltage scale.")
            }
            if reports.raw > 0 {
                LabeledContent("Raw codes", value: String(reports.raw))
                electricalTiming("Raw continuity · 500 codes per full packet", reports.rawTiming)
                LabeledContent("Codes with flags", value: String(reports.flagged))
                LabeledContent("Lead diagnostic pairs", value: String(reports.leadPairs))
            }
            if reports.reports > 0 {
                LabeledContent("Filtered codes", value: String(reports.filtered))
                electricalTiming("Filtered continuity · 100 codes per full packet", reports.filteredTiming)
                if reports.attempts + reports.withheld > 0 {
                    DisclosureGroup("Contact and progress · experimental") {
                        LabeledContent("Contact attempts observed", value: String(reports.attempts))
                        LabeledContent("Interruptions", value: String(reports.interruptions))
                        LabeledContent("Segments with a review marker", value: String(reports.reviews))
                        LabeledContent("Packets in marked attempts", value: String(reports.reviewBlocks))
                        LabeledContent("Packets after review", value: String(reports.afterReview))
                        LabeledContent("Consecutive after review", value: String(reports.continuousAfterReview))
                        LabeledContent("Segments withheld", value: String(reports.withheld))
                        Text("Froop checks segments of up to 120 filtered packets. Everything after the first review marker in a segment counts as later delivery, even if progress restarts. The marker can’t confirm signal quality or shutdown.")
                    }
                }
                LabeledContent("Status reports", value: String(reports.reports))
                LabeledContent("Leads on", value: String(reports.leadsOn))
                LabeledContent("Algorithm running", value: String(reports.running))
                LabeledContent("Unreadable flags set", value: String(reports.withReasons))
                if reports.unknownReasons > 0 {
                    LabeledContent("Unknown reason bits set", value: String(reports.unknownReasons))
                }
            }
        }
    }

    @ViewBuilder private func details(_ p: SensorReview.Window) -> some View {
        if (feature == .wear || feature == .skinTemperature), let saved = p.lastTransition {
            LabeledContent("Last wear transition received", value: saved.received.formatted())
            ThermalReportPanel(report: saved.report)
        }
        if feature == .skinTemperature, let saved = p.lastLevel {
            LabeledContent("Last level event received", value: saved.received.formatted())
            ThermalReportPanel(report: saved.report)
        }
        switch feature {
        case .wear, .battery, .charging, .disconnectedRecording:
            let allPower = feature == .battery || feature == .charging
            let codes: [UInt8] = allPower ? [3, 29, 63, 110, 117] : [29]
            ForEach(codes, id: \.self) { code in
                if let saved = p.power.latest[code] {
                    DisclosureGroup("Event \(code) · \(p.power.counts[code, default: 0]) received") {
                        LabeledContent("Last received", value: saved.received.formatted())
                        PowerReportPanel(report: saved.report)
                    }
                }
            }
            if allPower && p.power.latest[3] != nil && p.power.latest[63] != nil {
                LabeledContent("Battery and gauge reports sharing a band second", value: String(p.power.pairedSeconds))
                Text("Matching timestamps don’t establish charging or simultaneous sampling.")
            }
        case .skinTemperature:
            if p.summaries > 0 {
                LabeledContent("Stored summaries", value: String(p.summaries))
                LabeledContent("Temperature candidates", value: String(p.thermalCandidates))
                TemperatureContinuityDetails(pattern: p.thermal)
                if p.lastTransition != nil || p.lastLevel != nil {
                    if p.lastTransition != nil {
                        LabeledContent("Seconds shared with wear transitions", value: String(p.transitionOverlap))
                    }
                    if p.lastLevel != nil {
                        LabeledContent("Seconds shared with level events", value: String(p.levelOverlap))
                    }
                    Text("Counts compare band timestamps on the same route within uninterrupted recordings. Matching seconds don’t establish a shared sensor or simultaneous sampling.")
                }
                if let median = p.stateMedian {
                    LabeledContent("State 2 median · \(p.stateTemperatures) reports", value: SkinTemperature.fahrenheit(median).formatted(.number.precision(.fractionLength(2))) + " °F")
                    Text("This comparison uses the band’s state flag and a wider temperature range than the replay mean. Repeated values count separately.")
                }
                if let mean = p.experimentalMean {
                    LabeledContent("Replay mean", value: SkinTemperature.fahrenheit(mean).formatted(.number.precision(.fractionLength(2))) + " °F")
                }
                Text("The band can reuse a temperature. The conversion comes from firmware 50.41. This isn’t a nightly skin reading.")
            }
        case .bloodOxygen:
            opticalMotion(p)
            LabeledContent("Stored summaries", value: String(p.summaries))
            LabeledContent("Other codes in range", value: String(p.oxygenCandidates))
            LabeledContent("Ambiguous 98 codes", value: String(p.ambiguousOxygen))
            if p.summaries > 0 {
                LabeledContent("Zero codes", value: String(p.oxygenZero))
                LabeledContent("Other nonzero codes", value: String(p.oxygenOther))
                LabeledContent("Consecutive nonzero repeats", value: String(p.repeatedOxygen))
                LabeledContent("Nonzero in sleep or up state", value: String(p.oxygenInside))
                LabeledContent("Nonzero in other states", value: String(p.oxygenOutside))
                if let mean = p.stateCodeMean {
                    LabeledContent("State 2 mean · \(p.stateCodes) codes", value: mean.formatted(.number.precision(.fractionLength(2))))
                    Text("Includes codes 70–100, with \(p.stateAmbiguous) ambiguous 98s. Blood oxygen percentage remains unverified.")
                }
                let windows = p.oxygenWindows
                let burst = windows.firstBurst
                if burst.entries > 0 {
                    DisclosureGroup("First code run after entering state 2") {
                        LabeledContent("Observed entries", value: String(burst.entries))
                        LabeledContent("Complete first runs", value: String(burst.complete))
                        LabeledContent("With a code in range", value: String(burst.eligible))
                        LabeledContent("With usable timing", value: String(burst.timed))
                        if let ticks = burst.latestTicks {
                            LabeledContent("Last measured delay", value: (Double(ticks) / 32768).formatted(.number.precision(.fractionLength(2))) + " s")
                            LabeledContent("Delays rounding to 19.6 minutes", value: String(burst.near))
                        }
                        Text("Timing starts at the band’s state change and ends at the first code in a complete 30-second run. Status codes can also form a run. This doesn’t confirm sleep or oxygen sensing.")
                    }
                }
                StoredOxygenDetails(windows: windows)
                DisclosureGroup("Optical source flags") {
                    LabeledContent("Neither flag", value: String(p.sourceBits[0]))
                    LabeledContent("Selection only", value: String(p.sourceBits[1]))
                    LabeledContent("Retained only", value: String(p.sourceBits[2]))
                    LabeledContent("Both flags", value: String(p.sourceBits[3]))
                    Text("A flag can persist after a source changes. It can’t identify the light wavelength.")
                }
            }
            Text("The band may repeat a cached result. The band can also report 98 when an input average is zero. No oxygen percentage is confirmed.")
        case .hrv, .respiratoryRate:
            if p.summaries > 0 {
                LabeledContent("Stored summaries with a pulse code", value: String(p.storedPulse.rates))
                pulseComparison(p.storedPulse)
                let runs = p.storedIntervals
                DisclosureGroup("Stored interval continuity") {
                    LabeledContent("Missing interval slots", value: String(runs.missingSlots))
                    LabeledContent("Repeated interval lists", value: String(runs.repeats))
                    LabeledContent("Breaks on the same route", value: String(runs.breaks))
                    if runs.breaks > 0 {
                        LabeledContent("Index jumps", value: String(runs.indexGaps))
                        LabeledContent("Band clock jumps", value: String(runs.timeGaps))
                        LabeledContent("Repeated or reversed index or time", value: String(runs.nonadvancing))
                        Text("A break can have several causes. A clock jump alone doesn’t prove a lost packet.")
                    }
                    LabeledContent("Longest run of screened reports", value: String(runs.longestReports))
                    if runs.longestReports > 1 {
                        LabeledContent("Interval fields in run", value: String(runs.longestFields))
                        LabeledContent("Band clock span", value: "\(runs.longestReports - 1) s")
                        LabeledContent("Interval sum after first report", value: "\(runs.summedMilliseconds) ms")
                        LabeledContent("Spread of timing differences", value: "\(runs.residualSpan) ms")
                        Text("Assuming milliseconds, Froop compares the running interval sum with the band clock. The spread includes timing differences that later cancel out.")
                    }
                    Text("Missing, repeated or excluded fields interrupt the comparison. Equal lists can occur naturally. These checks cannot confirm individual beats.")
                }
            }
            if p.pulsePackets > 0 {
                pulseWear(p)
                pulseComparison(p.livePulse)
                let neighbors = p.pulseNeighbors
                let paired = neighbors.before + neighbors.after
                if paired + neighbors.ambiguous + neighbors.unmatched > 0 {
                    DisclosureGroup("When heart readings arrived") {
                        LabeledContent("Before the pulse report", value: String(neighbors.before))
                        LabeledContent("After the pulse report", value: String(neighbors.after))
                        LabeledContent("Ambiguous", value: String(neighbors.ambiguous))
                        LabeledContent("No usable match", value: String(neighbors.unmatched))
                        if paired > 0 {
                            LabeledContent("Same heart rate", value: "\(neighbors.rateMatches) of \(paired)")
                        if neighbors.compared > 0 {
                                LabeledContent("Same interval list", value: "\(neighbors.wordMatches) of \(neighbors.compared)")
                        }
                            LabeledContent("Both lists empty", value: String(neighbors.bothEmpty))
                            LabeledContent("One list empty", value: String(neighbors.oneEmpty))
                        }
                        Text("When the band reports being worn, Froop looks for one heart reading within half a second of each pulse report. Matching readings may come from the same beats.")
                    }
                }
                let clock = p.liveClock
                if clock.longestReports > 1 {
                    DisclosureGroup("Beat timing and the band clock") {
                        LabeledContent("Consecutive reports", value: String(clock.longestReports))
                        LabeledContent("Time on the band", value: String(format: "%.3f s", clock.duration))
                        ForEach([1000, 1024], id: \.self) { scale in
                            LabeledContent("At \(scale) units per second", value: String(format: "%.3f s", Double(clock.units) / Double(scale)))
                        }
                        Text("Both estimates use the same stretch of live readings. Similar times can’t confirm the unit or rule out missing beats.")
                    }
                }
            }
            let matches = p.pulseMatches
            if matches.pairs + matches.ambiguous + matches.liveOnly + matches.storedOnly > 0 {
                DisclosureGroup("Live and stored pulse comparison") {
                    LabeledContent("Live only", value: String(matches.liveOnly))
                    LabeledContent("Stored only", value: String(matches.storedOnly))
                    if matches.phaseOnlySeconds > 0 {
                        LabeledContent("Same second, different times", value: "\(matches.phaseOnlySeconds) s")
                    }
                    LabeledContent("Unique timestamp pairs", value: String(matches.pairs))
                    LabeledContent("Ambiguous timestamps excluded", value: String(matches.ambiguous))
                    if matches.pairs > 0 {
                        LabeledContent("Matching rate fields", value: String(matches.rateMatches))
                        LabeledContent("Matching interval counts", value: String(matches.countMatches))
                        LabeledContent("Matching nonempty lists", value: "\(matches.wordMatches) of \(matches.withWords)")
                        Text("These reports share a band timestamp and recording channel. The comparison includes raw zeros. Matching fields don’t confirm individual beats.")
                    } else {
                        Text("No readings could be compared. Each pair needs the same exact band time and channel within one recording.")
                    }
                }
            }
            if p.storedPulse.compared + p.livePulse.compared > 0 {
                Text("Each comparison uses the pulse code and mean interval in the same packet, assuming milliseconds as suggested by firmware 50.41. The band may calculate pulse another way.")
            }
            if p.quietSpanCount > 0 {
                LabeledContent("Quiet optical periods", value: String(p.quietSpanCount))
                LabeledContent("Longest run of interval fields", value: String(p.quietIntervals.longest))
                LabeledContent("Runs with at least 16 fields", value: String(p.quietIntervals.eligible))
                Text("These heart reports arrived during low movement. The counts describe data coverage and don’t establish HRV.")
            }
            Text("The band may skip or limit beat intervals. These packets can’t establish a continuous beat sequence.")
        case .ecg:
            electricalReports("Live ECG", p.liveECG)
            electricalReports("Stored ECG", p.storedECG)
            if p.storedECG.raw > 0 && p.liveECG.filtered > 0 {
                DisclosureGroup("Raw and filtered timing · experimental") {
                    let alignment = p.ecgAlignment
                    LabeledContent("Matched blocks", value: String(alignment.blocks))
                    LabeledContent("Paired code positions", value: String(alignment.blocks * 100))
                    if let mean = alignment.meanCorrelation {
                        LabeledContent("Mean within-block correlation", value: mean.formatted(.number.precision(.fractionLength(3))))
                    }
                    if alignment.withheld > 0 {
                        LabeledContent("Segments withheld", value: String(alignment.withheld))
                    }
                    Text("Froop compares stored raw and live filtered blocks by band header, without checking delivery latency. The proposed 132-position shift needs the preceding raw packet. Froop applies no additional filtering. Nearby shifts can score similarly, so correlation alone can’t establish delay, voltage or rhythm.")
                }
            }
            Text("Counts cover decoded packets with samples. Live packets can repeat. These counts don’t establish a complete ECG or a rhythm result.")
        case .steps:
            storedActivity(p)
            if p.summaries > 0 {
                LabeledContent("Stored motion counter reports", value: String(p.storedCounterReports))
                if let rise = p.storedCounterChange {
                    LabeledContent("Stored counter change", value: "+\(rise)")
                }
                Text("The counter layout comes from firmware 50.41. Stored and live changes can overlap.")
            }
            if p.researchSteps > 0 {
                LabeledContent("R22 packets with step fields", value: String(p.researchSteps))
                LabeledContent("With cadence fields", value: String(p.researchCadence))
                Text("These fields are excluded from step totals.")
            }
            LabeledContent("Live step reports", value: String(p.stepPackets))
            if let rise = p.counterChange {
                LabeledContent("Counter change", value: "+\(rise)")
            }
            Text("The counter can reset or miss short walks. A change during a check isn’t a daily total.")
        case .autoDetection, .sleepDetection:
            storedActivity(p)
            if case .sleepDetection = feature, p.summaries > 0 {
                LabeledContent("Stored summaries", value: String(p.summaries))
                LabeledContent("With a sleep flag", value: String(p.storedSleepFlags))
                Text("Firmware 50.41 uses this code for sleep. A flag can’t establish sleep duration or stages.")
            }
            if p.pulsePackets > 0 { pulseWear(p) }
            if p.wearEvents > 0 { LabeledContent("Wear events", value: String(p.wearEvents)) }
            if p.storedMotion > 0 {
                LabeledContent("Stored R21 motion packets", value: String(p.storedMotion))
                LabeledContent("Partial packets", value: String(p.partialMotion))
                LabeledContent("Packets at axis limits", value: String(p.clippedMotion))
                LabeledContent("Off-grid timestamps", value: String(p.offGridMotion))
                Text("These checks can overlap. Stored packets are excluded from live detection.")
            }
            if p.researchMotion > 0 {
                LabeledContent("Stored R22 acceleration packets", value: String(p.researchMotion))
                LabeledContent("Three-axis samples", value: String(p.researchVectors))
                LabeledContent("Axis codes at limits", value: String(p.researchRails))
                Text("These packets contain acceleration without rotation. Their sampling rate and units remain unverified.")
            }
            LabeledContent("Live motion packets", value: String(p.motionPackets))
            LabeledContent("Five-second motion windows", value: String(p.motionWindows))
            if p.pulsePackets > 0 && p.motionPackets > 0 {
                LabeledContent("Windows matched by band timestamps", value: String(p.sourceWindows))
                if let mean = p.matchedMeanBPM {
                    LabeledContent("Mean pulse in matched windows", value: mean.formatted(.number.precision(.fractionLength(1))) + " bpm")
                    Text("Packet timestamps agree within each second. The exact timing of individual motion samples is unknown.")
                }
            }
            LabeledContent("Windows matched by phone arrival", value: String(p.pulseBrackets))
            LabeledContent("All five heart reports confirm contact", value: String(p.contactWindows))
            if let variation = p.peakVariationG, let rotation = p.peakRotationDPS {
                LabeledContent("Peak acceleration variation", value: variation.formatted(.number.precision(.fractionLength(3))) + " g")
                LabeledContent("Peak rotation RMS", value: rotation.formatted(.number.precision(.fractionLength(1))) + " °/s")
                Text("These estimates use provisional sensor scales. The phone can receive signals together even when the band sampled them at different times.")
            } else {
                Text("Motion analysis needs a full minute of consistent signals after startup.")
            }
            Text("Missing contact flags are unknown. Receipt timing alone can’t confirm a workout or sleep.")
        case .bloodPressure:
            opticalMotion(p)
            Text("Light signals still need a verified channel assignment and timing.")
        default: EmptyView()
        }
    }
}

struct BeatStretchNote: View {
    let summary: WindowCoverage.Summary

    private func length(_ span: DateInterval) -> String {
        span.duration < 1 ? "<1 sec" : Duration.seconds(Int(span.duration))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], maximumUnitCount: 2))
    }

    var body: some View {
        if let seconds = summary.checkedIntervalSeconds, seconds > 0 {
            Group {
                if summary.overlap {
                    Text("Recordings overlap, so we can’t tell how long beat timing stayed continuous.")
                } else if let span = summary.longestIntervalDelivery {
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Longest stretch", value: length(span))
                        if let confirmed = summary.longestBeatStretch {
                            LabeledContent("Longest with skin contact", value: length(confirmed))
                            let checks = summary.beatChecks
                            if checks.disagreed > 0 {
                                let issue = checks.durationMismatch == 0 ? "Beat count mismatch"
                                    : checks.countMismatch == 0 ? "Beat duration mismatch" : "Beat count or duration mismatch"
                                LabeledContent(issue, value: "\(checks.disagreed) of \(checks.checked) checks")
                                if checks.durationMismatch == 0 {
                                    Text("The number of beats didn’t match your recorded heart rate.")
                                } else if checks.countMismatch == 0 {
                                    Text("The time between beats didn’t add up to the recording time.")
                                } else {
                                    Text("We found differences in both the beat count and the time between beats.")
                                }
                            } else if checks.checked > 0 {
                                Text("Beat timing lined up with your heart rate, but we still can’t verify each beat for HRV.")
                            } else {
                                Text("We need a full minute of uninterrupted beat readings with skin contact to check timing.")
                            }
                        } else {
                            Text("We couldn’t confirm skin contact for a continuous stretch.")
                        }
                    }
                } else {
                    Text("Too few distinct readings to show a continuous stretch.")
                }
            }
            .font(.footnote).foregroundStyle(Palette.secondaryText)
        }
    }
}

private struct BandWindowCoverageView: View {
    let database: LiveDatabase
    let interval: DateInterval
    let includeIntervals: Bool
    @State private var coverage: WindowCoverage.Summary?
    @State private var compareClocks = false
    @State private var clocks: SensorReview.PulseNeighbors.ClockReview?
    @State private var clockFailed = false
    @State private var failed = false
    @State private var retry = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Your recording").font(.subheadline.weight(.semibold))
                Spacer()
                Label("iPhone", systemImage: "iphone").font(.caption).foregroundStyle(Palette.secondaryText)
            }
            Text(interval.start.formatted(date: .abbreviated, time: .shortened) + " – " +
                 interval.end.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(Palette.secondaryText)
            if failed {
                Text("Couldn’t read the saved recordings.")
                Button("Try again") { retry.toggle() }.frame(minHeight: 44)
            } else if let coverage {
                LabeledContent("Heart rate recorded", value: NightWindow.duration(coverage.seconds))
                if includeIntervals {
                    LabeledContent("Time with beat intervals", value: coverage.checkedIntervalSeconds.map(NightWindow.duration) ?? "Unavailable")
                }
                LabeledContent("Time without readings", value: NightWindow.duration(coverage.missing))
                if includeIntervals { BeatStretchNote(summary: coverage) }
                if !coverage.beatSpans.isEmpty {
                    DisclosureGroup("Compare recording clocks", isExpanded: $compareClocks) {
                        if compareClocks {
                            if let clocks {
                                VStack(alignment: .leading, spacing: 6) {
                                    LabeledContent("Matching durations", value: "\(clocks.matched) of \(clocks.total)")
                                    if clocks.drift > 0 {
                                        LabeledContent("More than a second apart", value: String(clocks.drift))
                                    }
                                    if clocks.different > 0 {
                                        LabeledContent("Different heart readings", value: String(clocks.different))
                                    }
                                    if clocks.ambiguous > 0 {
                                        LabeledContent("More than one possible match", value: String(clocks.ambiguous))
                                    }
                                    if clocks.incomplete > 0 {
                                        LabeledContent("Incomplete recordings", value: String(clocks.incomplete))
                                    }
                                    Text(clocks.matched + clocks.drift == 0
                                         ? "We couldn’t pair a full minute of heart readings. There’s no way to compare the clocks yet."
                                         : "We compared elapsed time only where the heart readings matched for a full minute. This doesn’t verify each beat.")
                                }
                            } else if clockFailed {
                                Button("Couldn’t compare readings. Try again") { clockFailed = false }
                            } else {
                                ProgressView("Checking saved band readings…")
                                    .task {
                                        let matches = try? await database.sensorWindow(in: interval, checking: coverage.beatSpans)
                                            .pulseNeighbors.clocks
                                        guard !Task.isCancelled else { return }
                                        clocks = matches
                                        clockFailed = matches == nil
                                    }
                            }
                        }
                    }
                }
            } else {
                ProgressView("Checking recordings…")
            }
        }
        .font(.footnote).monospacedDigit().precisionPanel().privacySensitive()
        .task(id: retry) {
            failed = false
            let result = includeIntervals ? try? await database.overnightCoverage(in: interval)
                : try? await database.windowCoverage(in: interval, includeIntervals: false)
            guard !Task.isCancelled else { return }
            coverage = result
            failed = result == nil
        }
    }
}

struct FeaturePage<Content: View>: View {
    let title: String
    let context: FeatureContext
    let content: Content
    let calibration: CalibrationTimeline.Feature?
    @Environment(\.calibrationFeature) private var rowFeature

    init(_ title: String, context: FeatureContext, calibration: CalibrationTimeline.Feature? = nil,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.context = context
        self.content = content()
        self.calibration = calibration
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PrecisionLayout.sectionGap) {
                content.environment(\.calibrationFeature, nil)
                if let feature = calibration ?? rowFeature {
                    FeatureExplanation(feature: feature)
                    if !context.sample, let route = feature.measurementRoute {
                        MeasurementSourceNote(route: route)
                    }
                    if feature != .recoveryCalendar {
                        RecordedBandInputs(feature: feature, context: context)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PrecisionLayout.margin).padding(.top, 12).padding(.bottom, PrecisionLayout.dockClearance)
        }
        .scrollDismissesKeyboard(.interactively)
        .background { LifeBackdrop() }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(title)
        .toolbar {
            if let feature = calibration ?? rowFeature {
                ToolbarItem(placement: .topBarTrailing) {
                    CalibrationLink(feature: feature, day: context.day, compact: true)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                if context.sample {
                    Label("Sample data", systemImage: "flask").foregroundStyle(Palette.stress)
                } else {
                    switch calibration ?? rowFeature {
                    case .autoDetection, .classification, .restingHeartRate, .hrv, .respiratoryRate, .skinTemperature, .bloodOxygen, .steps, .recovery, .recoveryCalendar, .sleepStages, .stress, .stressSummary:
                        EmptyView()
                    default:
                        Text("Preview only · Changes won’t be saved").foregroundStyle(Palette.secondaryText)
                    }
                }
                Spacer()
                Text(context.day, format: .dateTime.month().day().year()).foregroundStyle(Palette.secondaryText)
            }
            .font(.caption.weight(.medium)).padding(.horizontal, PrecisionLayout.margin)
            .padding(.vertical, 5).background(Palette.upper.opacity(0.84).background(Palette.night))
        }
        .privacySensitive()
    }
}

enum FeatureSection: String, CaseIterable {
    case today = "Daily tools", activity = "Training tools", sleep = "Sleep analysis"
    case health = "Health insights", more = "Account & services"

    var icon: String {
        switch self {
        case .today: "list.bullet.clipboard"
        case .activity: "figure.strengthtraining.traditional"
        case .sleep: "moon.stars.fill"
        case .health: "heart.text.square"
        case .more: "person.crop.circle"
        }
    }

    var tint: Color {
        switch self {
        case .sleep: Palette.sleep
        case .activity: Palette.activity
        default: Palette.action
        }
    }

    @ViewBuilder func rows(_ context: FeatureContext) -> some View {
        switch self {
        case .today: TodayFeatures(context: context)
        case .activity: ActivityFeatures(context: context)
        case .sleep: SleepFeatures(context: context)
        case .health: HealthFeatures(context: context)
        case .more: MoreFeatures(context: context)
        }
    }
}

struct FeatureLink: View {
    let section: FeatureSection
    let detail: String
    let context: FeatureContext

    init(_ section: FeatureSection, _ detail: String, day: Date = .now) {
        self.section = section
        self.detail = detail
        self.context = FeatureContext(day: day)
    }

    var body: some View {
        NavigationLink {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(context.sample ? "Sample data · Preview only" : section == .activity ? "Review suggested workouts before saving. Other tools are previews." : "Explore upcoming tools. Changes stay in the preview.")
                        .font(.footnote).foregroundStyle(Palette.secondaryText)
                    section.rows(context)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PrecisionLayout.margin).padding(.top, 12).padding(.bottom, PrecisionLayout.dockClearance)
            }
            .background { LifeBackdrop() }
            .navigationTitle(section.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .tint(section.tint)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: section.icon).font(.title3).foregroundStyle(section.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(section.rawValue).font(.headline)
                    Text(detail).font(.footnote).foregroundStyle(Palette.secondaryText)
                }
                Spacer(minLength: 0)
                // Activity uses a List, which supplies its own disclosure indicator.
                if section != .activity {
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Palette.secondaryText)
                }
            }
            .multilineTextAlignment(.leading).precisionPanel()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("explore.\(section)")
    }
}

struct ScoreRing: View {
    let value: Int
    let tint: Color
    var showsScale = false

    var body: some View {
        if (0...100).contains(value) {
            ZStack {
                let width: CGFloat = showsScale ? 5 : 9
                Circle().stroke(Palette.upper, lineWidth: width)
                Circle().trim(from: 0, to: CGFloat(value) / 100)
                    .stroke(tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if showsScale {
                    Canvas { context, size in
                        let radius = size.width / 2
                        context.translateBy(x: radius, y: radius)
                        for index in 0..<100 {
                            let tick = CGRect(x: -0.65, y: 7 - radius, width: 1.3, height: index.isMultiple(of: 5) ? 5 : 2)
                            context.fill(Path(tick), with: .color(tint.opacity(index < value ? 0.9 : 0.2)))
                            context.rotate(by: .degrees(3.6))
                        }
                    }.accessibilityHidden(true)
                }
                PrecisionValue(value: "\(value)", unit: "%", size: 30)
            }.frame(width: 104, height: 104).padding(5)
        } else {
            Text("Score unavailable").font(.subheadline)
        }
    }
}

extension View {
    /// Keep a tapped time selected, while allowing vertical scrolling over the plot.
    func inspectTime<Value: Plottable>(_ cursor: Binding<Value?>) -> some View {
        chartXSelection(value: cursor)
            .chartGesture { proxy in
                SpatialTapGesture().onEnded { proxy.selectXValue(at: $0.location.x) }
                    .simultaneously(with: DragGesture(minimumDistance: 24).onChanged { drag in
                        if abs(drag.translation.width) > abs(drag.translation.height) {
                            proxy.selectXValue(at: drag.location.x)
                        }
                    })
            }
    }
}
