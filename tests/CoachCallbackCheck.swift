import Foundation

@main struct CoachCallbackCheck {
    @MainActor static func main() async throws {
        let loop = CoachCallback()
        let base = URL(string: "http://127.0.0.1:4567/auth/callback")!
        func request(_ query: String, host: String = "127.0.0.1:4567") -> URL? {
            CoachCallback.parse(Data("GET /auth/callback?\(query) HTTP/1.1\r\nHost: \(host)\r\n\r\n".utf8),
                                origin: base, state: "ok")
        }
        precondition(request("state=ok&code=fake") != nil)
        precondition(request("state=ok&state=ok") == nil && request("state=other") == nil)
        precondition(request("state=ok", host: "other") == nil)
        var result: URL?
        try loop.start { url in
            Task {
                let callback = URL(string: url.absoluteString + "?state=ok&code=fake")!
                _ = try? await URLSession.shared.data(from: callback)
            }
            return "ok"
        } completed: { result = $0 }
        for _ in 0..<50 where result == nil { try await Task.sleep(for: .milliseconds(100)) }
        loop.stop()
        precondition(result?.path == "/auth/callback" && result?.host == "127.0.0.1")
        print("Coach loopback and callback isolation passed")
    }
}
