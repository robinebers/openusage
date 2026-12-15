import Foundation

enum ZAIUsageMapper {
    static func map(quotaBody: Data, subscriptionBody: Data?) throws -> ProviderUsage {
        let plan = subscriptionBody.flatMap { planName(from: $0) }
        return ProviderUsage(plan: plan, lines: try mapQuota(quotaBody))
    }

    static func mapTeam(quotaBody: Data) throws -> ProviderUsage {
        let limits = try quotaLimits(quotaBody, team: true)
        let lines: [MetricLine] = [
            (label: "Session", unit: 3.0, number: 5.0, period: MetricPeriod.sessionMs),
            (label: "Weekly", unit: 6.0, number: 1.0, period: MetricPeriod.weekMs)
        ].compactMap { window in
            let matching = limits.filter {
                ($0["type"] as? String) == "CREDIT_LIMIT"
                    && ProviderParse.number($0["unit"]) == window.unit
                    && ProviderParse.number($0["number"]) == window.number
            }
            guard matching.count == 1, let entry = matching.first,
                  let limit = ProviderParse.number(entry["usage"]), limit > 0,
                  let remaining = ProviderParse.number(entry["remaining"]), (0...limit).contains(remaining) else {
                return nil
            }

            let used = (limit - remaining) / limit * 100
            let reset = resetDate(entry).flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
            return .percent(window.label, used, resetsAt: reset, periodMs: window.period)
        }
        guard !lines.isEmpty else { throw missingTeamQuota }

        return ProviderUsage(plan: nil, lines: lines)
    }

    static func mapQuota(_ body: Data) throws -> [MetricLine] {
        let limits = try quotaLimits(body, team: false)
        var lines: [MetricLine] = []
        for entry in limits {
            let type = (entry["type"] as? String) ?? (entry["name"] as? String)
            if type == "CREDIT_LIMIT" || type == "TOKENS_LIMIT", let line = try tokenLine(entry) { lines.append(line) }
        }
        if let web = findLimit(limits, type: "TIME_LIMIT") {
            lines.append(try webSearchLine(from: web))
        }
        return lines
    }

    static let missingTeamQuota = ProviderError.unavailable(
        "No Z.ai Team quota is available. Check the Team Plan key, Organization ID, and Project ID."
    )

    private static func quotaLimits(_ body: Data, team: Bool) throws -> [[String: Any]] {
        guard let root = ProviderParse.jsonObject(body) else {
            throw ProviderError.invalidResponse
        }
        if team, (root["success"] as? Bool) == false {
            if (root["code"] as? Int) == 401 { throw ProviderError.signInExpired(.zai) }
            if (root["code"] as? Int) == 403
                || (root["msg"] as? String)?.localizedCaseInsensitiveContains("coding plan") == true {
                throw missingTeamQuota
            }

            throw ProviderError.invalidResponse
        }
        if (root["success"] as? Bool) == false,
           (root["msg"] as? String)?.localizedCaseInsensitiveContains("coding plan") == true {
            throw ProviderError.unavailable("No active GLM Coding Plan. Subscribe at z.ai/subscribe to see usage.")
        }
        if (root["success"] as? Bool) == false, (root["code"] as? Int) == 401 {
            throw ProviderError.signInExpired(.zai)
        }
        guard let container = (root["data"] ?? root) as? [String: Any],
              let limits = container["limits"] as? [[String: Any]] else {
            if team, (root["success"] as? Bool) == true, let data = root["data"] as? [String: Any], data.isEmpty {
                throw missingTeamQuota
            }

            throw ProviderError.invalidResponse
        }

        return limits
    }

    static func planName(from body: Data) -> String? {
        guard let root = ProviderParse.jsonObject(body),
              let list = root["data"] as? [[String: Any]],
              let first = list.first,
              let name = (first["productName"] as? String)?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        else {
            return nil
        }
        return name
    }

    /// A token limit's meter, named by the length of its window; nil for a unit this doesn't know.
    private static func tokenLine(_ entry: [String: Any]) throws -> MetricLine? {
        guard let unit = ProviderParse.number(entry["unit"]),
              let number = ProviderParse.number(entry["number"]),
              number > 0 else {
            throw ProviderError.invalidResponse
        }
        let unitMs: Double
        switch unit {
        case 3: unitMs = 60 * 60 * 1000
        case 4: unitMs = 24 * 60 * 60 * 1000
        case 6: unitMs = 7 * 24 * 60 * 60 * 1000
        case 5: unitMs = 30 * 24 * 60 * 60 * 1000
        default: return nil
        }
        let duration = unitMs * number
        guard duration >= 1, let periodMs = ProviderParse.int(duration),
              let percentage = ProviderParse.number(entry["percentage"]) else {
            throw ProviderError.invalidResponse
        }
        let label = periodMs < MetricPeriod.dayMs ? "Session" : "Weekly"
        return .percent(label, ProviderParse.clampPercent(percentage), resetsAt: resetDate(entry), periodMs: periodMs)
    }

    private static func webSearchLine(from entry: [String: Any]) throws -> MetricLine {
        guard let used = ProviderParse.number(entry["currentValue"]),
              let limit = ProviderParse.number(entry["usage"]),
              used >= 0,
              limit >= 0 else {
            throw ProviderError.invalidResponse
        }
        return .progress(
            label: "Web Searches",
            used: used,
            limit: limit,
            format: .count(suffix: "searches"),
            resetsAt: resetDate(entry),
            periodDurationMs: MetricPeriod.monthMs
        )
    }

    /// A limit entry matches by `type` or `name`: Z.ai's payload has used either field across revisions.
    private static func findLimit(_ limits: [[String: Any]], type: String) -> [String: Any]? {
        limits.first { ($0["type"] as? String) == type || ($0["name"] as? String) == type }
    }

    private static func resetDate(_ entry: [String: Any]) -> Date? {
        ProviderParse.number(entry["nextResetTime"]).map { Date(timeIntervalSince1970: $0 / 1000) }
    }
}
