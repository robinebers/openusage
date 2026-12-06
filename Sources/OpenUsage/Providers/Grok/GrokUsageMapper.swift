import Foundation

enum GrokUsageMapper {
    /// Grok's credits config is proto-JSON, which leaves out a zero-valued field: an absent percent or cap
    /// is a genuine 0, while a present one that is not a number is a schema change and throws.
    static func mapCreditsConfig(_ response: HTTPResponse) throws -> ProviderUsage {
        if response.statusCode == 412,
           (ProviderParse.jsonObject(response.body)?["error"] as? String)?.localizedCaseInsensitiveContains("no personal team") == true {
            let notice: LocalizedStringResource = "Grok team accounts have no personal quota."
            return ProviderUsage(lines: [], notice: notice.key)
        }
        try ProviderError.requireSuccess(response, kind: .grok)
        guard let config = ProviderParse.jsonObject(response.body)?["config"] as? [String: Any],
              let period = config["currentPeriod"] as? [String: Any],
              let periodType = (period["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !periodType.isEmpty,
              let start = ProviderParse.date(period["start"]),
              let end = ProviderParse.date(period["end"]),
              end > start
        else {
            throw ProviderError.invalidResponse
        }
        let usedPercent = try zeroWhenAbsent(config["creditUsagePercent"])
        var capCents = 0.0
        if let rawCap = config["onDemandCap"] {
            guard let cap = rawCap as? [String: Any] else { throw ProviderError.invalidResponse }
            capCents = try zeroWhenAbsent(cap["val"])
            guard ProviderParse.int(capCents) != nil else { throw ProviderError.invalidResponse }
        }

        var lines: [MetricLine] = []
        if periodType == "USAGE_PERIOD_TYPE_WEEKLY" {
            let periodMs = Int((end.timeIntervalSince(start) * 1000).rounded())
            lines.append(.percent("Weekly limit", ProviderParse.clampPercent(usedPercent), resetsAt: end, periodMs: periodMs))
        }
        if capCents > 0 {
            let cap = MetricFormatter.number(ProviderParse.centsToDollars(capCents), kind: .dollars, style: .row)
            lines.append(.badge(label: "Pay-as-you-go cap", text: cap))
        }
        return ProviderUsage(lines: lines)
    }

    private static func zeroWhenAbsent(_ value: Any?) throws -> Double {
        guard let value else { return 0 }
        guard let number = ProviderParse.number(value) else { throw ProviderError.invalidResponse }
        return number
    }

    static func planName(from response: HTTPResponse) -> String? {
        guard (200..<300).contains(response.statusCode),
              let body = ProviderParse.jsonObject(response.body),
              let plan = body["subscription_tier_display"] as? String
        else {
            return nil
        }
        let trimmed = plan.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
