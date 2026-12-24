import Foundation

/// Vercel's device sign-in, under the public client of fx, Vercel's own coding agent, which reads Token Pass
/// the same way. It asks for what fx asks for: `openid offline_access`. A Token Pass belongs to a team, so the
/// sign-in checks the teams the account can reach and keeps one with a Token Pass: the account's default team
/// when it has one, else the first Vercel lists. The account takes the team's name, and each team is its own
/// account.
struct VercelLogin: ProviderLogin {
    static let clientID = "cl_zzh5hiOZbwJ9bfqEcYqPIJv3TaPaEYL0"
    static let deviceURL = URL(string: "https://api.vercel.com/login/oauth/device-authorization")!
    static let tokenURL = URL(string: "https://api.vercel.com/login/oauth/token")!
    static let scopes = "openid offline_access"
    /// Where the sign-in keeps the team it chose; every read names it.
    static let teamKey = "team_id"
    /// The most teams the sign-in checks for a Token Pass, in the order Vercel lists them.
    static let maxCheckedTeams = 20
    var http: any HTTPClient = URLSessionHTTPClient()

    func login(prompt: @Sendable (LoginPrompt) async -> Void, pastedCode: AsyncStream<String>) async throws -> (label: String, credential: AccountCredential) {
        let token = try await deviceAuthorization(
            provider: "Vercel",
            startURL: Self.deviceURL,
            tokenURL: Self.tokenURL,
            clientID: Self.clientID,
            scopes: Self.scopes,
            deniedMessage: "Vercel device sign-in was denied.",
            http: http,
            prompt: prompt
        )
        let team = try await tokenPassTeam(accessToken: token.accessToken)
        return (team.name, .oauth(token.tokens(extras: [OAuthTokens.identityKey: "vercel:\(team.id)", Self.teamKey: team.id])))
    }

    /// The team the account reads: the default team when it has a Token Pass, else the first listed team
    /// that has one.
    func tokenPassTeam(accessToken: String) async throws -> VercelTeam {
        let client = VercelUsageClient(http: http)
        let teams = try await client.teams(accessToken: accessToken)
        guard !teams.isEmpty else { throw LoginError.failed("Vercel listed no teams this sign-in can read.") }
        if teams.count > Self.maxCheckedTeams {
            AppLog.info(LogTag.auth("vercel"), "checking the first \(Self.maxCheckedTeams) of \(teams.count) teams for a Token Pass")
        }
        let checked = Array(teams.prefix(Self.maxCheckedTeams))
        async let defaultTeamID = client.defaultTeamID(accessToken: accessToken)
        let passes = await withTaskGroup(of: (Int, Bool?).self) { group -> [Bool?] in
            for (index, team) in checked.enumerated() {
                group.addTask { (index, await Self.hasTokenPass(team, accessToken: accessToken, client: client)) }
            }
            var answers = [Bool?](repeating: nil, count: checked.count)
            for await (index, answer) in group { answers[index] = answer }
            return answers
        }
        let withPass = checked.indices.filter { passes[$0] == true }.map { checked[$0] }
        if let preferred = await defaultTeamID, let team = withPass.first(where: { $0.id == preferred }) { return team }
        if let team = withPass.first { return team }
        if passes.contains(where: { $0 == nil }) {
            throw LoginError.failed("OpenUsage couldn’t check every Vercel team for a Token Pass. Click Try Again.")
        }
        throw LoginError.failed("None of your Vercel teams has a Token Pass. Subscribe on the Token Pass tab in AI Gateway, then try again.")
    }

    /// Whether the team has a Token Pass, or nil when the check fails.
    private static func hasTokenPass(_ team: VercelTeam, accessToken: String, client: VercelUsageClient) async -> Bool? {
        do {
            let response = try await client.fetchCredits(token: accessToken, teamID: team.id)
            guard response.isSuccess else {
                AppLog.warn(LogTag.auth("vercel"), "Token Pass check of a team failed with HTTP \(response.statusCode)")
                return nil
            }
            return try VercelUsageMapper.hasTokenPass(response.body)
        } catch {
            AppLog.warn(LogTag.auth("vercel"), "Token Pass check of a team failed: \(error.logDescription)")
            return nil
        }
    }

    static func refresh(_ refreshToken: String, http: any HTTPClient, now: Date) async throws -> OAuthGrant {
        try await OAuthTokenResponse.renewed(refreshToken, clientID: clientID, at: tokenURL, kind: .vercel, http: http).grant(now: now)
    }
}
