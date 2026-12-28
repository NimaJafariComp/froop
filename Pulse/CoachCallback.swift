import Foundation
import Network

/// One short-lived callback on the iPhone itself. Only a matching browser state
/// may finish the attempt. CoachAccount also validates the grant before exchange.
@MainActor
final class CoachCallback {
    private var listener: NWListener?
    private var expiry: Task<Void, Never>?
    private var connections = [NWConnection]()
    private var expected: String?
    private var origin: URL?
    private var completion: ((URL?) -> Void)?

    func start(ready: @escaping (URL) -> String?, completed: @escaping (URL?) -> Void) throws {
        stop()
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let server = try NWListener(using: parameters)
        listener = server
        completion = completed
        server.stateUpdateHandler = { [weak self, weak server] state in
            Task { @MainActor in
                guard let self, let server, self.listener === server else { return }
                switch state {
                case .ready:
                    guard let port = server.port,
                          let callback = URL(string: "http://127.0.0.1:\(port.rawValue)/auth/callback"),
                          let state = ready(callback), !state.isEmpty else { return self.finish(nil) }
                    self.origin = callback
                    self.expected = state
                case .failed: self.finish(nil)
                default: break
                }
            }
        }
        server.newConnectionHandler = { [weak self, weak server] connection in
            Task { @MainActor in
                guard let self, let server, self.listener === server, self.connections.count < 6 else {
                    connection.cancel()
                    return
                }
                self.connections.append(connection)
                connection.start(queue: .main)
                self.receive(connection, prefix: Data())
            }
        }
        server.start(queue: .main)
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            if !Task.isCancelled { self?.finish(nil) }
        }
    }

    static func parse(_ data: Data, origin: URL, state: String) -> URL? {
        guard data.count <= 16384, let request = String(data: data, encoding: .utf8),
              let line = request.components(separatedBy: "\r\n").first else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", parts[1].hasPrefix("/auth/callback?"),
              parts[2].hasPrefix("HTTP/1."), let port = origin.port,
              request.components(separatedBy: "\r\n").dropFirst().filter({
                  $0.lowercased().hasPrefix("host:")
              }).map({ $0.lowercased() }) == ["host: 127.0.0.1:\(port)"],
              let url = URL(string: origin.absoluteString + parts[1].dropFirst(origin.path.count)),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.fragment == nil, !state.isEmpty,
              components.queryItems?.filter({ $0.name == "state" }).map(\.value) == [state] else { return nil }
        return url
    }

    private func receive(_ connection: NWConnection, prefix: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384 - prefix.count) { [weak self] data, _, end, error in
            Task { @MainActor in
                guard let self, self.connections.contains(where: { $0 === connection }) else { return }
                let bytes = prefix + (data ?? Data())
                if bytes.range(of: Data("\r\n\r\n".utf8)) == nil,
                   !end, error == nil, bytes.count < 16384 {
                    self.receive(connection, prefix: bytes)
                    return
                }
                self.connections.removeAll { $0 === connection }
                guard let origin = self.origin, let expected = self.expected,
                      let url = Self.parse(bytes, origin: origin, state: expected) else {
                    connection.cancel()
                    return
                }
                let response = "HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\nReturn to Froop to finish signing in."
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                self.finish(url)
            }
        }
    }

    private func finish(_ url: URL?) {
        let callback = completion
        stop()
        callback?(url)
    }

    func stop() {
        expiry?.cancel()
        listener?.cancel()
        listener = nil
        for connection in connections { connection.cancel() }
        connections.removeAll()
        completion = nil
        expected = nil
        origin = nil
    }
}
