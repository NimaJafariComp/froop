import CryptoKit
import Foundation
import Security

@main @MainActor
struct CoachAccountCheck {
    static func main() async throws {
        let redirect = URL(string: "http://127.0.0.1:54733/auth/callback")!
        let flow = try CoachAccount.Attempt(redirect: redirect, host: "urn:uuid:test", client: nil)
        let query = URLComponents(url: flow.authorization, resolvingAgainstBaseURL: false)!.queryItems!
        let params = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
        precondition(params["client_id"] == "dynamic_agent_client" && params["agent_name_hint"] == "Froop")
        precondition(params["scope"]?.contains("chatgpt.tokens.use.direct") == true)
        precondition(params["code_challenge_method"] == "S256" && flow.verifier.count == 43)
        precondition(params["code_challenge"] == encode(Data(SHA256.hash(data: Data(flow.verifier.utf8)))))
        precondition(!flow.authorization.absoluteString.contains(flow.verifier))
        func callback(_ args: String) -> URL { URL(string: redirect.absoluteString + "?" + args)! }
        let result = try flow.parse(callback("code=one&state=\(flow.state)&client_id=issued"))
        precondition(result.client == "issued" && result.code == "one")
        for args in ["code=one&state=wrong&client_id=issued", "code=one&state=\(flow.state)",
                     "error=access_denied&state=\(flow.state)&code=one&client_id=issued",
                     "state=\(flow.state)&code=one&code=two&client_id=issued",
                     "state=\(flow.state)&code=one&client_id=dynamic_agent_client"] {
            precondition((try? flow.parse(callback(args))) == nil)
        }
        let returning = try CoachAccount.Attempt(redirect: redirect, host: "urn:uuid:test", client: "issued")
        precondition(returning.state != flow.state && returning.nonce != flow.nonce)
        precondition(!returning.authorization.absoluteString.contains("agent_name_hint"))
        let args = "code=test&state=\(returning.state)"
        precondition((try? returning.parse(callback(args)))?.client == "issued")
        precondition((try? returning.parse(callback(args + "&client_id=another"))) == nil)
        precondition((try? returning.parse(URL(string: "http://127.0.0.1:54734/auth/callback?" + args)!)) == nil)
        precondition((try? CoachAccount.Attempt(redirect: URL(string: "https://example.com")!, host: "test", client: nil)) == nil)
        try checkIdentity()
        try await checkRenewal()
        print("Coach authorization, PKCE, identity, relaunch and refresh checks passed offline")
    }

    private static func checkRenewal() async throws {
        // In-memory synthetic vault in the pre-refresh format, shared across launches.
        var saved = Data(#"{"host":"urn:uuid:test","account":{"client":"issued","subject":"local","grant":{"access":"expired","refresh":"first","expires":0}}}"#.utf8)
        var requests = 0
        var status = 200
        var body = #"{"access_token":"new","refresh_token":"rotated","expires_in":3600,"scope":"resource.invoke chatgpt.tokens.use.direct","token_type":"Bearer"}"#
        func launch() -> CoachAccount {
            CoachAccount(read: { saved }, write: { saved = $0 }, send: { request in
                requests += 1
                precondition(request.url?.path == "/api/accounts/oauth/token")
                let form = URLComponents(string: "?" + String(decoding: request.httpBody!, as: UTF8.self))!.queryItems!
                let args = Dictionary(uniqueKeysWithValues: form.map { ($0.name, $0.value ?? "") })
                precondition(args["client_id"] == "issued" && args["grant_type"] == "refresh_token")
                precondition(args["refresh_token"] == (requests == 1 ? "first" : "rotated"))
                return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            })
        }
        let account = launch()
        async let first = account.token()
        async let second = account.token()
        let values = try await [first, second]
        precondition(values == ["new", "new"] && requests == 1)
        let next = launch()
        let current = try await next.token()
        let stale = try await next.token(rejected: "expired")
        precondition(next.connected && current == "new" && stale == "new" && requests == 1)
        status = 503
        body = "{}"
        do { _ = try await next.token(rejected: current); preconditionFailure() }
        catch CoachAccount.Failure.unavailable { precondition(launch().connected) }
        status = 401
        body = #"{"error":{"code":"refresh_token_expired"}}"#
        do { _ = try await next.token(rejected: current); preconditionFailure() }
        catch CoachAccount.Failure.reconnect { precondition(!launch().connected) }
        precondition(requests == 3)
        let redirect = URL(string: "http://127.0.0.1:54733/auth/callback")!
        let retry = try launch().begin(redirect: redirect)
        precondition(retry.query?.contains("client_id=issued") == true)
    }

    private static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }

    // A disposable in-memory signing key. Never read the local keychain or call the provider.
    private static func checkIdentity() throws {
        let options: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: 2048]
        let key = SecKeyCreateRandomKey(options as CFDictionary, nil)!
        let publicDER = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)! as Data
        precondition(publicDER.count == 270 && publicDER.suffix(5) == Data([2,3,1,0,1]))
        let jwks = try JSONSerialization.data(withJSONObject: ["keys": [["kty": "RSA", "kid": "local",
            "x5c": ["unneeded"], "n": encode(publicDER.subdata(in: 9..<265)), "e": "AQAB"]]])
        let header = encode(Data(#"{"kid":"local","alg":"RS256"}"#.utf8))
        func signed(issuer: String = "https://auth.openai.com", valid: Bool = true, audience: Any = "issued") throws -> String {
            let claims: [String: Any] = ["iss": issuer, "aud": audience, "sub": "test", "nonce": "fresh",
                                         "iat": Date().timeIntervalSince1970,
                                         "exp": Date().timeIntervalSince1970 + (valid ? 300 : -300)]
            let input = header + "." + encode(try JSONSerialization.data(withJSONObject: claims))
            let sig = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(input.utf8) as CFData, nil)!
            return input + "." + encode(sig as Data)
        }
        let token = try signed()
        let identity = try CoachAccount.verify(token, jwks: jwks, client: "issued", nonce: "fresh")
        precondition(identity.subject == "test")
        let arrayToken = try signed(audience: ["issued"])
        precondition((try? CoachAccount.verify(arrayToken, jwks: jwks, client: "issued", nonce: "fresh"))?.subject == "test")
        for invalid in [try signed(issuer: "https://example.com"), try signed(valid: false),
                        try signed(audience: ["issued", "other"]), token + "x"] {
            precondition((try? CoachAccount.verify(invalid, jwks: jwks, client: "issued", nonce: "fresh")) == nil)
        }
        precondition((try? CoachAccount.verify(token, jwks: jwks, client: "other", nonce: "fresh")) == nil)
        precondition((try? CoachAccount.verify(token, jwks: jwks, client: "issued", nonce: "old")) == nil)
    }
}
