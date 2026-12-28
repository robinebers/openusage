import Foundation

/// Kiro's `GetUsageLimits` answer: one breakdown per resource, the `CREDIT` one holding the plan's monthly
/// credits, its bonus grants, and the overage spent past the plan. Times are Unix seconds, and the
/// `…WithPrecision` counters carry the fractions Kiro's dashboard shows.
///
///     {"subscriptionInfo":{"subscriptionTitle":"KIRO PRO"},"overageConfiguration":{"overageStatus":"ENABLED"},
///      "userInfo":{"email":"…","userId":"…"},
///      "usageBreakdownList":[{"resourceType":"CREDIT","currentUsageWithPrecision":120.5,"usageLimitWithPrecision":1000,
///        "currentOveragesWithPrecision":0,"overageCapWithPrecision":10000,"nextDateReset":1798761600,
///        "bonuses":[{"displayName":"Kiro holiday credits","currentUsage":0,"usageLimit":500,"expiresAt":1799366400,"status":"ACTIVE"}],
///        "freeTrialInfo":{"currentUsageWithPrecision":10,"usageLimitWithPrecision":500,"freeTrialExpiry":1799366400,"freeTrialStatus":"ACTIVE"}}]}
enum KiroUsageMapper {
    /// The bonus rows a card has room for. Kiro's dashboard has shown at most a handful of grants at once.
    static let bonusSlots = 6
    private static let credits = ProgressFormat.count(suffix: "credits")
    /// Unix seconds from 2001 to 2100: a value outside is a change of unit, not a date.
    private static let plausibleSeconds: ClosedRange<Double> = 1_000_000_000...4_102_444_800

    /// The line label of the bonus row in `slot`, counted from 1. Each reading titles it after its grant.
    static func bonusLabel(_ slot: Int) -> String { "Bonus \(slot)" }

    static func map(_ body: Data, now: Date = Date()) throws -> ProviderUsage {
        guard let json = ProviderParse.jsonObject(body), let breakdowns = json["usageBreakdownList"] as? [Any] else {
            throw ProviderError.invalidResponse
        }
        guard let credit = breakdowns.compactMap({ $0 as? [String: Any] }).first(where: { ProviderParse.text($0["resourceType"]) == "CREDIT" }) else {
            throw ProviderError.unavailable("Kiro reported no credits for this account.")
        }
        guard let used = amount(credit, "currentUsage"), let limit = amount(credit, "usageLimit") else {
            throw ProviderError.invalidResponse
        }
        // The usage Kiro reports includes the overage spent past the plan, which has its own row.
        let overage = amount(credit, "currentOverages") ?? 0
        let planUsed = max(0, used - overage)
        let resetsAt = date(credit["nextDateReset"]) ?? date(json["nextDateReset"])
        let grants = bonusGrants(credit, now: now)

        var usage = ProviderUsage(plan: plan(json), lines: [])
        if limit > 0 {
            usage.lines.append(.progress(label: "Credits", used: planUsed, limit: limit, format: credits, resetsAt: resetsAt))
        } else {
            // A pooled plan reports what was used, with no limit of its own.
            usage.lines.append(.values(label: "Credits", values: [MetricValue(number: planUsed, kind: .count, label: "used")]))
        }
        // Kiro spends bonus credits once the plan's run out, so the plan isn't used up while one has credits left.
        if grants.contains(where: { $0.used < $0.limit }) { usage.reserveBackedLines.insert("Credits") }
        if grants.count > bonusSlots {
            AppLog.warn(LogTag.plugin("kiro"), "Kiro reported \(grants.count) bonus grants; showing the first \(bonusSlots)")
        }
        for (index, grant) in grants.prefix(bonusSlots).enumerated() {
            let label = bonusLabel(index + 1)
            usage.lines.append(.progress(label: label, used: grant.used, limit: grant.limit, format: credits, resetsAt: grant.expiresAt))
            usage.lineTitles[label] = grant.title
        }
        let overageConfiguration = json["overageConfiguration"] as? [String: Any]
        if ProviderParse.text(overageConfiguration?["overageStatus"])?.uppercased() == "ENABLED",
           let cap = amount(credit, "overageCap"), cap > 0 {
            usage.lines.append(.progress(label: "Overage Credits", used: overage, limit: cap, format: credits, resetsAt: resetsAt))
        }
        return usage
    }

    /// The email and user id Kiro reports for the signed-in account. Kiro sends the email only to a read that asks.
    static func account(_ body: Data) -> (email: String?, userID: String?) {
        let user = ProviderParse.jsonObject(body)?["userInfo"] as? [String: Any]
        return (ProviderParse.text(user?["email"]), ProviderParse.text(user?["userId"]))
    }

    /// `KIRO PRO+` reads as `Kiro Pro+`.
    private static func plan(_ json: [String: Any]) -> String? {
        let info = json["subscriptionInfo"] as? [String: Any]
        return ProviderParse.text(info?["subscriptionTitle"])?.lowercased().capitalized(with: Locale(identifier: "en_US_POSIX"))
    }

    /// The bonus grants and free trial Kiro's dashboard lists, in Kiro's order: active ones and used-up
    /// (`EXHAUSTED`) ones. An expired grant, by its status or its date, is left out.
    private static func bonusGrants(_ credit: [String: Any], now: Date) -> [(title: String, used: Double, limit: Double, expiresAt: Date?)] {
        var grants: [(title: String, used: Double, limit: Double, expiresAt: Date?)] = []
        func add(_ grant: [String: Any], title: String, status: String, expiry: String) {
            let expiresAt = date(grant[expiry])
            guard ["ACTIVE", "EXHAUSTED"].contains(ProviderParse.text(grant[status])?.uppercased() ?? ""),
                  expiresAt.map({ $0 > now }) ?? true,
                  let used = amount(grant, "currentUsage"), let limit = amount(grant, "usageLimit"), limit > 0 else { return }
            grants.append((title, used, limit, expiresAt))
        }
        let bonusTitle: LocalizedStringResource = "Bonus Credits"
        for bonus in (credit["bonuses"] as? [Any] ?? []).compactMap({ $0 as? [String: Any] }) {
            add(bonus, title: ProviderParse.text(bonus["displayName"]) ?? bonusTitle.key, status: "status", expiry: "expiresAt")
        }
        if let trial = credit["freeTrialInfo"] as? [String: Any] {
            let trialTitle: LocalizedStringResource = "Free Trial Credits"
            add(trial, title: trialTitle.key, status: "freeTrialStatus", expiry: "freeTrialExpiry")
        }
        return grants
    }

    /// A counter, read from its `…WithPrecision` form first. A negative or non-numeric one is no counter.
    private static func amount(_ object: [String: Any], _ key: String) -> Double? {
        guard let value = ProviderParse.number(object["\(key)WithPrecision"]) ?? ProviderParse.number(object[key]),
              value.isFinite, value >= 0 else { return nil }
        return value
    }

    private static func date(_ value: Any?) -> Date? {
        if let seconds = ProviderParse.number(value), plausibleSeconds.contains(seconds) {
            return Date(timeIntervalSince1970: seconds)
        }
        return ProviderParse.date(value)
    }
}
