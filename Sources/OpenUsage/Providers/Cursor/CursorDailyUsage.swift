import Foundation

/// Unified accounts report UTC days across the user's products. The dashboard reads its
/// totals by usage type. The model chart can overlap and is only useful for Top Models.
struct CursorDailyUsage: UsageHistorySource {
    enum Grouping: String { case usageType, model }

    let client: CursorUsageClient
    let accountID: String
    let calendar = Calendar.utc

    private static let quietDay = UsageDay(totals: .zero([.spend, .tokens]))

    func read(_ days: [Date], asOf: Date) async -> (days: [Date: UsageDay], rateLimitedFor: TimeInterval?) {
        guard let start = days.min(), let last = days.max(),
              let end = calendar.date(byAdding: .day, value: 1, to: last) else { return ([:], nil) }

        func report(by grouping: Grouping) async -> (days: [Date: UsageDay], rateLimitedFor: TimeInterval?) {
            await readDays(
                days, label: "\(accountID) daily usage by \(grouping.rawValue)", tag: LogTag.plugin("cursor"),
                rateLimitedAsOf: asOf,
                request: { try await client.dailyUsage(start: start, end: end, groupBy: grouping) },
                parse: { Self.parse($0, start: start, end: end, groupBy: grouping) },
                day: { $0[$1] ?? Self.quietDay }
            )
        }

        var totals = await report(by: .usageType)
        guard !Task.isCancelled, totals.days.values.contains(where: { $0.totals != Self.quietDay.totals }) else {
            return totals
        }
        let models = await report(by: .model)
        for (date, detail) in models.days {
            totals.days[date]?.byModel = detail.byModel.map(CursorModelFamily.grouped)
        }
        return (totals.days, models.rateLimitedFor)
    }

    static func parse(_ data: Data, start: Date, end: Date, groupBy: Grouping) -> [Date: UsageDay]? {
        guard let report = ProviderParse.jsonObject(data), report["availability"] as? String == "available",
              ProviderParse.date(report["startTime"]) == start, ProviderParse.date(report["endTime"]) == end,
              var series = report["series"] as? [[String: Any]] else { return nil }

        if groupBy == .usageType, let other = report["other"] as? [String: Any] { series.append(other) }
        var days: [Date: UsageDay] = [:]
        for group in series {
            // Neither the chart's "Other" label nor its separate remainder identifies a model.
            let model = ProviderParse.text((group["dimensions"] as? [String: Any])?["model"])
            if groupBy == .model, model == nil || model == "Other" { continue }
            guard let points = group["points"] as? [[String: Any]] else {
                guard ProviderParse.number(group["totalTokens"]) == 0,
                      ProviderParse.number(group["totalContractedCost"]) == 0 else { return nil }
                continue
            }
            for point in points {
                guard let day = ProviderParse.date(point["dayStartTime"]), start <= day, day < end,
                      Calendar.utc.startOfDay(for: day) == day,
                      let count = ProviderParse.number(point["tokens"]), count >= 0, count.rounded() == count,
                      let amount = ProviderParse.number(point["contractedCost"]), amount >= 0 else { return nil }
                guard count > 0 || amount > 0 else { continue }
                let values = UsageTotals(values: [.tokens: count, .spend: amount])
                if groupBy == .model, let model {
                    days[day, default: Self.quietDay].add(UsageDay(totals: UsageTotals(), byModel: [model: values]))
                } else {
                    days[day, default: Self.quietDay].add(UsageDay(totals: values))
                }
            }
        }

        // Only a complete totals report establishes that omitted days had zero activity.
        if groupBy == .usageType {
            let sum = days.values.reduce(quietDay.totals) { $0.adding($1.totals) }
            guard let tokens = ProviderParse.number(report["totalTokens"]), tokens == sum[.tokens],
                  let cost = ProviderParse.number(report["totalContractedCost"]), cost >= 0,
                  let charged = sum[.spend], abs(charged - cost) < 0.000001 else { return nil }
        }
        return days
    }
}
