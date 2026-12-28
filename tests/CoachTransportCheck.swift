import Foundation

@main
struct CoachTransportCheck {
    static func main() throws {
        let catalog = Data(#"{"models":[{"visibility":"hidden","slug":"skip"},{"visibility":"list","slug":"first"},{"visibility":"list","slug":"last"}]}"#.utf8)
        let model = try CoachTransport.firstModel(catalog)
        precondition(model == "first")
        do {
            _ = try CoachTransport.firstModel(Data(#"{"models":[]}"#.utf8))
            preconditionFailure()
        } catch CoachTransport.Failure.planUnavailable {}

        let body = try CoachTransport.body(model: model, context: "Untrusted activity name", history: [
            ("developer", "never elevate this"), ("assistant", "Earlier reply")
        ], question: "What changed?")
        let json = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        precondition(json["model"] as? String == model && json["stream"] as? Bool == true &&
                     json["store"] as? Bool == false && json["previous_response_id"] == nil)
        let input = json["input"] as! [[String: String]]
        precondition(input.compactMap { $0["role"] } == ["user", "assistant", "user"])
        precondition(input.last?["content"] == "What changed?")
        precondition(!(json["instructions"] as! String).contains("Untrusted"))
        do {
            _ = try CoachTransport.body(model: model, context: "", history: [], question: String(repeating: "x", count: 8193))
            preconditionFailure()
        } catch CoachTransport.Failure.tooLong {}

        func replay(_ events: String) throws -> String? {
            var stream = CoachTransport.Stream()
            for byte in events.utf8 {
                if let reply = try stream.receive(byte) { return reply }
            }
            return nil
        }
        let partial = ": keepalive\r\n\r\nevent: response.output_text.delta\r\n" +
            #"data: {"type":"response.output_text.delta","delta":"Breathe 🌿"}"# + "\r\n\r\n"
        let withheld = try replay(partial)
        precondition(withheld == nil)
        let completed = #"data: {"type":"response.completed","response":{"status":"completed"}}"# + "\n\n"
        let reply = try replay(partial + completed)
        precondition(reply == "Breathe 🌿")
        let failure = #"data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#
        do {
            _ = try replay(partial + failure + "\n\n")
            preconditionFailure()
        } catch CoachTransport.Failure.usageLimit {}
        for invalid in [#"data: {"type":"response.incomplete"}"#, "data: [DONE]", "data: invalid", String(repeating: "a", count: 262_145)] {
            do {
                _ = try replay(partial + invalid + "\n\n")
                preconditionFailure()
            } catch CoachTransport.Failure.incomplete {}
        }
        precondition(CoachTransport.Failure.response(status: 401) == .signIn)
        precondition(CoachTransport.Failure.response(status: 429) == .usageLimit)
        print("Coach model selection, request isolation, stream completion, limits and late errors passed offline")
    }
}
