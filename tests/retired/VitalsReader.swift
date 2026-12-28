import Foundation
import HealthKit
import Observation

@MainActor @Observable
final class VitalsReader {
    enum Category { case pressure, ecg }

    struct Pressure: Identifiable {
        let id: UUID
        let date: Date
        let source: String
        let systolic: Double
        let diastolic: Double
    }

    struct ECG: Identifiable {
        let id: UUID
        let date: Date
        let source: String
        let duration: TimeInterval
    }

    private var request: Task<Void, Never>?
    private(set) var pressures: [Pressure] = []
    private(set) var ecgs: [ECG] = []
    private(set) var status = ""
    var loading: Bool { request != nil }

    func clear() {
        request?.cancel()
        request = nil
        pressures = []
        ecgs = []
        status = ""
    }

    func load(_ category: Category) {
        guard !loading else { return }
        clear()
        guard HKHealthStore.isHealthDataAvailable() else {
            status = "Apple Health is unavailable on this device."
            return
        }
        status = "Checking Apple Health…"
        request = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let store = HKHealthStore()
            let read: Set<HKObjectType>
            switch category {
            case .pressure:
                read = [HKQuantityType(.bloodPressureSystolic), HKQuantityType(.bloodPressureDiastolic)]
            case .ecg:
                read = [.electrocardiogramType()]
            }
            do {
                try await store.requestAuthorization(toShare: [], read: read)
                try Task.checkCancellation()
                let end = Date.now
                let start = end.addingTimeInterval(-30 * 24 * 3600)
                let period = HKQuery.predicateForSamples(withStart: start, end: end,
                                                        options: [.strictStartDate, .strictEndDate])
                switch category {
                case .pressure:
                    let records = try await HKSampleQueryDescriptor(
                        predicates: [.correlation(type: HKCorrelationType(.bloodPressure), predicate: period)],
                        sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)]
                    ).result(for: store)
                    try Task.checkCancellation()
                    self?.pressures = records.compactMap(Self.pressure)
                case .ecg:
                    let records = try await HKSampleQueryDescriptor(
                        predicates: [.electrocardiogram(period)],
                        sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)]
                    ).result(for: store)
                    try Task.checkCancellation()
                    self?.ecgs = records.compactMap { record in
                        let duration = record.endDate.timeIntervalSince(record.startDate)
                        guard duration.isFinite, duration > 0 else { return nil }
                        return ECG(id: record.uuid, date: record.startDate,
                                   source: record.sourceRevision.source.name, duration: duration)
                    }
                }
                self?.status = "Missing records can mean there’s no matching data or read access is limited."
            } catch {
                guard !Task.isCancelled else { return }
                self?.status = "Couldn’t read Apple Health. Unlock your iPhone and check Health access."
            }
            self?.request = nil
        }
    }

    private static func pressure(_ record: HKCorrelation) -> Pressure? {
        // Never pair separate samples by proximity in time.
        func value(_ type: HKQuantityTypeIdentifier) -> Double? {
            let samples = record.objects(for: HKQuantityType(type))
            guard samples.count == 1, let sample = samples.first as? HKQuantitySample,
                  sample.quantity.is(compatibleWith: .millimeterOfMercury()) else { return nil }
            let pressure = sample.quantity.doubleValue(for: .millimeterOfMercury())
            return pressure.isFinite && pressure > 0 ? pressure : nil
        }
        guard record.objects.count == 2, record.startDate <= record.endDate,
              let systolic = value(.bloodPressureSystolic),
              let diastolic = value(.bloodPressureDiastolic) else { return nil }
        return Pressure(id: record.uuid, date: record.startDate, source: record.sourceRevision.source.name,
                        systolic: systolic, diastolic: diastolic)
    }
}
