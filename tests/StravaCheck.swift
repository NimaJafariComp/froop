import Foundation

@main
struct StravaCheck {
    static func main() throws {
        precondition(StravaAPI(client: "", host: "") == nil)
        for host in ["service.test:123", "evil.test@service.test", "https://service.test", "service.test/path", "a.test?x"] {
            precondition(StravaAPI(client: "123", host: host) == nil)
        }
        let api = StravaAPI(client: "123", host: "service.test")!
        let url = api.authorize(state: "fresh")
        precondition(url.host == "www.strava.com" && url.path == "/oauth/mobile/authorize")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let requested = items.filter { $0.name == "scope" }.compactMap(\.value)
        precondition(requested == ["activity:write"])
        let callback = "local.research.pulse://service.test/oauth?state=fresh&scope=activity:write&code=grant"
        precondition(api.authorizationCode(URL(string: callback)!, state: "fresh") == "grant")
        for invalid in [callback + "&code=extra", callback + "&error=access_denied",
                        callback + "&state=fresh", callback + "#fragment", callback + "&scope=activity:read",
                        callback.replacingOccurrences(of: "fresh", with: "stale"),
                        callback.replacingOccurrences(of: "service.test", with: "attacker.test"),
                        callback.replacingOccurrences(of: "/oauth?", with: "/another?"),
                        callback.replacingOccurrences(of: "scope=activity:write&", with: "")] {
            precondition(api.authorizationCode(URL(string: invalid)!, state: "fresh") == nil)
        }
        for scope in ["", "read", "activity:read", "activity:read,activity:write",
                      "activity:write%20activity:read_all", "activity:write+read"] {
            let invalid = callback.replacingOccurrences(of: "activity:write", with: scope)
            precondition(api.authorizationCode(URL(string: invalid)!, state: "fresh") == nil)
        }
        let token = StravaToken(access_token: "test", refresh_token: "refresh", expires_at: 20)
        precondition(token.valid(now: 10) && !token.valid(now: 21))
        let saved = try JSONEncoder().encode(StravaGrant(token: token))
        let restored = try JSONDecoder().decode(StravaGrant.self, from: saved)
        precondition(restored.canWrite)
        struct SavedGrant: Encodable {
            let token: StravaToken
            let scopes: [String]
            var exportOnly: Bool?
        }
        for old in [SavedGrant(token: token, scopes: ["activity:read"]),
                    SavedGrant(token: token, scopes: ["activity:read", "activity:write"]),
                    SavedGrant(token: token, scopes: ["activity:write"]),
                    SavedGrant(token: token, scopes: ["activity:read", "activity:write"], exportOnly: true)] {
            let grant = try JSONDecoder().decode(StravaGrant.self, from: JSONEncoder().encode(old))
            precondition(!grant.canWrite && grant.token.refresh_token == "refresh")
            let revoke = try api.exchange(["refresh_token": grant.token.refresh_token], revoke: true)
            precondition(revoke.httpMethod == "POST" && revoke.url?.path == "/strava/revoke")
        }
        let start = Date(timeIntervalSince1970: 100000)
        let end = start.addingTimeInterval(100)
        for source in [RunRecord.Source.health, .motion, .timer, .recording] {
            let run = RunRecord(start: start, end: end, seconds: 80, source: source)
            precondition(!run.eligibleForSharing && (try? api.postRun(run)) == nil)
        }
        var effort = RunEffort(zones: nil)
        effort.receive(bpm: 123, elapsed: 1, startsSegment: true)
        let isolated = RunRecord(start: start, end: end, seconds: 84, source: .timer, effort: effort)
        precondition((try? api.postRun(isolated)) == nil)
        effort.receive(bpm: 121, elapsed: 2, startsSegment: false)
        var run = RunRecord(start: start, end: end, seconds: 84, source: .timer, effort: effort)
        precondition(run.eligibleForSharing)
        let post = try api.postRun(run)
        let recorded = RunRecord(start: start, end: end, seconds: 100, source: .recording,
                                 effort: effort, recordingIDs: [93, 117])
        let recordedPost = try api.postRun(recorded)
        precondition(post.httpBody == recordedPost.httpBody)
        precondition(post.httpMethod == "POST" && post.url?.path == "/api/v3/activities")
        run.strava = .pending
        precondition((try? api.postRun(run)) == nil)
        run.strava = .sent
        precondition((try? api.postRun(run)) == nil)
        let body = String(decoding: post.httpBody!, as: UTF8.self)
        precondition(body.contains("elapsed_time=100") && body.contains("visibility=only_me"))
        let fields = Set(body.split(separator: "&").compactMap { $0.split(separator: "=").first })
        precondition(fields == ["name", "sport_type", "start_date_local", "elapsed_time", "visibility"])
        let types: [WorkoutSport: String] = [.run: "Run", .walk: "Walk", .hike: "Hike", .cycling: "Ride",
                                             .strength: "WeightTraining", .rowing: "Rowing", .swim: "Swim", .yoga: "Yoga"]
        for sport in WorkoutSport.allCases {
            let request = try api.postRun(recorded.labeled(sport))
            var form = URLComponents()
            form.percentEncodedQuery = String(decoding: request.httpBody!, as: UTF8.self)
            let values = Dictionary(uniqueKeysWithValues: form.queryItems!.map { ($0.name, $0.value ?? "") })
            precondition(values.count == 5 && values["sport_type"] == types[sport])
            precondition(values["name"] == "Froop " + sport.title.lowercased())
            precondition(values["visibility"] == "only_me" && values["elapsed_time"] == "100")
        }
        let weights = recorded.labeled(.strength)
        var withSets = weights
        withSets.strengthSets = [StrengthSet(exercise: "Local exercise", reps: "15", unit: .kg, weight: "27.5", locale: Locale(identifier: "en_US"))!]
        let before = try api.postRun(weights)
        let after = try api.postRun(withSets)
        precondition(before.httpBody == after.httpBody && weights.healthSyncID == withSets.healthSyncID &&
                     weights.healthSyncVersion == withSets.healthSyncVersion)
        precondition(!body.contains("distance") && !body.contains("heart") && !body.contains("refresh"))
        precondition(StravaAPI.privateUploadConfirmed(Data(#"{"id":42,"visibility":"only_me"}"#.utf8)))
        precondition(!StravaAPI.privateUploadConfirmed(Data(#"{"id":42,"visibility":"everyone"}"#.utf8)))
        precondition(!StravaAPI.privateUploadConfirmed(Data(#"{"id":42}"#.utf8)))
        print("Strava write-only consent, previous grant restrictions, revocation and run export checks passed")
    }
}
