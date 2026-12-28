import Foundation

@main
struct CoachRetrievalCheck {
    static func main() throws {
        let evidence: [CoachRetrieval.Passage] = [
            .init(text: "2026-01-06 band sleep 420 min", tags: "today"),
            .init(text: "2026-01-05 HR 62–128 bpm", tags: "peak yesterday morning"),
            .init(text: "2026-01-05 HR 62–82 bpm", tags: "yesterday evening"),
            .init(text: "2026-01-05 journal walking yes")
        ]
        let peak = try CoachRetrieval.matches(evidence, query: "Highest pulse yesterday morning?", limit: 1)
        precondition(peak.first?.text == evidence[1].text)
        let sleep = try CoachRetrieval.matches(evidence, query: "How long did I sleep?")
        precondition(sleep.map(\.text) == [evidence[0].text])
        let restricted = try CoachRetrieval.matches(Array(evidence.prefix(3)), query: "journal walking")
        precondition(restricted.isEmpty)
        let cleared = try CoachRetrieval.matches([evidence[0]], query: "HR")
        precondition(cleared.isEmpty)
        precondition(CoachRetrieval.wantsSensors("PPG") && !CoachRetrieval.wantsSensors("stress"))
        print("Coach vector ranking, question matching and request isolation passed")
    }
}
