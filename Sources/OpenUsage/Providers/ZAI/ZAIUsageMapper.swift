import Foundation

enum ZAIUsageMapper {
    static func map(quotaBody: Data, subscriptionBody: Data?) throws -> ProviderUsage {
        let plan = subscriptionBody.flatMap { planName(from: $0) }
        return ProviderUsage(plan: plan, lines: try mapQuota(quotaBody))
    }

    static func mapQuota(_ body: Data) throws -> [MetricLine] {
        guard let root = ProviderParse.jsonObject(body) else {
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
            throw ProviderError.invalidResponse
        }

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
