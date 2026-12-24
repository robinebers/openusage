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

    /// The teams the sign-in can use, in the order Vercel lists them. A team Vercel marks `limited` (one
    /// that needs SAML or MFA again) can't be read with this sign-in, so it's left out.
    func teams(accessToken: String) async throws -> [VercelTeam] {
        let response = try await http.get(Self.teamsURL, bearer: accessToken, headers: Self.headers)
        guard response.isSuccess else {
            AppLog.warn(LogTag.auth("vercel"), "team list failed with HTTP \(response.statusCode)")
            throw LoginError.requestFailed(response.statusCode)
        }
        guard let entries = ProviderParse.jsonObject(response.body)?["teams"] as? [[String: Any]] else {
            throw LoginError.invalidResponse
        }
        return entries.compactMap { entry in
            guard let id = ProviderParse.text(entry["id"]), ProviderParse.bool(entry["limited"]) != true else { return nil }
            return VercelTeam(id: id, name: ProviderParse.text(entry["name"]) ?? ProviderParse.text(entry["slug"]) ?? id)
        }
    }

    /// The team Vercel opens the account on, or nil when the user read fails or names none.
    func defaultTeamID(accessToken: String) async -> String? {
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
