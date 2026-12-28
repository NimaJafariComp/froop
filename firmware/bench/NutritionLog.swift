import Foundation

// B279 · F66. Rebuild one Journal day from a single wearer's scoped partner records.
struct NutritionLog {
    enum Nutrient: String, CaseIterable {
        case energy, protein, carbohydrates, fat, fiber, addedSugar, sodium, magnesium, calcium
    }

    enum Quantity: Equatable {
        case kcal(Double), kJ(Double), grams(Double), mg(Double)

        func normalized(for nutrient: Nutrient) -> Double? {
            switch self {
            case .kcal(let value): nutrient == .energy ? value : nil
            case .kJ(let value): nutrient == .energy ? value / 4.184 : nil
            case .grams(let value): nutrient == .energy ? nil : value
            case .mg(let value): nutrient == .energy ? nil : value / 1000
            }
        }
    }

    struct ID: Hashable {
        let source: String
        let record: UUID
    }

    struct Entry: Equatable {
        var occurred: Date
        var zone: TimeZone
        var servings: Double
        var perServing: [Nutrient: Quantity]
    }

    struct Revision {
        let id: ID
        var number: Int
        var received: Date
        var entry: Entry? // Complete replacement. A nil entry removes the source record.
    }

    let progress: CalibrationTimeline.Progress
    let entries: [ID: Entry]
    let reported: [Nutrient: Double] // kcal for energy, grams for mass. Only reported portions count.
    let habit: JournalReview.Response?

    func missingEntries(for nutrient: Nutrient) -> Int {
        entries.values.filter { $0.perServing[nutrient] == nil }.count
    }

    init?(_ records: [Revision], on date: Date, calendar: Calendar, asOf: Date,
          grants: [String: ServiceGrant], evidence: CalibrationTimeline.Evidence = .unverified,
          habit: (JournalReview, BehaviorJournal.Question)? = nil) {
        guard date > .distantPast, date < .distantFuture, asOf > .distantPast, asOf < .distantFuture else { return nil }
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        let day = civil.dateComponents([.year, .month, .day], from: date)
        self.habit = habit.map { $0.0.response(for: $0.1, on: date, calendar: calendar) }

        var allowed = [String: Set<Nutrient>]()
        for (source, grant) in grants where !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let nutrients = Nutrient.allCases.filter {
                grant.access(for: source, scope: $0.rawValue, at: asOf) != nil
            }
            if !nutrients.isEmpty { allowed[source] = Set(nutrients) }
        }

        var entries = [ID: Entry]()
        var reported = [Nutrient: Double]()
        let eligible = records.filter { record in
            evidence == .available && allowed[record.id.source] != nil && record.received <= asOf
        }
        // Resolve edits before selecting the day so moving or deleting a meal retracts old totals.
        for (id, versions) in Dictionary(grouping: eligible, by: \.id) {
            guard let newest = versions.map(\.number).max(), newest >= 0,
                  let scopes = allowed[id.source], let grant = grants[id.source] else { return nil }
            // An old payload cannot reappear on retry after a later edit or deletion.
            let latestVersions = versions.filter { $0.number == newest }
            guard let latest = latestVersions.first(where: { $0.received >= grant.issued }) else { continue }
            guard latestVersions.allSatisfy({ ($0.entry == nil) == (latest.entry == nil) }) else { return nil }
            func permitted(_ revision: Revision) -> Entry? {
                guard var entry = revision.entry else { return nil }
                entry.perServing = entry.perServing.filter { scopes.contains($0.key) }
                return entry.perServing.isEmpty ? nil : entry
            }
            let current = permitted(latest)
            for edit in latestVersions where edit.received >= grant.issued {
                guard permitted(edit) == current else { return nil }
                if let current, !(current.occurred > .distantPast && current.occurred <= edit.received) { return nil }
            }
            guard let entry = current else { continue }
            civil.timeZone = entry.zone
            guard civil.dateComponents([.year, .month, .day], from: entry.occurred) == day else { continue }
            guard entry.servings.isFinite, entry.servings > 0 else { return nil }
            for (nutrient, quantity) in entry.perServing {
                guard let value = quantity.normalized(for: nutrient), value >= 0 else { return nil }
                let total = (reported[nutrient] ?? 0) + value * entry.servings
                guard total.isFinite else { return nil }
                reported[nutrient] = total
            }
            entries[id] = entry
        }

        var setup = CalibrationTimeline.Setup()
        if !allowed.isEmpty { setup.confirmed[.nutrition] = [.partnerApproval] }
        if !entries.isEmpty { setup.confirmed[.nutrition, default: []].insert(.acceptedSample) }
        let timeline = CalibrationTimeline(asOf: asOf, calendar: calendar)
        progress = timeline.progress(for: .nutrition, evidence: evidence, setup: setup)
        self.entries = progress.canShowResult ? entries : [:]
        self.reported = progress.canShowResult ? reported : [:]
    }
}
