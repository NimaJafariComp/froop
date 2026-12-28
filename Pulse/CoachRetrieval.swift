import Foundation
import SQLite3

// A request-scoped vector database. Only normalized sparse weights and offsets
// live in SQLite. The source records stay in the protected Froop archive.
enum CoachRetrieval {
    struct Passage: Sendable {
        let text: String
        var tags = ""
        var interval: DateInterval? = nil
    }

    private static let concepts: [String: String] = {
        let families = [
            "heart pulse bpm hr heartrate cardiac", "peak max maximum highest spike spikes",
            "minimum lowest min low", "sleep slept sleeping asleep bedtime rem deep nap nights night",
            "hrv rmssd variability intervals", "recovery readiness recovered recover",
            "strain load exertion intensity", "stress stressed", "step steps walking walk",
            "workout workouts training train activity exercise strength running run",
            "breathing respiration respiratory breaths", "oxygen spo2 saturation",
            "skin temp temperature", "ecg ekg electrical", "optical ppg light infrared",
            "motion movement acceleration accelerometer gyro gyroscope",
            "journal habits habit", "missing gaps coverage recorded", "battery charge"
        ]
        var mapping = [String: String]()
        for family in families {
            let words = family.components(separatedBy: " ")
            for word in words { mapping[word] = words[0] }
        }
        return mapping
    }()

    private static func terms(_ text: String) -> Set<String> {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "-" }
        return Set(words.compactMap { token -> String? in
            let word = String(token)
            if let concept = concepts[word] { return concept }
            if token.count == 10 && token.filter({ $0 == "-" }).count == 2 { return word }
            if ["today","yesterday","morning","afternoon","evening","overnight"].contains(word) { return word }
            return nil
        })
    }

    static func wantsSensors(_ query: String) -> Bool {
        !terms(query).isDisjoint(with: ["motion", "optical", "ecg"])
    }

    static func search(_ passages: [Passage], question: String) async throws -> [Passage] {
        try matches(passages, query: question)
    }

    static func matches(_ passages: [Passage], query: String, limit: Int = 12) throws -> [Passage] {
        guard limit > 0, !passages.isEmpty, !terms(query).isEmpty else { return [] }
        var handle: OpaquePointer?
        let status = sqlite3_open(":memory:", &handle)
        defer { sqlite3_close(handle) }
        let failure = CocoaError(.fileReadUnknown)
        guard status == SQLITE_OK, let db = handle,
              sqlite3_exec(db, "CREATE TABLE vectors(doc INTEGER, term TEXT, weight REAL, PRIMARY KEY(term,doc)) WITHOUT ROWID", nil, nil, nil) == SQLITE_OK else { throw failure }
        var insert: OpaquePointer?
        defer { sqlite3_finalize(insert) }
        guard sqlite3_prepare_v2(db, "INSERT INTO vectors VALUES(?,?,?)", -1, &insert, nil) == SQLITE_OK else { throw failure }
        func index(_ id: Int, _ text: String) throws {
            let vector = terms(text)
            guard !vector.isEmpty else { return }
            let weight = 1 / sqrt(Double(vector.count))
            for term in vector {
                try term.withCString { value in
                    defer { sqlite3_reset(insert); sqlite3_clear_bindings(insert) }
                    guard sqlite3_bind_int64(insert, 1, Int64(id)) == SQLITE_OK,
                          sqlite3_bind_text(insert, 2, value, -1, nil) == SQLITE_OK,
                          sqlite3_bind_double(insert, 3, weight) == SQLITE_OK,
                          sqlite3_step(insert) == SQLITE_DONE else { throw failure }
                }
            }
        }
        try index(-1, query)
        for (id, item) in passages.enumerated() {
            try Task.checkCancellation()
            try index(id, item.tags + " " + item.text)
        }
        // Cosine similarity is the dot product of the normalized vectors.
        let sql = """
            SELECT d.doc FROM vectors d JOIN vectors q ON q.term=d.term
            WHERE q.doc=-1 AND d.doc>=0 GROUP BY d.doc
            ORDER BY SUM(d.weight*q.weight) DESC, d.doc LIMIT ?
            """
        var search: OpaquePointer?
        defer { sqlite3_finalize(search) }
        guard sqlite3_prepare_v2(db, sql, -1, &search, nil) == SQLITE_OK,
              sqlite3_bind_int64(search, 1, Int64(limit)) == SQLITE_OK else { throw failure }
        var result = [Passage]()
        while true {
            switch sqlite3_step(search) {
            case SQLITE_ROW: result.append(passages[Int(sqlite3_column_int64(search, 0))])
            case SQLITE_DONE: return result
            default: throw failure
            }
        }
    }
}
