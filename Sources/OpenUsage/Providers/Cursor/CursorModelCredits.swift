import Foundation

/// The Third-Party Model Credits some unified accounts get, spent on models the weekly pool leaves out.
/// Grok Build's own card shows only a percent, so the dollars come from the account's active grants.
enum CursorModelCredits {
    static let label = "Model Credits"
    private static let source = "unified_3p_allowance"
    /// The visible grants carry no source, so only their name tells this one apart.
    private static let visibleName = "third-party model credits"
    /// Grok Build dates a grant that never expires in the year 9999.
    private static let neverExpires = Date(timeIntervalSince1970: 253_370_764_800)

    /// Dollars from `GetUsageLimitStatusAndActiveGrants`; nil when no live grant of this kind has them.
    static func line(activeGrants body: [String: Any]?, now: Date) -> MetricLine? {
        let grants = liveGrants(body?["activeGrants"], now: now) { $0["source"] as? String == source }
        return dollarsLine(grants)
    }

    /// The fallback from `GetClientVisibleCreditGrants`: dollars when sent, else the percent used.
    static func line(visibleGrants body: [String: Any]?, now: Date) -> MetricLine? {
        let grants = liveGrants(body?["grants"], now: now) {
            ProviderParse.text($0["displayName"])?.lowercased() == visibleName
        }
        if let dollars = dollarsLine(grants) { return dollars }
        guard let grant = grants.first(where: { ProviderParse.number($0.fields["percentUsed"]) != nil }),
              let percent = ProviderParse.number(grant.fields["percentUsed"])
        else { return nil }
        return .percent(label, ProviderParse.clampPercent(percent), resetsAt: grant.expiresAt)
    }

    private struct Grant {
        let fields: [String: Any]
        let expiresAt: Date?
    }

    /// Grants not yet expired, the soonest to expire first.
    private static func liveGrants(_ value: Any?, now: Date, where matches: ([String: Any]) -> Bool) -> [Grant] {
        ((value as? [[String: Any]]) ?? []).filter(matches).compactMap { fields -> Grant? in
            let expiry = ProviderParse.number(fields["expiresAtMs"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
            guard let expiry, expiry < neverExpires else { return Grant(fields: fields, expiresAt: nil) }
            return expiry > now ? Grant(fields: fields, expiresAt: expiry) : nil
        }.sorted { ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture) }
    }

    /// Several grants add up and count down to the first expiry. No start is sent, so the row has no window.
    private static func dollarsLine(_ grants: [Grant]) -> MetricLine? {
        var total = 0.0
        var remaining = 0.0
        var expiresAt: Date?
        for grant in grants {
            guard let granted = ProviderParse.number(grant.fields["totalCents"]), granted > 0 else { continue }
            // Connect JSON leaves out a zero remainder.
            remaining += min(max(ProviderParse.number(grant.fields["remainingCents"]) ?? 0, 0), granted)
            total += granted
            expiresAt = expiresAt ?? grant.expiresAt
        }
        guard total > 0 else { return nil }
        return .progress(
            label: label,
            used: ProviderParse.centsToDollars(total - remaining),
            limit: ProviderParse.centsToDollars(total),
            format: .dollars,
            resetsAt: expiresAt
        )
    }
}
