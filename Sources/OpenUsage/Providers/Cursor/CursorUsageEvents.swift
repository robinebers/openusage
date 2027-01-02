import Foundation

/// One local day of Cursor's usage events, summed as its pages arrive so no event is kept.
struct CursorUsageEvents {
    /// On-demand usage, the only kind Cursor bills. Included, errored, and free events carry a
    /// `chargedCents` too, but for them it is the value taken from the plan, not a charge.
    private static let chargeableKind = "USAGE_EVENT_KIND_USAGE_BASED"
    /// Cursor names each kind of token in `tokenUsage` as its measure is named.
    private static let tokenKinds: [UsageMeasure] = [.inputTokens, .cacheReadTokens, .cacheWriteTokens, .outputTokens]
    private static let zero = UsageTotals.zero([.spend, .usageEvents, .tokens] + tokenKinds)

    private var totals = zero
    private var models: [String: UsageTotals] = [:]

    /// A day with no events reports zeros, and so does a model for what none of its events reported.
    var day: UsageDay { UsageDay(totals: totals, byModel: CursorModelFamily.grouped(models)) }

    /// Adds a page's events, and returns how many it held and how many Cursor counts in the whole day.
    /// Nil when the page or any event on it is not what Cursor sends, or an event is outside the day that
    /// starts at `start`; the sum then holds part of a page and must be dropped. Cursor leaves out an empty
    /// event list, a zero `chargedCents`, and a zero token kind. An event without `tokenUsage` counts zero tokens.
    mutating func add(page data: Data, of start: Date, calendar: Calendar) -> (events: Int, total: Int)? {
        guard let object = ProviderParse.jsonObject(data),
              let total = ProviderParse.number(object["totalUsageEventsCount"]),
              total >= 0, total.rounded() == total, total < 1e15,
              let events = (object["usageEventsDisplay"] ?? [Any]()) as? [[String: Any]]
        else { return nil }

        for event in events {
            guard let milliseconds = ProviderParse.number(event["timestamp"]), milliseconds >= 0,
                  calendar.startOfDay(for: Date(timeIntervalSince1970: milliseconds / 1000)) == start,
                  let usage = (event["tokenUsage"] ?? [String: Any]()) as? [String: Any]
            else { return nil }
            var amounts: [UsageMeasure: Double] = [.usageEvents: 1]
            if event["kind"] as? String == Self.chargeableKind, event["isChargeable"] as? Bool != false,
               let rawCents = event["chargedCents"] {
                guard let cents = ProviderParse.number(rawCents), cents >= 0 else { return nil }
                amounts[.spend] = cents / 100
            }
            for kind in Self.tokenKinds {
                guard let rawCount = usage[kind.rawValue] else { continue }
                guard let count = ProviderParse.number(rawCount), count >= 0 else { return nil }
                amounts[kind] = count
                amounts[.tokens, default: 0] += count
            }
            totals.values.merge(amounts, uniquingKeysWith: +)
            if let model = event["model"] as? String {
                models[model, default: Self.zero].values.merge(amounts, uniquingKeysWith: +)
            }
        }
        return (events.count, Int(total))
    }
}
