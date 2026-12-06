import Foundation

/// What `GetCurrentPeriodUsage` reports, read once for which reading fills the card and for its rows.
struct CursorPlanUsageFacts {
    let usage: [String: Any]
    let isEnabled: Bool
    let plan: [String: Any]?
    let limit: Double?
    let totalPercentUsed: Double?
    let hasModelPools: Bool
    let spendLimitUsage: [String: Any]?
    let pooledLimit: Double

    init(usage: [String: Any]) {
        self.usage = usage
        isEnabled = usage["enabled"] as? Bool != false
        plan = usage["planUsage"] as? [String: Any]
        limit = ProviderParse.number(plan?["limit"])
        totalPercentUsed = ProviderParse.number(plan?["totalPercentUsed"])
        let auto = ProviderParse.number(plan?["autoPercentUsed"])
        let api = ProviderParse.number(plan?["apiPercentUsed"])
        // Two zero pools are pools only on a seat that spent nothing. An unreported remainder counts as
        // nothing spent here, and as everything spent in the Total usage row.
        let spent = ProviderParse.number(plan?["totalSpend"])
            ?? ((limit ?? 0) - (ProviderParse.number(plan?["remaining"]) ?? limit ?? 0))
        if let auto, let api, auto >= 0, api >= 0 {
            hasModelPools = auto > 0 || api > 0 || spent == 0
        } else {
            hasModelPools = false
        }
        spendLimitUsage = usage["spendLimitUsage"] as? [String: Any]
        pooledLimit = ProviderParse.number(spendLimitUsage?["pooledLimit"]) ?? 0
    }

    var isTeamByShape: Bool { (spendLimitUsage?["limitType"] as? String)?.lowercased() == "team" || pooledLimit > 0 }
    /// Whether the plan reports anything Total usage can be read from.
    var hasMeter: Bool { limit != nil || totalPercentUsed != nil || hasModelPools }
    var shouldTryGenericRequestFallback: Bool { isEnabled && plan != nil && !hasMeter }
}

/// Where an account's credits and extra usage are read from. An account whose Cursor, X and Grok plans
/// are merged reports `unified` in place of credit grants, the Stripe balance and the on-demand spend limit.
enum CursorBilling {
    case separate(creditGrants: [String: Any]?, stripeBalanceCents: Double)
    case unified(creditBalance: [String: Any]?, usageStatus: [String: Any]?)
}

/// When a period ends and how long it runs, with the rows that reset with it.
struct CursorBillingCycle {
    var resetsAt: Date?
    var periodMs: Int
}

extension CursorBillingCycle {
    /// Nil unless Cursor reported both ends, in order.
    init?(start: Date?, end: Date?) {
        guard let start, let end, end > start else { return nil }
        self.init(resetsAt: end, periodMs: Int(end.timeIntervalSince(start) * 1000))
    }

    func percent(_ label: String, _ used: Double) -> MetricLine {
        .percent(label, used, resetsAt: resetsAt, periodMs: periodMs)
    }

    func dollars(_ label: String, usedCents: Double, limitCents: Double) -> MetricLine {
        .progress(
            label: label,
            used: ProviderParse.centsToDollars(usedCents),
            limit: ProviderParse.centsToDollars(limitCents),
            format: .dollars,
            resetsAt: resetsAt,
            periodDurationMs: periodMs
        )
    }

    /// Cursor Models and Other Models, each when the plan reports its percent.
    func poolLines(_ plan: [String: Any]?) -> [MetricLine] {
        [("autoPercentUsed", "Cursor Models"), ("apiPercentUsed", "Other Models")].compactMap { key, label in
            ProviderParse.number(plan?[key]).map { percent(label, $0) }
        }
    }

    /// Spend against its limit, the bare spend when there is no limit, and nothing when there is neither.
    func onDemandLine(spentCents: Double, limitCents: Double) -> MetricLine? {
        if limitCents > 0 { return dollars("On-demand", usedCents: spentCents, limitCents: limitCents) }
        return spentCents > 0 ? CursorUsageMapper.dollarsLine("On-demand", cents: spentCents) : nil
    }
}

enum CursorUsageMapper {
    static let billingPeriodMs = MetricPeriod.monthMs

    /// Grok Bot is Cursor's "Sand" product, with its own weekly allowance and reset window. Pooled
    /// enterprise accounts and accounts without an included allowance have no separate personal meter.
    static func mapGrokBotUsage(_ usage: [String: Any]) -> MetricLine? {
        guard usage["usesPooledEnterpriseAllowance"] as? Bool != true,
              usage["hasNonZeroIncludedLimit"] as? Bool != false,
              usage["includedLimitZero"] as? Bool != true,
              let percent = ProviderParse.number(usage["usagePercent"]),
              percent >= 0
        else {
            return nil
        }

        let reset = ProviderParse.date(usage["nextResetTimestampUtc"])
        let week = CursorBillingCycle(start: ProviderParse.date(usage["currentPeriodStart"]), end: reset)
            ?? CursorBillingCycle(resetsAt: reset, periodMs: MetricPeriod.weekMs)
        return week.percent("Grok Bot usage", ProviderParse.clampPercent(percent))
    }

    /// The plan badge is the caller's to set: `planName` only tells a team seat from a personal one here.
    static func mapUsage(_ facts: CursorPlanUsageFacts, planName: String?, billing: CursorBilling) throws -> ProviderUsage {
        guard facts.isEnabled, let plan = facts.plan else {
            throw ProviderError.unavailable("No active Grok Build subscription.")
        }
        guard facts.hasMeter else {
            throw ProviderError.unavailable("Total usage limit missing from API response.")
        }

        var lines: [MetricLine] = []
        switch billing {
        case .separate(let creditGrants, let stripeBalanceCents):
            appendCredits(creditGrants: creditGrants, stripeBalanceCents: stripeBalanceCents, to: &lines)
        case .unified(let creditBalance, _):
            appendUnifiedCredits(creditBalance, to: &lines)
        }

        let usedCents = ProviderParse.number(plan["totalSpend"])
            ?? ((facts.limit ?? 0) - (ProviderParse.number(plan["remaining"]) ?? 0))
        let cycle = billingCycle(from: facts.usage)
        let isTeamAccount = planName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "team" || facts.isTeamByShape
        // Modern Teams seats still report the old $20 allowance. Structured pool data wins, and a team's
        // total is never synthesized from stale dollars when Cursor omits totalPercentUsed.
        if isTeamAccount, !facts.hasModelPools, let limit = facts.limit {
            lines.append(cycle.dollars("Total usage", usedCents: usedCents, limitCents: limit))
        } else if let percent = facts.totalPercentUsed {
            lines.append(cycle.percent("Total usage", percent))
        } else if !isTeamAccount {
            lines.append(cycle.percent("Total usage", facts.limit.flatMap { $0 > 0 ? usedCents / $0 * 100 : nil } ?? 0))
        }

        if case .unified(_, let usageStatus) = billing {
            appendAdditionalUsage(usageStatus, to: &lines)
            return ProviderUsage(lines: lines)
        }

        lines += cycle.poolLines(plan)

        var lineTitles: [String: String] = [:]
        if let spendLimitUsage = facts.spendLimitUsage {
            let individualLimit = ProviderParse.number(spendLimitUsage["individualLimit"])
            let hasTeamSpend = facts.isTeamByShape || ProviderParse.number(spendLimitUsage["pooledUsed"]) ?? 0 > 0
            let budget: (limit: Double, spent: [String], remaining: String?) = if let individualLimit {
                (individualLimit, hasTeamSpend ? ["individualUsed"] : ["individualUsed", "totalSpend"], "individualRemaining")
            } else if facts.pooledLimit > 0 {
                (facts.pooledLimit, ["pooledUsed"], "pooledRemaining")
            } else {
                (0, ["individualUsed", "pooledUsed", "totalSpend"], nil)
            }
            let spent = spendCents(
                reported: budget.spent.compactMap { ProviderParse.number(spendLimitUsage[$0]) },
                limit: budget.limit,
                remaining: budget.remaining.flatMap { ProviderParse.number(spendLimitUsage[$0]) }
            )
            if let line = cycle.onDemandLine(spentCents: spent, limitCents: budget.limit) {
                lines.append(line)
                if individualLimit == nil && facts.isTeamByShape {
                    let teamSpend: LocalizedStringResource = "Team Spend"
                    lineTitles["On-demand"] = teamSpend.key
                }
            }
        }

        return ProviderUsage(lines: lines, lineTitles: lineTitles)
    }

    /// The first spend Cursor reports above zero, else the limit less what remains.
    static func spendCents(reported: [Double], limit: Double, remaining: Double?) -> Double {
        if let positive = reported.first(where: { $0 > 0 }) {
            return positive
        }
        let inferred = remaining.map { max(0, limit - $0) } ?? 0
        return inferred > 0 ? inferred : (reported.first ?? 0)
    }

    /// Set when the current-period usage cannot fill the card and the request-based reading must: the
    /// message to show if that reading has nothing either.
    static func requestFallbackMessage(facts: CursorPlanUsageFacts, planName: String?) -> LocalizedStringResource? {
        guard facts.isEnabled, facts.limit == nil, !facts.hasModelPools else { return nil }
        if facts.totalPercentUsed == nil {
            switch planName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "enterprise": return "Enterprise usage data unavailable. Try again later."
            case "team": return "Team request-based usage data unavailable. Try again later."
            case nil: return "Grok Build request-based usage data unavailable. Try again later."
            default: break
            }
        }
        if facts.isTeamByShape && facts.plan != nil {
            return "Grok Build request-based usage data unavailable. Try again later."
        }
        return nil
    }

    static func stripeBalanceCents(from body: [String: Any]?) -> Double {
        guard let body,
              let balance = ProviderParse.number(body["customerBalance"]),
              balance < 0
        else {
            return 0
        }
        return abs(balance)
    }

    static func dollarsLine(_ label: String, cents: Double) -> MetricLine {
        .values(label: label, values: [MetricValue(number: ProviderParse.centsToDollars(cents), kind: .dollars)])
    }

    private static func appendCredits(creditGrants: [String: Any]?, stripeBalanceCents: Double, to lines: inout [MetricLine]) {
        let hasCreditGrants = creditGrants?["hasCreditGrants"] as? Bool == true
        let grantTotalCents = hasCreditGrants ? ProviderParse.number(creditGrants?["totalCents"]) ?? 0 : 0
        let grantUsedCents = hasCreditGrants ? ProviderParse.number(creditGrants?["usedCents"]) ?? 0 : 0
        let hasValidGrantData = hasCreditGrants && grantTotalCents > 0
        let combinedTotalCents = (hasValidGrantData ? grantTotalCents : 0) + stripeBalanceCents
        let remainingCents = max(0, combinedTotalCents - (hasValidGrantData ? grantUsedCents : 0))

        guard creditGrants != nil || combinedTotalCents > 0 else { return }
        lines.append(dollarsLine("Credits", cents: remainingCents))
    }

    /// The dashboard's Credits card. Cursor leaves out a zero balance.
    private static func appendUnifiedCredits(_ balance: [String: Any]?, to lines: inout [MetricLine]) {
        guard let balance else { return }
        lines.append(dollarsLine("Credits", cents: max(0, ProviderParse.number(balance["usdRemainingCents"]) ?? 0)))
    }

    /// The dashboard's Additional usage card: this month's spend past the weekly included pool, paid from
    /// credits. It is off when Cursor says so or the limit is $0, and has no bar when there is no limit.
    private static func appendAdditionalUsage(_ status: [String: Any]?, to lines: inout [MetricLine]) {
        guard let status,
              (status["availability"] as? String ?? "available") == "available",
              let monthly = status["monthlyUsage"] as? [String: Any],
              monthly["additionalUsageOff"] as? Bool != true
        else { return }
        let limitCents = ProviderParse.number(monthly["limitCents"])
        guard limitCents != 0 else { return }
        let usedCents = max(0, ProviderParse.number(monthly["usedCents"]) ?? 0)
        guard let limitCents, limitCents > 0 else {
            lines.append(dollarsLine("On-demand", cents: usedCents))
            return
        }
        let resetsAt = ProviderParse.date(monthly["resetsAt"])
        let month = CursorBillingCycle(start: ProviderParse.date(monthly["periodStart"]), end: resetsAt)
            ?? CursorBillingCycle(resetsAt: resetsAt, periodMs: MetricPeriod.monthMs)
        lines.append(month.dollars("On-demand", usedCents: usedCents, limitCents: limitCents))
    }

    private static func billingCycle(from usage: [String: Any]) -> CursorBillingCycle {
        let cycleStart = ProviderParse.number(usage["billingCycleStart"])
        let cycleEnd = ProviderParse.number(usage["billingCycleEnd"])
        guard let cycleStart,
              let cycleEnd,
              cycleEnd > cycleStart,
              let periodMs = ProviderParse.int(cycleEnd - cycleStart)
        else {
            return CursorBillingCycle(resetsAt: cycleEnd.map { Date(timeIntervalSince1970: $0 / 1000) }, periodMs: billingPeriodMs)
        }
        return CursorBillingCycle(resetsAt: Date(timeIntervalSince1970: cycleEnd / 1000), periodMs: periodMs)
    }

    static let orgMembershipTypes: Set<String> = ["enterprise", "team"]

    static func membershipType(in summary: [String: Any]?) -> String? {
        normalizedMembership(summary?["membershipType"] as? String)
    }

    /// Badge / display plan. Prefer org billing membership over GetPlanInfo when it still says Pro.
    static func resolvedPlanName(planInfoName: String?, membershipType: String?) -> String? {
        let membership = normalizedMembership(membershipType)
        let planInfo = planInfoName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
        if let membership, orgMembershipTypes.contains(membership),
           planInfo == nil || ["pro", "pro plan"].contains(planInfo?.lowercased() ?? "") {
            return membership
        }
        return planInfo ?? membership
    }

    static func resolvedPlanLabel(planInfoName: String?, membershipType: String?) -> String? {
        resolvedPlanName(planInfoName: planInfoName, membershipType: membershipType)?.titleCased(separator: \.isWhitespace)
    }

    private static func normalizedMembership(_ value: String?) -> String? {
        value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .nilIfEmpty
    }
}
