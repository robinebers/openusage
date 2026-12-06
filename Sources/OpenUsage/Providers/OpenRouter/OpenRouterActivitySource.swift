import Foundation

/// Reads a Management key's `/api/v1/activity`, which ends at yesterday, so today is never read:
/// `?date=` when one day is due, else the last 30 finished UTC days, in one call either way.
struct OpenRouterActivitySource: UsageHistorySource {
    var client: OpenRouterUsageClient
    var apiKey: String
    var accountID: String

    var calendar: Calendar { OpenRouterUsageMapper.utc }
    /// Hourly, so history adds one call an hour per account.
    var rereadInterval: TimeInterval? { RefreshSetting.secondaryReadInterval }

    func read(_ due: [Date], asOf: Date) async -> (days: [Date: UsageDay], rateLimitedFor: TimeInterval?) {
        let days = due.filter { $0 < calendar.startOfDay(for: asOf) }
        guard !days.isEmpty else { return ([:], nil) }
        return await readDays(days, label: "\(accountID) activity", tag: LogTag.plugin("openrouter"), request: {
            try await client.activity(apiKey: apiKey, date: days.count == 1 ? days.first : nil)
        }, parse: OpenRouterUsageMapper.activityDays) { read, day in
            read[day] ?? OpenRouterUsageMapper.quietDay
        }
    }
}
