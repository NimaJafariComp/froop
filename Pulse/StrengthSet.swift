import Foundation

/// Manually logged total external weight per repetition, in thousandths of the selected unit.
struct StrengthSet: Identifiable, Equatable, Codable {
    enum Unit: String, Codable, CaseIterable {
        case kg, lb, bodyweight

        var title: String { self == .bodyweight ? "Bodyweight" : rawValue }
    }

    private(set) var id: UUID
    let exercise: String
    let reps: Int
    let unit: Unit
    private let thousandths: Int?
    var key: String { exercise.lowercased() }

    init?(id: UUID = UUID(), exercise: String, reps: String, unit: Unit, weight: String, locale: Locale = .current) {
        self.id = id
        self.exercise = exercise.trimmingCharacters(in: .whitespacesAndNewlines)
        func digits(_ text: String) -> String? {
            guard !text.isEmpty, text.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains) else { return nil }
            return text.compactMap(\.wholeNumberValue).map(String.init).joined()
        }
        guard let number = digits(reps), let count = Int(number) else { return nil }
        self.reps = count
        self.unit = unit
        if unit == .bodyweight {
            guard weight.isEmpty else { return nil }
            thousandths = nil
        } else {
            let parts = weight.components(separatedBy: locale.decimalSeparator ?? ".")
            guard parts.count <= 2, parts[0].count <= 5, let whole = digits(parts[0]),
                  let fraction = parts.count == 2 ? digits(parts[1]) : "", fraction.count <= 3 else { return nil }
            thousandths = Int(whole + fraction.padding(toLength: 3, withPad: "0", startingAt: 0))
        }
        guard valid else { return nil }
    }

    var valid: Bool {
        guard !exercise.isEmpty, exercise.utf8.count <= 256,
              exercise == exercise.trimmingCharacters(in: .whitespacesAndNewlines),
              exercise.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              (1...9999).contains(reps) else { return false }
        return unit == .bodyweight ? thousandths == nil : (1...99_999_999).contains(thousandths ?? 0)
    }

    static func valid(_ sets: [Self]) -> Bool {
        sets.allSatisfy(\.valid) && Set(sets.map(\.id)).count == sets.count
    }

    func repeated() -> Self {
        var copy = self
        copy.id = UUID()
        return copy
    }

    var weight: Decimal? { thousandths.map { Decimal($0) / 1000 } }

    var kilograms: Decimal? {
        guard let weight else { return nil }
        return unit == .lb ? weight * 45_359_237 / 100_000_000 : weight
    }
}

struct StrengthTotals {
    let setCount: Int
    private(set) var reps = 0
    private(set) var bodyweightReps = 0
    private(set) var bestBodyweight = 0
    private(set) var heaviest: Decimal?
    private(set) var volume: Decimal = 0

    init(_ sets: [StrengthSet]) {
        setCount = sets.count
        for set in sets {
            reps += set.reps
            if let kg = set.kilograms {
                heaviest = max(heaviest ?? 0, kg)
                volume += kg * Decimal(set.reps)
            } else {
                bodyweightReps += set.reps
                bestBodyweight = max(bestBodyweight, set.reps)
            }
        }
    }
}

struct StrengthHistory {
    struct Session: Identifiable {
        let id: Date
        let sets: [StrengthSet]
    }

    let sessions: [Session]
    let totals: StrengthTotals

    init(key: String, records: [RunRecord]) {
        sessions = records.compactMap { record in
            guard let sets = record.strengthSets?.filter({ $0.key == key }), !sets.isEmpty else { return nil }
            return Session(id: record.start, sets: sets)
        }
        totals = StrengthTotals(sessions.flatMap(\.sets))
    }
}
