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
    /// The most teams the sign-in checks for a Token Pass, including the default team.
    static let maxCheckedTeams = 20
    var http: any HTTPClient = URLSessionHTTPClient()
    var savedTeamID: String?

    static func savedTeam(in credential: AccountCredential?) throws -> String {
        guard case .oauth(let tokens) = credential, let id = ProviderParse.text(tokens.extras[teamKey]) else {
            AppLog.warn(LogTag.auth("vercel"), "cannot confirm the saved team for sign-in")
            throw LoginError.failed("OpenUsage can’t confirm the saved Vercel team. Add the account again.")
        }
        return id
    }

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
        // replaceCredential validates the saved team's usage before committing the new tokens.
        let team: VercelTeam
        if let savedTeamID {
            team = VercelTeam(id: savedTeamID, name: savedTeamID)
        } else {
            team = try await tokenPassTeam(accessToken: token.accessToken)
        }
        return (team.name, .oauth(token.tokens(extras: [OAuthTokens.identityKey: "vercel:\(team.id)", Self.teamKey: team.id])))
    }

    /// The team the account reads: the default team when it has a Token Pass, else the first listed team
    /// that has one.
    func tokenPassTeam(accessToken: String) async throws -> VercelTeam {
        let client = VercelUsageClient(http: http)
        let (teams, hasMore, hasLimited) = try await client.teams(accessToken: accessToken)
        let checked = teams.prefix(Self.maxCheckedTeams)
        guard !checked.isEmpty || hasLimited else { throw LoginError.failed("Vercel listed no teams this sign-in can read.") }
        var refused = hasLimited
        var unknown = false
        // Keep list priority independent of response order, and stop once a batch has a match.
        let batchSize = 4
        for start in stride(from: 0, to: checked.count, by: batchSize) {
            try Task.checkCancellation()
            let batch = checked.dropFirst(start).prefix(batchSize)
            let results = await withTaskGroup(of: (Int, PassCheck).self) { group in
                for index in batch.indices {
                    let team = batch[index]
                    group.addTask { (index, await Self.checkPass(team, accessToken: accessToken, client: client)) }
                }
                var results: [(Int, PassCheck)] = []
                for await result in group { results.append(result) }
                return results
            }
            for (index, result) in results.sorted(by: { $0.0 < $1.0 }) {
                switch result {
                case .active: return batch[index]
                case .refused: refused = true
                case .unknown: unknown = true
                case .failed:
                    // An earlier team might have a pass. A later match cannot safely replace it.
                    throw LoginError.failed("OpenUsage couldn’t check every Vercel team for a Token Pass. Click Try Again.")
                case .absent: break
                }
            }
        }
        if !checked.isEmpty && (teams.count > checked.count || hasMore) {
            throw LoginError.failed("OpenUsage checked only the first \(checked.count) Vercel teams. Use an AI Gateway API key for another team.")
        }
        if refused {
            throw LoginError.failed("Vercel denied access to one or more teams. Use an AI Gateway API key for your Token Pass team.")
        }
        if unknown {
            throw LoginError.failed("OpenUsage couldn’t check every Vercel team for a Token Pass. Click Try Again or use an AI Gateway API key.")
        }
        throw LoginError.failed("None of your Vercel teams has a Token Pass. Subscribe on the Token Pass tab in AI Gateway, then try again.")
    }

    /// Only a successful credits answer can say a team has no pass. `unknown` is a 4xx that is neither a
    /// refusal nor temporary: it doesn't stop the scan, and it isn't reported as a missing pass.
    private enum PassCheck { case active, absent, refused, unknown, failed }

    private static func checkPass(_ team: VercelTeam, accessToken: String, client: VercelUsageClient) async -> PassCheck {
        do {
            let response = try await client.fetchCredits(token: accessToken, teamID: team.id)
            guard response.isSuccess else {
                AppLog.warn(LogTag.auth("vercel"), "Token Pass check of a team failed with HTTP \(response.statusCode)")
                switch response.statusCode {
                case 401, 403: return .refused
                case 408, 425, 429: return .failed
                case 400..<500: return .unknown
                default: return .failed
                }
            }
            return try VercelUsageMapper.hasTokenPass(response.body) ? .active : .absent
        } catch {
            AppLog.warn(LogTag.auth("vercel"), "Token Pass check of a team failed: \(error.logDescription)")
            return .failed
        }
    }

    static func refresh(_ refreshToken: String, http: any HTTPClient, now: Date) async throws -> OAuthGrant {
        try await OAuthTokenResponse.renewed(refreshToken, clientID: clientID, at: tokenURL, kind: .vercel, http: http).grant(now: now)
    }
}
