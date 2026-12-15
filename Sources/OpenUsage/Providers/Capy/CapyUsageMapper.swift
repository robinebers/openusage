import Foundation

extension AccountProviderRuntime {
    func refreshCapy(_ credential: AccountCredential) async throws -> ProviderUsage {
        guard case .oauth(let saved) = credential, let session = saved.extras[CapyLogin.sessionKey],
              let organization = saved.extras[CapyLogin.organizationKey] else { throw ProviderError.signInExpired(.capy) }
        let tokens = try await freshTokens(credential, grant: CapyLogin.refresh(session: session))
        let date = now()
        let client = CapyUsageClient(http: http)
        let usage = try await client.fetch(token: tokens.accessToken, organization: organization, now: date)
        let days = try await client.modelDays(token: tokens.accessToken, organization: organization, now: date)
        return CapyUsageMapper.map(usage, days: days, now: date)
    }
}

enum CapyUsageMapper {
    /// `days` adds each window's models and tokens by kind; the window totals come from `usage`.
    static func map(_ usage: CapyUsage, days: [Date: UsageDay] = [:], now: Date) -> ProviderUsage {
        let lines = [
            balance("Credits", usage.credits, format: .dollars),
            balance("Reviews", usage.reviewCredits, format: .count(suffix: "")),
            balance("Minutes", usage.machineMinutes, format: .count(suffix: ""))
        ].compactMap(\.self)
        var history = UsageHistory(calendar: .utc, asOf: now, days: days)
        history.reported = [
            .today: usage.today.historyTotals,
            .yesterday: usage.yesterday.historyTotals,
            .lastDays(30): usage.last30Days.historyTotals
        ]
        return ProviderUsage(lines: lines, history: history)
    }

    private static func balance(_ label: String, _ balance: CapyUsage.Balance?, format: ProgressFormat) -> MetricLine? {
        guard let balance else { return nil }
        if balance.unlimited { return .badge(label: label, text: String(localized: "Unlimited")) }
        guard let remaining = balance.remaining else { return nil }
        guard let granted = balance.granted, granted > 0, remaining >= 0, remaining <= granted else {
            return .values(label: label, values: [MetricValue(number: remaining, kind: format.metricKind, label: "left")])
        }
        return .progress(label: label, used: granted - remaining, limit: granted, format: format, resetsAt: balance.resetsAt)
    }
}

private extension CapyUsage.Totals {
    var historyTotals: UsageTotals {
        UsageTotals(values: [.spend: dollars, .tokens: Double(tokens)])
    }
}
