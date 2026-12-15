import Foundation

extension AccountProviderRuntime {
    func refreshCapy(_ credential: AccountCredential) async throws -> ProviderUsage {
        guard case .apiKey(let key) = credential else { throw ProviderError.signInExpired(.capy) }
        let client = CapyUsageClient(http: http)
        let balance = try await client.balanceBody(key: key)
        let usage = try CapyUsageClient.usage(fromBalance: balance)
        planBodyRead.record(balance, at: now())
        let date = now()
        return CapyUsageMapper.map(usage, days: try await client.days(key: key, now: date), now: date)
    }
}

enum CapyUsageMapper {
    static func map(_ usage: CapyUsage, days: [Date: UsageDay] = [:], now: Date) -> ProviderUsage {
        let lines = [
            balance("Credits", usage.credits, format: .dollars),
            balance("Reviews", usage.reviewCredits, format: .count(suffix: "")),
            balance("Minutes", usage.machineMinutes, format: .count(suffix: ""))
        ].compactMap(\.self)
        return ProviderUsage(lines: lines, history: UsageHistory(calendar: .utc, asOf: now, days: days))
    }

    /// The organization a balance answer names, so a new account is named after it.
    static func organizationName(fromBalance data: Data) -> String? {
        (try? CapyUsageClient.usage(fromBalance: data))?.organization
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
