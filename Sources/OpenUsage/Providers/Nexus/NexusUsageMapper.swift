import Foundation

extension AccountProviderRuntime {
    /// Whose key it is and the plan's name are read once an hour; the usage on every refresh.
    func refreshNexus(_ credential: AccountCredential) async throws -> ProviderUsage {
        guard case .apiKey(let key) = credential else { throw ProviderError.invalidResponse }
        let client = NexusUsageClient(http: http)
        let user: NexusUser
        if let known = nexusUserRead.value, !nexusUserRead.isDue(at: now()) {
            user = known
        } else {
            user = try await client.user(apiKey: key)
            nexusUserRead.record(user, at: now())
        }
        let response = try await client.fetchUsage(of: user, apiKey: key)
        // The key was accepted within the hour, so any of these says its account has no Nexus plan. Forgetting
        // the user checks the key again next time, which reports one revoked since as rejected.
        if [400, 403, 404].contains(response.statusCode) {
            nexusUserRead.forget()
            throw ProviderError.unavailable("This key has no active Nexus plan. Use an API key from Nexus settings, not a Fireworks platform key.")
        }
        try ProviderError.requireSuccess(response, kind: .nexus)
        let lines = try NexusUsageMapper.lines(response.body)
        if planRead.isDue(at: now()) {
            var plan: String?
            do {
                plan = NexusUsageMapper.plan(try ProviderError.requireSuccessJSON(await client.fetchPlans(of: user, apiKey: key), kind: .nexus))
            } catch {
                AppLog.warn(LogTag.plugin("nexus"), "plan lookup failed; retrying in an hour: \(error.logDescription)")
            }
            planRead.record(plan, at: now())
        }
        return ProviderUsage(plan: planRead.value, lines: lines)
    }
}

/// A Nexus user's plan usage:
///
///     {"monthly":{"startTime":"2026-12-29T00:00:00Z","endTime":"2027-01-29T00:00:00Z","usedPercent":48.87},
///      "rollingWindow":{"startTime":"2026-12-29T10:16:17Z","endTime":"2026-12-29T15:16:17Z","usedPercent":2.4},
///      "overageStatus":"OVERAGE_STATUS_DISABLED"}
///
/// `usedPercent` runs from 0 to 100, so 0.02 is a fiftieth of a percent, and can end slightly over.
/// `rollingWindow` is the 5-hour session, null until a request opens one. `monthly` is the billing period,
/// which starts on the day the plan did and is about a week long on a trial.
enum NexusUsageMapper {
    static func lines(_ body: Data) throws -> [MetricLine] {
        guard let root = ProviderParse.jsonObject(body) else { throw ProviderError.invalidResponse }
        let monthly = try window("Monthly", root["monthly"])
        let session = try window("Session", root["rollingWindow"], periodMs: MetricPeriod.sessionMs)
        // An Enterprise plan is billed by usage and has no limits.
        guard monthly != nil || session != nil else {
            throw ProviderError.unavailable("Nexus reports no usage limits for this plan.")
        }
        return [session ?? .percent("Session", 0, resetsAt: nil, periodMs: MetricPeriod.sessionMs), monthly].compactMap { $0 }
    }

    /// The plan in force. Max and Ultra are levels of the PRO tier; TEAMS is sold as Team.
    static func plan(_ root: [String: Any]) -> String? {
        let plans = root["nexusPlans"] as? [[String: Any]] ?? []
        guard let plan = plans.first(where: { ["ACTIVE", "CANCELING"].contains($0["state"] as? String) }) else { return nil }
        let level = ProviderParse.text(plan["level"]).flatMap { ["STANDARD", "LEVEL_UNSPECIFIED"].contains($0) ? nil : $0 }
        guard let name = level ?? ProviderParse.text(plan["tier"]), name != "TIER_UNSPECIFIED" else { return nil }
        return name == "TEAMS" ? "Team" : name.capitalized
    }

    /// One limit's meter; nil when Nexus reports none.
    private static func window(_ label: String, _ value: Any?, periodMs: Int? = nil) throws -> MetricLine? {
        guard let value, !(value is NSNull) else { return nil }
        guard let window = value as? [String: Any], let used = ProviderParse.number(window["usedPercent"]) else {
            throw ProviderError.invalidResponse
        }
        let end = ProviderParse.date(window["endTime"])
        var period = periodMs
        if period == nil, let end, let start = ProviderParse.date(window["startTime"]), end > start {
            period = ProviderParse.int(end.timeIntervalSince(start) * 1000)
        }
        return .percent(label, ProviderParse.clampPercent(used), resetsAt: end, periodMs: period)
    }
}
