import Foundation

enum CursorUsageSummaryMapper {
    static func hasUsableSummaryPayload(_ summary: [String: Any]) -> Bool {
        if summaryCycle(summary) != nil {
            return true
        }

        let individual = summary["individualUsage"] as? [String: Any]
        let team = summary["teamUsage"] as? [String: Any]
        let plan = individual?["plan"] as? [String: Any]
        if ["totalPercentUsed", "autoPercentUsed", "apiPercentUsed"].contains(where: {
            ProviderParse.number(plan?[$0]) != nil
        }) {
            return true
        }
        return [individual?["onDemand"], individual?["overall"], team?["onDemand"], team?["pooled"]]
            .contains(where: usableDollarBucket)
    }

    static func map(
        summary: [String: Any]?,
        requestUsage: [String: Any]?,
        planName: String?,
        unavailableMessage: LocalizedStringResource? = nil
    ) throws -> ProviderUsage {
        let cycle = summaryCycle(summary) ?? CursorBillingCycle(
            resetsAt: ProviderParse.date(requestUsage?["startOfMonth"])?
                .addingTimeInterval(TimeInterval(CursorUsageMapper.billingPeriodMs) / 1000),
            periodMs: CursorUsageMapper.billingPeriodMs
        )
        let individual = summary?["individualUsage"] as? [String: Any]
        var lines = requestLines(requestUsage, cycle: cycle)
        if lines.isEmpty, let total = totalLine(summary, cycle: cycle) {
            lines.append(total)
        }
        lines += cycle.poolLines(individual?["plan"] as? [String: Any])
        if let onDemand = onDemandLine(summary, cycle: cycle) {
            lines.append(onDemand)
        }

        guard !lines.isEmpty else {
            if let unavailableMessage { throw ProviderError.unavailable(unavailableMessage) }
            throw ProviderError.unavailable("Grok Build request-based usage data unavailable. Try again later.")
        }

        return ProviderUsage(
            plan: CursorUsageMapper.resolvedPlanLabel(planInfoName: planName, membershipType: summary?["membershipType"] as? String),
            lines: lines
        )
    }

    static func appendMissingOnDemand(from summary: [String: Any], to lines: inout [MetricLine]) {
        guard !lines.contains(where: { $0.label == "On-demand" }) else { return }
        let cycle = summaryCycle(summary) ?? CursorBillingCycle(resetsAt: nil, periodMs: CursorUsageMapper.billingPeriodMs)
        if let onDemand = onDemandLine(summary, cycle: cycle) {
            lines.append(onDemand)
        }
    }

    /// The request allowance twice: as Total usage and as the Requests row.
    private static func requestLines(_ usage: [String: Any]?, cycle: CursorBillingCycle) -> [MetricLine] {
        guard let requests = usage?["gpt-4"] as? [String: Any],
              let limit = ProviderParse.number(requests["maxRequestUsage"]),
              limit > 0
        else {
            return []
        }
        let used = max(
            0,
            ProviderParse.number(requests["numRequests"])
                ?? ProviderParse.number(requests["numRequestsTotal"])
                ?? 0
        )
        return ["Total usage", "Requests"].map { label in
            .progress(
                label: label,
                used: used,
                limit: limit,
                format: .count(suffix: "requests"),
                resetsAt: cycle.resetsAt,
                periodDurationMs: cycle.periodMs
            )
        }
    }

    private static func totalLine(_ summary: [String: Any]?, cycle: CursorBillingCycle) -> MetricLine? {
        let individual = summary?["individualUsage"] as? [String: Any]
        let pooled = dollarMeter((summary?["teamUsage"] as? [String: Any])?["pooled"])

        if (summary?["limitType"] as? String)?.lowercased() == "team", let pooled {
            return cycle.dollars("Total usage", usedCents: pooled.used, limitCents: pooled.limit)
        }
        if let percent = ProviderParse.number((individual?["plan"] as? [String: Any])?["totalPercentUsed"]) {
            return cycle.percent("Total usage", percent)
        }
        return (dollarMeter(individual?["overall"]) ?? pooled).map {
            cycle.dollars("Total usage", usedCents: $0.used, limitCents: $0.limit)
        }
    }

    private static func onDemandLine(_ summary: [String: Any]?, cycle: CursorBillingCycle) -> MetricLine? {
        let individual = summary?["individualUsage"] as? [String: Any]
        let team = summary?["teamUsage"] as? [String: Any]
        return onDemandLine(bucket: individual?["onDemand"], cycle: cycle) ?? onDemandLine(bucket: team?["onDemand"], cycle: cycle)
    }

    /// Nil for a bucket with no usable row. An Enterprise response can include an individual
    /// placeholder bucket (`enabled: false` or a zero limit) alongside a valid team bucket, so merely
    /// finding the individual dictionary must not suppress the fallback.
    private static func onDemandLine(bucket value: Any?, cycle: CursorBillingCycle) -> MetricLine? {
        guard let bucket = value as? [String: Any], bucket["enabled"] as? Bool != false else {
            return nil
        }
        let meter = dollarMeter(bucket)
        return cycle.onDemandLine(
            spentCents: meter?.used ?? ProviderParse.number(bucket["used"]) ?? 0,
            limitCents: meter?.limit ?? 0
        )
    }

    private static func dollarMeter(_ value: Any?) -> (used: Double, limit: Double)? {
        guard let bucket = value as? [String: Any],
              bucket["enabled"] as? Bool != false,
              let limit = ProviderParse.number(bucket["limit"]),
              limit > 0
        else {
            return nil
        }
        let used = CursorUsageMapper.spendCents(
            reported: [ProviderParse.number(bucket["used"])].compactMap { $0 },
            limit: limit,
            remaining: ProviderParse.number(bucket["remaining"])
        )
        return (max(0, used), limit)
    }

    private static func usableDollarBucket(_ value: Any?) -> Bool {
        guard let bucket = value as? [String: Any], bucket["enabled"] as? Bool != false else {
            return false
        }
        return dollarMeter(bucket) != nil || (ProviderParse.number(bucket["used"]) ?? 0) > 0
    }

    private static func summaryCycle(_ summary: [String: Any]?) -> CursorBillingCycle? {
        CursorBillingCycle(start: ProviderParse.date(summary?["billingCycleStart"]), end: ProviderParse.date(summary?["billingCycleEnd"]))
    }
}
