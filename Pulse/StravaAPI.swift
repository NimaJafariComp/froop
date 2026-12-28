import Foundation

struct StravaToken: Codable {
    let access_token: String
    let refresh_token: String
    let expires_at: Int

    func valid(now: Int) -> Bool {
        expires_at > now && [access_token, refresh_token].allSatisfy {
            !$0.isEmpty && $0.utf8.count <= 2048 && $0.utf8.allSatisfy { (33...126).contains($0) }
        }
    }
}

struct StravaGrant: Codable {
    let token: StravaToken
    private let scopes: Set<String>
    private let exportOnly: Bool?

    init(token: StravaToken) {
        self.token = token
        scopes = [StravaAPI.writeScope]
        exportOnly = true
    }

    // Older clients saved only the intersection of requested and granted scopes.
    // Preserve those tokens for revocation, never for refresh or upload.
    var canWrite: Bool { exportOnly == true && scopes == [StravaAPI.writeScope] }
}

struct StravaAPI {
    enum Failure: Error { case invalid, reconnect, unavailable, throttled }
    static let scheme = "local.research.pulse"
    static let writeScope = "activity:write"
    let client: String
    let host: String
    var account: String { client + "@" + host }

    init?(client: String, host: String) {
        guard let value = Int(client), value > 0, String(value) == client,
              host.count <= 253, host.contains("."),
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                  $0.wholeMatch(of: #/[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?/#) != nil
              }) else { return nil }
        self.client = client
        self.host = host
    }

    func authorize(state: String) -> URL {
        URL(string: "https://www.strava.com/oauth/mobile/authorize")!.appending(queryItems: [
            URLQueryItem(name: "client_id", value: client),
            URLQueryItem(name: "redirect_uri", value: "\(Self.scheme)://\(host)/oauth"),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.writeScope),
            URLQueryItem(name: "approval_prompt", value: "force"),
            URLQueryItem(name: "state", value: state)
        ])
    }

    func authorizationCode(_ url: URL, state: String) -> String? {
        guard let response = URLComponents(url: url, resolvingAgainstBaseURL: false),
              response.scheme == Self.scheme, response.host == host, response.path == "/oauth",
              response.port == nil, response.user == nil, response.password == nil, response.fragment == nil,
              let fields = response.queryItems, !fields.contains(where: { $0.name == "error" }),
              Set(fields.map(\.name)).count == fields.count else { return nil }
        func value(_ key: String) -> String? { fields.first { $0.name == key }?.value }
        guard !state.isEmpty, value("state") == state, let code = value("code"),
              !code.isEmpty, code.utf8.count <= 2048, code.utf8.allSatisfy({ (33...126).contains($0) }),
              value("scope") == Self.writeScope else { return nil }
        return code
    }

    func exchange(_ values: [String: String], revoke: Bool = false) throws -> URLRequest {
        let path = revoke ? "revoke" : "token"
        var request = URLRequest(url: URL(string: "https://\(host)/strava/\(path)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(values)
        return request
    }

    static func privateUploadConfirmed(_ data: Data) -> Bool {
        struct Receipt: Decodable {
            let id: Int64
            let visibility: String
        }
        guard let receipt = try? JSONDecoder().decode(Receipt.self, from: data) else { return false }
        return receipt.id > 0 && receipt.visibility == "only_me"
    }

    func postRun(_ run: RunRecord) throws -> URLRequest {
        guard run.eligibleForSharing, run.strava == nil else { throw Failure.invalid }
        var request = URLRequest(url: URL(string: "https://www.strava.com/api/v3/activities")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        let local = formatter.string(from: run.start)
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "name", value: "Froop \(run.sport.title.lowercased())"),
            URLQueryItem(name: "sport_type", value: run.sport.stravaType),
            URLQueryItem(name: "start_date_local", value: local),
            URLQueryItem(name: "elapsed_time", value: String(Int(run.end.timeIntervalSince(run.start)))),
            URLQueryItem(name: "visibility", value: "only_me")
        ]
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        return request
    }
}

private extension WorkoutSport {
    var stravaType: String {
        switch self {
        case .run: "Run"
        case .walk: "Walk"
        case .hike: "Hike"
        case .cycling: "Ride"
        case .strength: "WeightTraining"
        case .rowing: "Rowing"
        case .swim: "Swim"
        case .yoga: "Yoga"
        }
    }
}
