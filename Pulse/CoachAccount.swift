import CryptoKit
import Foundation
import Security

// The open-source plan grant belongs to this installation and ChatGPT workspace.
// No client secret, application API key or other app's credentials are involved.
@MainActor
final class CoachAccount {
    enum Failure: LocalizedError {
        case invalid, denied, reconnect, unavailable, storage, revocation
        var errorDescription: String? {
            switch self {
            case .invalid: "Couldn’t verify this ChatGPT sign-in. Please try again."
            case .denied: "To use Coach, allow Froop to use your ChatGPT plan when signing in."
            case .reconnect: "Sign in to ChatGPT again to continue."
            case .unavailable: "Couldn’t reach ChatGPT. Please try again."
            case .storage: "Unlock your iPhone to use your ChatGPT connection."
            case .revocation: "Signed out on this iPhone. To confirm removal, disconnect Froop in ChatGPT Settings."
            }
        }
    }

    private static let issuer = "https://auth.openai.com"
    private static let resource = "https://api.openai.com/v1"
    private static let registration = "dynamic_agent_client"

    private struct Grant: Codable {
        var access, refresh: String
        var expires: Date
    }

    private struct Account: Codable {
        let client, subject: String
        let email: String?
        var grant: Grant?
    }

    private struct Vault: Codable {
        var host = "urn:uuid:" + UUID().uuidString.lowercased()
        var account: Account?
    }

    private static let key: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "app.froop.chatgpt",
        kSecAttrAccount as String: "coach"
    ]

    private let read: @MainActor () throws -> Data?
    private let write: @MainActor (Data) throws -> Void
    private let send: @MainActor (URLRequest) async throws -> (Data, URLResponse)

    init(read: @escaping @MainActor () throws -> Data? = CoachAccount.readKeychain,
         write: @escaping @MainActor (Data) throws -> Void = CoachAccount.writeKeychain,
         send: @escaping @MainActor (URLRequest) async throws -> (Data, URLResponse) = CoachAccount.fetch) {
        self.read = read
        self.write = write
        self.send = send
    }

    private func load() throws -> Vault? {
        guard let data = try read() else { return nil }
        guard let vault = try? JSONDecoder().decode(Vault.self, from: data) else { throw Failure.storage }
        return vault
    }

    private func save(_ vault: Vault) throws {
        try write(JSONEncoder().encode(vault))
    }

    private static func readKeychain() throws -> Data? {
        var query = key
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw Failure.storage }
        return data
    }

    private static func writeKeychain(_ data: Data) throws {
        let attributes: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data
        ]
        var status = SecItemUpdate(key as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(key.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure.storage }
    }

    var connected: Bool { (try? load()?.account?.grant) != nil }
    var label: String? { try? load()?.account?.email }
    private var attempt: Attempt?
    private var epoch = UUID()
    private var renewal: Task<String, Error>?

    @MainActor struct Attempt {
        let redirect: URL
        let client: String?
        let state: String
        let nonce: String
        let verifier: String
        let authorization: URL

        init(redirect: URL, host: String, client: String?) throws {
            guard let port = redirect.port, (1...65535).contains(port),
                  redirect.absoluteString == "http://127.0.0.1:\(port)/auth/callback" else { throw Failure.invalid }
            self.redirect = redirect
            self.client = client
            func random() throws -> String {
                var bytes = [UInt8](repeating: 0, count: 32)
                guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw Failure.invalid }
                return Data(bytes).urlBase64
            }
            state = try random()
            nonce = try random()
            verifier = try random()
            var fields = [
                "client_id": client ?? CoachAccount.registration, "ext_agent_host_id": host,
                "response_type": "code", "redirect_uri": redirect.absoluteString,
                "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
                "resource": CoachAccount.resource, "state": state, "nonce": nonce,
                "code_challenge_method": "S256",
                "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).urlBase64
            ]
            if client == nil { fields["agent_name_hint"] = "Froop" }
            var parts = URLComponents(string: CoachAccount.issuer + "/api/accounts/authorize")!
            parts.queryItems = fields.map(URLQueryItem.init)
            guard let url = parts.url else { throw Failure.invalid }
            authorization = url
        }

        func parse(_ callback: URL) throws -> (client: String, code: String) {
            guard var parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
                  let items = parts.queryItems else { throw Failure.invalid }
            parts.query = nil
            guard parts.url == redirect else { throw Failure.invalid }
            var values = [String: String]()
            for item in items {
                guard values[item.name] == nil else { throw Failure.invalid }
                values[item.name] = item.value ?? ""
            }
            guard values["state"] == state else { throw Failure.invalid }
            if values["error"] != nil { throw Failure.denied }
            guard let code = values["code"], !code.isEmpty,
                  let issued = values["client_id"] ?? client, !issued.isEmpty,
                  issued != CoachAccount.registration, client == nil || issued == client else { throw Failure.invalid }
            return (issued, code)
        }
    }

    func begin(redirect: URL) throws -> URL {
        cancel()
        let stored = try load()
        let vault = stored ?? Vault()
        if stored == nil { try save(vault) }
        let flow = try Attempt(redirect: redirect, host: vault.host, client: vault.account?.client)
        attempt = flow
        return flow.authorization
    }

    func cancel() {
        epoch = UUID()
        attempt = nil
        renewal?.cancel()
        renewal = nil
    }

    func finish(callback: URL) async throws {
        guard let flow = attempt, var vault = try load() else { throw Failure.invalid }
        let current = epoch
        let (client, code) = try flow.parse(callback)
        attempt = nil
        let tokens = try await exchange(["grant_type": "authorization_code", "client_id": client,
            "code": code, "redirect_uri": flow.redirect.absoluteString, "code_verifier": flow.verifier])
        guard let id = tokens.id_token else { throw Failure.invalid }
        let identity = try Self.verify(id, jwks: try await request("/.well-known/jwks.json"),
                                       client: client, nonce: flow.nonce)
        guard vault.account == nil || vault.account?.subject == identity.subject else { throw Failure.invalid }
        guard epoch == current, !Task.isCancelled else { throw CancellationError() }
        vault.account = Account(client: client, subject: identity.subject, email: identity.email, grant: tokens.grant)
        try save(vault)
    }

    func token(rejected: String? = nil) async throws -> String {
        if let renewal { return try await renewal.value }
        guard var vault = try load(), let account = vault.account, let grant = account.grant else {
            throw Failure.reconnect
        }
        guard grant.access == rejected || grant.expires.timeIntervalSinceNow < 60 else { return grant.access }
        let current = epoch
        let task = Task<String, Error> {
            let tokens: Tokens
            do {
                tokens = try await self.exchange(["grant_type": "refresh_token", "client_id": account.client,
                                                  "refresh_token": grant.refresh])
            } catch let failure as Failure where failure == .reconnect || failure == .denied {
                guard current == self.epoch, !Task.isCancelled else { throw CancellationError() }
                vault.account?.grant = nil
                try self.save(vault)
                throw failure
            }
            guard current == self.epoch, !Task.isCancelled else { throw CancellationError() }
            vault.account?.grant = tokens.grant
            try self.save(vault)
            return tokens.access_token
        }
        renewal = task
        defer { if current == epoch { renewal = nil } }
        return try await task.value
    }

    func disconnect() throws {
        cancel()
        guard var vault = try load() else { return }
        vault.account?.grant = nil
        try save(vault)
    }

    func signOut() async throws {
        let account = try load()?.account
        try disconnect()
        guard let account, let grant = account.grant else { return }
        let form = ["client_id": account.client, "token": grant.refresh, "token_type_hint": "refresh_token"]
        do {
            _ = try await request("/api/accounts/oauth/revoke", form)
        } catch {
            try? await Task.sleep(for: .seconds(1))
            do { _ = try await request("/api/accounts/oauth/revoke", form) }
            catch { throw Failure.revocation }
        }
    }

    private struct Tokens: Decodable {
        let access_token, refresh_token, scope, token_type: String
        let expires_in: Int
        let id_token: String?
        var grant: Grant {
            Grant(access: access_token, refresh: refresh_token, expires: Date().addingTimeInterval(Double(expires_in)))
        }
    }

    private func exchange(_ form: [String: String]) async throws -> Tokens {
        let data = try await request("/api/accounts/oauth/token", form.merging(["resource": Self.resource]) { _, new in new })
        guard let result = try? JSONDecoder().decode(Tokens.self, from: data),
              result.token_type.lowercased() == "bearer", !result.access_token.isEmpty,
              !result.refresh_token.isEmpty, result.expires_in > 0 else { throw Failure.invalid }
        let permissions = Set(result.scope.split(separator: " "))
        guard permissions.contains("chatgpt.tokens.use.direct"), permissions.contains("resource.invoke") else {
            throw Failure.denied
        }
        return result
    }

    private final class RejectRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private func request(_ path: String, _ form: [String: String]? = nil) async throws -> Data {
        var request = URLRequest(url: URL(string: Self.issuer + path)!, timeoutInterval: 20)
        if let form {
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let body = form.map { key, value in
                key + "=" + value.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
            }.joined(separator: "&")
            request.httpBody = Data(body.utf8)
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await send(request) }
        catch { throw Failure.unavailable }
        guard let http = response as? HTTPURLResponse else { throw Failure.unavailable }
        if [400, 401, 403].contains(http.statusCode) {
            if form?["grant_type"] == "refresh_token" {
                let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                let code = (body?["error"] as? [String: Any])?["code"] as? String
                    ?? body?["error"] as? String ?? body?["code"] as? String
                let terminal = ["invalid_grant", "invalid_refresh_token", "token_expired",
                                "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"]
                guard let code, terminal.contains(code) else { throw Failure.unavailable }
            }
            throw Failure.reconnect
        }
        guard http.statusCode == 200, data.count < 1_000_000 else { throw Failure.unavailable }
        return data
    }

    private static func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request, delegate: RejectRedirect())
    }

    // Accept only OpenAI's RS256 signing keys. The untrusted header cannot select a URL.
    static func verify(_ token: String, jwks: Data, client: String, nonce: String) throws -> (subject: String, email: String?) {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let headerData = Data(urlBase64: parts[0]),
              let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              header["alg"] as? String == "RS256", let kid = header["kid"] as? String, !kid.isEmpty,
              let document = try? JSONSerialization.jsonObject(with: jwks) as? [String: Any],
              let keys = document["keys"] as? [[String: Any]],
              let key = keys.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
              key["use"] == nil || key["use"] as? String == "sig", key["alg"] == nil || key["alg"] as? String == "RS256",
              let n = (key["n"] as? String).flatMap(Data.init(urlBase64:)), (256...512).contains(n.count),
              let e = (key["e"] as? String).flatMap(Data.init(urlBase64:)), (1...4).contains(e.count),
              let signature = Data(urlBase64: parts[2]), let payload = Data(urlBase64: parts[1]) else { throw Failure.invalid }
        // SecKey expects a PKCS#1 DER sequence of two unsigned RSA integers.
        func integer(_ value: Data) -> Data {
            var body = value
            if body[0] >= 128 { body.insert(0, at: 0) }
            return field(2, body)
        }
        func field(_ tag: UInt8, _ body: Data) -> Data {
            let n = body.count
            let length: [UInt8] = n < 128 ? [UInt8(n)] : [0x82, UInt8(n >> 8), UInt8(n & 255)]
            return Data([tag] + length) + body
        }
        let der = field(0x30, integer(n) + integer(e))
        let attrs = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        guard let publicKey = SecKeyCreateWithData(der as CFData, attrs, nil),
              SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                                    Data((parts[0] + "." + parts[1]).utf8) as CFData, signature as CFData, nil)
        else { throw Failure.invalid }
        struct Audience: Decodable {
            let values: [String]
            init(from decoder: Decoder) throws {
                let item = try decoder.singleValueContainer()
                if let single = try? item.decode(String.self) { values = [single] }
                else { values = try item.decode([String].self) }
            }
        }
        struct Claims: Decodable {
            let iss, sub, nonce: String
            let email, azp: String?
            let aud: Audience
            let exp, iat: Double
            let nbf: Double?
        }
        let now = Date().timeIntervalSince1970
        guard let claims = try? JSONDecoder().decode(Claims.self, from: payload),
              claims.iss == issuer, claims.nonce == nonce, !claims.sub.isEmpty,
              claims.aud.values.contains(client), claims.azp == nil || claims.azp == client,
              claims.aud.values.count == 1 || claims.azp == client,
              claims.exp > now, claims.iat <= now + 5, (claims.nbf ?? 0) <= now else {
            throw Failure.invalid
        }
        return (claims.sub, claims.email)
    }
}

private extension Data {
    var urlBase64: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    init?(urlBase64 value: String) {
        let base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4))
    }
}
