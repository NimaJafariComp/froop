import Charts
import HealthKit
import SwiftUI

private extension HealthMetric {
    var quantity: (HKQuantityTypeIdentifier, HKUnit) {
        switch self {
        case .resting: (.restingHeartRate, .count().unitDivided(by: .minute()))
        case .variability: (.heartRateVariabilitySDNN, .secondUnit(with: .milli))
        case .respiration: (.respiratoryRate, .count().unitDivided(by: .minute()))
        case .oxygen: (.oxygenSaturation, .percent())
        case .mass: (.bodyMass, .gramUnit(with: .kilo))
        case .lean: (.leanBodyMass, .gramUnit(with: .kilo))
        case .fat: (.bodyFatPercentage, .percent())
        }
    }
}

struct TrendsView: View {
    private struct Reading: Identifiable {
        let id: UUID
        let date: Date
        let value: Double
        let source: HealthSource
    }

    @Environment(\.scenePhase) private var phase
    @State private var metric: HealthMetric
    @State private var samples: [Reading] = []
    @State private var selected = ""
    @State private var status = ""
    @State private var request: Task<Void, Never>?

    init(metric: HealthMetric = .resting) {
        _metric = State(initialValue: metric)
    }

    var body: some View {
        let sources = HealthSource.choices(samples.map(\.source))
        let readings = samples.filter { $0.source.id == selected }
        List {
            Section {
                Picker("Metric", selection: $metric) {
                    ForEach(HealthMetric.allCases, id: \.self) { Text($0.rawValue) }
                }
                Button("Read from Apple Health", action: load)
                    .disabled(request != nil)
                if sources.count > 1 {
                    Picker("Source", selection: $selected) {
                        ForEach(sources) { source in
                            Text(source.name).tag(source.id)
                        }
                    }
                }
            } footer: {
                Text("One metric and source at a time. The most recent source is selected first. Missing periods stay empty.")
            }
            if let last = readings.first {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(metric.rawValue).font(.headline).foregroundStyle(Palette.mint)
                        Text("\(last.value, format: .number.precision(.fractionLength(0...2))) \(metric.unitLabel)")
                            .font(.largeTitle.bold().monospacedDigit())
                        Text(last.date.formatted()).font(.subheadline)
                        if readings.count > 1, let first = readings.last {
                            Chart(readings) { point in
                                PointMark(x: .value("Time", point.date),
                                          y: .value(metric.unitLabel, point.value))
                                .foregroundStyle(Palette.mint)
                            }
                            .chartXAxis(.hidden)
                            .chartYAxis(.hidden)
                            .chartYScale(domain: .automatic(includesZero: false))
                            .frame(height: 100)
                            .accessibilityLabel(metric.rawValue)
                            HStack {
                                Text(first.date, format: .dateTime.month().day().hour().minute())
                                Spacer()
                                Text("Latest")
                            }
                            .font(.caption)
                        }
                        Text("From \(sources.first { $0.id == selected }?.name ?? last.source.name)").font(.subheadline)
                    }
                    .padding(.vertical, 10)
                    .foregroundStyle(.white)
                    .listRowBackground(Palette.forest)
                } footer: {
                    Text("Up to 100 recent samples from the past 30 days. Each point is a recorded value.")
                }
            }
            if !status.isEmpty {
                Section {
                    if request != nil { ProgressView() }
                    Text(status).font(.subheadline)
                    Button("Clear preview", action: clear)
                }
            }
            ForEach(readings) { reading in
                LabeledContent(reading.date.formatted()) {
                    Text("\(reading.value, format: .number.precision(.fractionLength(0...2))) \(metric.unitLabel)")
                        .monospacedDigit()
                }
            }
        }
        .navigationTitle("Health trends")
        .onChange(of: metric) { _, _ in clear() }
        .onChange(of: phase) { _, next in if next == .background { clear() } }
        .onDisappear(perform: clear)
    }

    private func clear() {
        request?.cancel()
        request = nil
        status = ""
        samples = []
        selected = ""
    }

    private func load() {
        clear()
        guard HKHealthStore.isHealthDataAvailable() else {
            status = "Apple Health is unavailable on this device."
            return
        }
        let chosen = metric
        status = "Checking Apple Health…"
        request = Task { @MainActor in
            guard !Task.isCancelled else { return }
            let store = HKHealthStore()
            let (identifier, unit) = chosen.quantity
            let type = HKQuantityType(identifier)
            do {
                try await store.requestAuthorization(toShare: [], read: [type])
                try Task.checkCancellation()
                let now = Date.now
                let period = HKQuery.predicateForSamples(withStart: now.addingTimeInterval(-30 * 86400),
                                                        end: now, options: [.strictStartDate, .strictEndDate])
                let sources = try await HKSourceQueryDescriptor(
                    predicate: .quantitySample(type: type, predicate: period)
                ).result(for: store)
                try Task.checkCancellation()
                // Apply the display limit to each source so frequent samples cannot hide another app.
                var samples: [HKQuantitySample] = []
                for source in sources {
                    let filter = NSCompoundPredicate(andPredicateWithSubpredicates: [
                        period, HKQuery.predicateForObjects(from: source)
                    ])
                    let rows = try await HKSampleQueryDescriptor(
                        predicates: [.quantitySample(type: type, predicate: filter)],
                        sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 100
                    ).result(for: store)
                    try Task.checkCancellation()
                    samples.append(contentsOf: rows)
                }
                self.samples = samples.compactMap { sample -> Reading? in
                    guard sample.quantity.is(compatibleWith: unit),
                          let value = chosen.displayValue(sample.quantity.doubleValue(for: unit)) else { return nil }
                    let source = sample.sourceRevision.source
                    return Reading(id: sample.uuid, date: sample.endDate, value: value,
                                   source: HealthSource(id: source.bundleIdentifier, name: source.name))
                }.sorted { ($0.date, $0.source.id) > ($1.date, $1.source.id) }
                selected = self.samples.first?.source.id ?? ""
                status = self.samples.isEmpty ? "No matching readings are visible. Access may be limited." :
                    "Read only. Leaving the screen clears this preview."
            } catch {
                guard !Task.isCancelled else { return }
                status = "Couldn’t load readings. Check Apple Health access and unlock your phone."
            }
            request = nil
        }
    }
}
