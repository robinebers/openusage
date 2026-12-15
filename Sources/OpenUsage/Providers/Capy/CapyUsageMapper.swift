import Foundation

extension AccountProviderRuntime {
    func refreshCapy(_ credential: AccountCredential) async throws -> ProviderUsage {
        guard case .oauth(let saved) = credential, let session = saved.extras[CapyLogin.sessionKey],
              let organization = saved.extras[CapyLogin.organizationKey] else { throw ProviderError.signInExpired(.capy) }
        let tokens = try await freshTokens(credential, grant: CapyLogin.refresh(session: session))
        let date = now()
        let usage = try await CapyUsageClient(http: http).fetch(token: tokens.accessToken, organization: organization, now: date)
        return CapyUsageMapper.map(usage, now: date)
    }
}

enum CapyUsageMapper {
    static func map(_ usage: CapyUsage, now: Date) -> ProviderUsage {
        let lines = [
            balance("Credits", usage.credits, format: .dollars),
            balance("Review Credits", usage.reviewCredits, format: .count(suffix: "")),
            balance("Machine Minutes", usage.machineMinutes, format: .count(suffix: ""))
        ].compactMap(\.self)
        var history = UsageHistory(calendar: .utc, asOf: now)
        history.reported = [
            .today: usage.today.historyTotals,
            .yesterday: usage.yesterday.historyTotals,
            .lastDays(30): usage.last30Days.historyTotals
        ]
        return ProviderUsage(lines: lines, history: history, capyUsage: usage)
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
    /// The API value of all usage, like other providers' daily rows: what Capy billed plus the estimated value of
    /// usage through connected subscriptions and the organization's own keys.
    var historyTotals: UsageTotals {
        UsageTotals(values: [.spend: billedDollars + (connectedSubscription ?? 0) + (byok ?? 0), .tokens: Double(tokens)])
    }
}
