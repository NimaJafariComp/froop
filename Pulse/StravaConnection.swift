import AuthenticationServices
import Observation
import Security
import SwiftUI

private actor StravaVault {
    private func key(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.research.Pulse.strava",
         kSecAttrAccount as String: account]
    }

    func read(_ account: String) throws -> StravaGrant? {
        var query = key(account)
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &value)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = value as? Data else { throw StravaAPI.Failure.unavailable }
        return try JSONDecoder().decode(StravaGrant.self, from: data)
    }

    func write(_ grant: StravaGrant?, for account: String) throws {
        let query = key(account)
        guard let grant else {
            let result = SecItemDelete(query as CFDictionary)
            guard result == errSecSuccess || result == errSecItemNotFound else { throw StravaAPI.Failure.unavailable }
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(grant),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var result = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            result = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw StravaAPI.Failure.unavailable }
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor @Observable
final class StravaConnection {
    enum Link: String {
        case unlinked = "Not linked"
        case linked = "Linked"
        case blocked = "Exports off"
    }

    let api = StravaAPI(client: Bundle.main.object(forInfoDictionaryKey: "StravaClientID") as? String ?? "",
                        host: Bundle.main.object(forInfoDictionaryKey: "StravaHost") as? String ?? "")
    private let vault = StravaVault()
    private let network: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()
    private(set) var link: Link = .unlinked
    private(set) var busy = false
    private(set) var message = ""
    var canWrite: Bool { link == .linked }

    func restore() async {
        guard let api, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let saved = try await vault.read(api.account)
            link = saved.map { $0.canWrite ? .linked : .blocked } ?? .unlinked
        } catch {
            link = .blocked
            message = "Unlock your phone to check the saved connection."
        }
    }

    func connect(_ session: WebAuthenticationSession) async {
        guard let api, !busy, link == .unlinked else { return }
        busy = true
        defer { busy = false }
        message = ""
        let state = UUID().uuidString
        do {
            guard try await vault.read(api.account) == nil else {
                link = .blocked
                return
            }
            let response = try await session.authenticate(using: api.authorize(state: state),
                                                          callbackURLScheme: StravaAPI.scheme)
            guard let code = api.authorizationCode(response, state: state) else {
                message = "Export-only access wasn’t confirmed. Check connected apps in Strava."
                return
            }
            _ = try await exchange(api, values: ["code": code])
            link = .linked
            message = "Connected. Choose each workout to share in Activity."
        } catch {
            message = "Connection not saved. Review authorized apps in Strava if you approved access."
        }
    }

    func export(_ record: RunRecord, log: RunLog) async {
        guard let api, canWrite, !busy, record.eligibleForSharing, record.strava == nil else { return }
        busy = true
        defer { busy = false }
        var attempted = false
        do {
            var request = try api.postRun(record)
            let token = try await access(api)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            // Once submitted a network timeout cannot rule out a successful remote write.
            try log.mark(record, as: .pending)
            attempted = true
            let receipt = try await send(request, success: 201)
            try log.mark(record, as: .sent)
            message = StravaAPI.privateUploadConfirmed(receipt)
                ? "Workout sent to Strava with Only Me visibility."
                : "Strava accepted the workout. Check visibility in Strava now. Only Me could not be confirmed."
        } catch {
            if attempted { message = "Check Strava before retrying. The upload couldn’t be confirmed." }
            else { report(error) }
        }
    }

    func disconnect(localOnly: Bool) async {
        guard let api, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if !localOnly, let grant = try await vault.read(api.account) {
                _ = try await send(api.exchange(["refresh_token": grant.token.refresh_token], revoke: true))
            }
            try await vault.write(nil, for: api.account)
            link = .unlinked
            message = localOnly ? "Removed from this phone. Revoke access in Strava’s connected apps." : "Disconnected."
        } catch { message = "Couldn’t disconnect. Retry or revoke in Strava and remove the local link." }
    }

    private func access(_ api: StravaAPI) async throws -> String {
        guard let saved = try await vault.read(api.account), saved.canWrite else {
            link = .blocked
            throw StravaAPI.Failure.reconnect
        }
        if saved.token.valid(now: Int(Date.now.timeIntervalSince1970) + 120) { return saved.token.access_token }
        return try await exchange(api, values: ["refresh_token": saved.token.refresh_token])
    }

    private func exchange(_ api: StravaAPI, values: [String: String]) async throws -> String {
        let data = try await send(api.exchange(values))
        let token = try JSONDecoder().decode(StravaToken.self, from: data)
        guard token.valid(now: Int(Date.now.timeIntervalSince1970)) else { throw StravaAPI.Failure.invalid }
        try await vault.write(StravaGrant(token: token), for: api.account)
        return token.access_token
    }

    private func send(_ request: URLRequest, success: Int = 200) async throws -> Data {
        let (data, response) = try await network.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw StravaAPI.Failure.invalid }
        switch response.statusCode {
        case success: return data
        case 400, 401, 403: throw StravaAPI.Failure.reconnect
        case 429: throw StravaAPI.Failure.throttled
        default: throw StravaAPI.Failure.unavailable
        }
    }

    private func report(_ error: Error) {
        switch error {
        case StravaAPI.Failure.reconnect: message = "Check access in Strava. You may need to reconnect."
        case StravaAPI.Failure.throttled: message = "Strava’s request limit was reached. Try again later."
        default: message = "Couldn’t complete this action. Check your connection and try again."
        }
    }
}
