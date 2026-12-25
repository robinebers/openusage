import Foundation

/// A Vercel team an account can read, as `/v2/teams` lists it.
struct VercelTeam: Equatable, Sendable {
    let id: String
    let name: String
}

/// Reads a Vercel team's Token Pass through AI Gateway's credits endpoint, the one fx reads for its
/// `/usage`, and lists the teams a sign-in can reach.
struct VercelUsageClient: Sendable {
    static let creditsURL = URL(string: "https://ai-gateway.vercel.sh/coding-agent/v1/credits")!
    static let teamsURL = URL(string: "https://api.vercel.com/v2/teams?limit=100")!
    static let userURL = URL(string: "https://api.vercel.com/v2/user")!
    /// The Token Pass tab of AI Gateway, for whichever team the browser opens on.
    static let tokenPassPage = URL(string: "https://vercel.com/d?to=%2F%5Bteam%5D%2F%7E%2Fai-gateway%2Ftoken-pass&title=Go+to+Token+Pass")!
    static let apiKeysPage = URL(string: "https://vercel.com/d?to=%2F%5Bteam%5D%2F%7E%2Fai-gateway%2Fapi-keys&title=Go+to+AI+Gateway+API+Keys")!

    var http: any HTTPClient

    /// The team's Token Pass and AI Gateway credits. A sign-in can reach several teams, so the endpoint
    /// reads its team from the `teamId` query value; an API key carries its own team and sends none.
    func fetchCredits(token: String, teamID: String?) async throws -> HTTPResponse {
        let url = teamID.map { Self.creditsURL.appending(queryItems: [URLQueryItem(name: "teamId", value: $0)]) } ?? Self.creditsURL
        return try await http.get(url, bearer: token.trimmed, headers: Self.headers)
    }

    /// The default team first, then the other teams in list order. A team Vercel marks `limited` (one
    /// that needs SAML or MFA again) can't be read with this sign-in, so it's left out.
    func teams(accessToken: String) async throws -> (teams: [VercelTeam], hasMore: Bool) {
        async let preferred = defaultTeamID(accessToken: accessToken)
        let response = try await http.get(Self.teamsURL, bearer: accessToken, headers: Self.headers)
        guard response.isSuccess else {
            AppLog.warn(LogTag.auth("vercel"), "team list failed with HTTP \(response.statusCode)")
            throw LoginError.requestFailed(response.statusCode)
        }
        guard let root = ProviderParse.jsonObject(response.body), let entries = root["teams"] as? [[String: Any]] else {
            throw LoginError.invalidResponse
        }
        let defaultID = await preferred
        var teams: [VercelTeam] = []
        var foundDefault = false
        for entry in entries {
            guard let id = ProviderParse.text(entry["id"]) else { continue }
            if id == defaultID { foundDefault = true }
            guard ProviderParse.bool(entry["limited"]) != true else { continue }
            let team = VercelTeam(id: id, name: ProviderParse.text(entry["name"]) ?? ProviderParse.text(entry["slug"]) ?? id)
            if id == defaultID { teams.insert(team, at: 0) } else { teams.append(team) }
        }
        // Some personal scopes appear only on /v2/user. Never re-add a listed but limited team.
        if let defaultID, !foundDefault {
            teams.insert(VercelTeam(id: defaultID, name: defaultID), at: 0)
        }
        let pagination = root["pagination"] as? [String: Any]
        return (teams, pagination?["next"] is NSNumber)
    }

    /// The team Vercel opens the account on, or nil when the user read fails or names none.
    private func defaultTeamID(accessToken: String) async -> String? {
        do {
            let response = try await http.get(Self.userURL, bearer: accessToken, headers: Self.headers)
            guard response.isSuccess else {
                AppLog.warn(LogTag.auth("vercel"), "user read failed with HTTP \(response.statusCode); no default team")
                return nil
            }
            return ProviderParse.text((ProviderParse.jsonObject(response.body)?["user"] as? [String: Any])?["defaultTeamId"])
        } catch {
            AppLog.warn(LogTag.auth("vercel"), "user read failed; no default team: \(error.logDescription)")
            return nil
        }
    }

    private static let headers = ["Accept": "application/json", "User-Agent": "OpenUsage"]
}
