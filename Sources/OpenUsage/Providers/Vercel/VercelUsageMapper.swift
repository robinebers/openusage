import Foundation

extension AccountProviderRuntime {
    /// A sign-in names its team on each read; an API key belongs to one team and names none.
    func refreshVercel(_ credential: AccountCredential) async throws -> ProviderUsage {
        let client = VercelUsageClient(http: http)
        let response: HTTPResponse
        if case .apiKey(let key) = credential {
            response = try await client.fetchCredits(token: key, teamID: nil)
            if ProviderError.isAuthFailure(response) { throw ProviderError.keyRejected("\(ProviderKind.vercel.displayName) rejected the API key.") }
        } else {
            response = try await authorizedRead(credential, grant: VercelLogin.refresh) { tokens in
                try await client.fetchCredits(token: tokens.accessToken, teamID: tokens.extras[VercelLogin.teamKey])
            }.response
        }
        try ProviderError.requireSuccess(response, kind: .vercel)
        return try VercelUsageMapper.map(response.body)
    }
}

/// AI Gateway's credits answer for a team, in the shape fx reads it. Amounts are decimal strings in dollars:
///
///     {"balance":"12.5","total_used":"40","token_pass":{"granted":"5","remaining":"3.75",
///      "resets_at":"2027-01-01T00:00:00.000Z","window":{"limit":"1","used":"0.25",
///      "started_at":"2026-12-18T12:40:00.000Z","resets_at":"2026-12-18T17:40:00.000Z"}}}
///
/// `granted` is this period's Token Pass credit (the plan's price, or less in a prorated first month) and
/// `remaining` what's left of it. `window` is the 5-hour window of the $5 plan; Token Pass Plus has none.
/// A window that no request has opened yet has spent nothing and has no times. `balance` is the team's
/// AI Gateway credits, which standard keys and sign-ins spend once Token Pass runs out.
enum VercelUsageMapper {
    static let plan = "Token Pass"
    static let plusPlan = "Token Pass Plus"

    static func map(_ body: Data) throws -> ProviderUsage {
        guard let root = ProviderParse.jsonObject(body) else { throw ProviderError.invalidResponse }
        guard let (pass, granted, remaining) = try tokenPass(in: root) else {
            throw ProviderError.unavailable("This Vercel team has no Token Pass. Subscribe on the Token Pass tab in AI Gateway.")
        }
        var lines: [MetricLine] = []
        // Once the month's credit is used up, no new window opens until it resets, as fx shows it.
        if remaining.map({ $0 > 0 }) ?? true, let window = pass["window"] as? [String: Any], let line = sessionLine(window) {
            lines.append(line)
        }
        // The reset alone cannot tell us when a prorated grant began. Leave Monthly unpaced.
        if let granted, granted > 0, let remaining {
            lines.append(.percent(
                "Monthly", ProviderParse.clampPercent((granted - remaining) / granted * 100),
                resetsAt: ProviderParse.date(pass["resets_at"])
            ))
        }
        if let balance = ProviderParse.number(root["balance"]) {
            lines.append(.values(label: "AI Gateway Credits", values: [MetricValue(number: max(0, balance), kind: .dollars)]))
        }
        guard !lines.isEmpty else { throw ProviderError.invalidResponse }
        let noWindow = pass["window"] == nil || pass["window"] is NSNull
        return ProviderUsage(plan: noWindow && (remaining ?? 0) > 0 ? plusPlan : plan, lines: lines)
    }

    /// Whether a credits answer has a Token Pass; it throws for one that isn't a credits answer.
    static func hasTokenPass(_ body: Data) throws -> Bool {
        guard let root = ProviderParse.jsonObject(body) else { throw ProviderError.invalidResponse }
        return try tokenPass(in: root) != nil
    }

    /// The team's Token Pass. A null or absent `token_pass`, as an older AI Gateway sends, is none.
    private static func tokenPass(in root: [String: Any]) throws -> ([String: Any], Double?, Double?)? {
        guard let value = root["token_pass"], !(value is NSNull) else {
            guard ProviderParse.number(root["balance"]) != nil else { throw ProviderError.invalidResponse }
            return nil
        }
        guard let pass = value as? [String: Any] else { throw ProviderError.invalidResponse }
        let granted = ProviderParse.number(pass["granted"])
        let remaining = ProviderParse.number(pass["remaining"])
        // Gateway can return a null credit amount while the window and balance are still readable.
        guard granted != nil || remaining != nil || (pass["window"] as? [String: Any]).flatMap(sessionLine) != nil else {
            throw ProviderError.invalidResponse
        }
        return (pass, granted, remaining)
    }

    /// The share of the 5-hour window spent, from its own `used` and `limit`.
    private static func sessionLine(_ window: [String: Any]) -> MetricLine? {
        guard let used = ProviderParse.number(window["used"]), let limit = ProviderParse.number(window["limit"]), limit > 0 else {
            return nil
        }
        return .percent(
            "Session", ProviderParse.clampPercent(used / limit * 100),
            resetsAt: ProviderParse.date(window["resets_at"]), periodMs: MetricPeriod.sessionMs
        )
    }
}
