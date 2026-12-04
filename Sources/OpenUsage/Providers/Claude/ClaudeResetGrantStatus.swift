import Foundation

struct ClaudeResetGrantStatus: Hashable, Sendable, Codable {
    struct Grant: Hashable, Sendable, Codable {
        var id: String
        var resetsLeft: Int
        var endsAt: Date?
        var clears: [String]
        var type: String?
        var givesBackWeekly = false
        var usableNow = false
        var paused = false

        /// What the grant refills, decided as Claude Code decides it: a grant that gives back the week's
        /// Fable use is a Fable reset whatever its type says, then the type, then the windows it clears.
        var kind: ResetKind {
            if givesBackWeekly { return .fable }
            switch type {
            case "session": return .session
            case "weekly": return .weekly
            case "full": return .full
            default: break
            }
            let session = clears.contains("five_hour")
            let other = clears.contains { $0 != "five_hour" }
            if session && !other { return .session }
            if other && !session { return .weekly }
            return .full
        }

        /// One whole sentence per case, so each translates as a sentence.
        var confirmDetail: String? {
            // A window this doesn't recognize leaves the general wording, never a list that understates.
            let known = ["five_hour", "seven_day", "seven_day_overage_included"]
            guard !clears.isEmpty, clears.allSatisfy(known.contains) else { return nil }
            let session = clears.contains("five_hour"), weekly = clears.contains("seven_day")
            let fable = clears.contains("seven_day_overage_included")
            let message: LocalizedStringResource = switch (session, weekly, fable, givesBackWeekly && !weekly) {
            case (true, false, false, false): "Refills your session limit now. This can't be undone."
            case (false, true, false, _): "Refills your weekly limit now. This can't be undone."
            case (false, false, true, false): "Refills your Fable limit now. This can't be undone."
            case (true, true, false, _): "Refills your session and weekly limits now. This can't be undone."
            case (true, false, true, false): "Refills your session and Fable limits now. This can't be undone."
            case (false, true, true, _): "Refills your weekly and Fable limits now. This can't be undone."
            case (true, true, true, _): "Refills your session, weekly and Fable limits now. This can't be undone."
            case (true, false, false, true):
                "Refills your session limit now and gives back what Fable used of your weekly limit. This can't be undone."
            case (false, false, true, true):
                "Refills your Fable limit now and gives back what Fable used of your weekly limit. This can't be undone."
            case (true, false, true, true):
                "Refills your session and Fable limits now and gives back what Fable used of your weekly limit. This can't be undone."
            case (false, false, false, _): "Immediately reset your usage limits. This can't be undone."
            }
            return String(localized: message)
        }
    }

    var eligible: Bool
    var grants: [Grant]
    var nextGrantID: String?

    static func parse(_ value: Any?) -> ClaudeResetGrantStatus? {
        guard let object = value as? [String: Any] else { return nil }
        var grants: [Grant] = []
        for entry in object["grants"] as? [Any] ?? [] {
            guard let grant = entry as? [String: Any],
                  let id = grant["id"] as? String, !id.isEmpty,
                  let left = ProviderParse.number(grant["resets_left"]).flatMap({ ProviderParse.int($0.rounded(.down)) })
            else {
                AppLog.warn(LogTag.plugin("claude"), "reset grants block has a malformed grant; ignoring the block")
                return nil
            }
            grants.append(Grant(
                id: id,
                resetsLeft: max(0, left),
                endsAt: ClaudeUsageMapper.resetDate(grant["ends_at"]),
                clears: grant["clears"] as? [String] ?? [],
                type: grant["type"] as? String,
                givesBackWeekly: grant["gives_back_weekly"] as? Bool == true,
                usableNow: grant["usable_now"] as? Bool == true,
                paused: grant["paused"] as? Bool == true
            ))
        }
        let nextGrantID = (object["next_grant_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return ClaudeResetGrantStatus(
            eligible: object["eligible"] as? Bool == true,
            grants: grants,
            nextGrantID: nextGrantID
        )
    }

    /// The grant a claim names, while the last check still lists a reset left on it.
    func claimableGrant(_ grantID: String) -> Grant? {
        guard eligible else { return nil }
        return grants.first { $0.id == grantID && $0.resetsLeft > 0 }
    }

    /// One row per reset left, each claiming its own grant. Use shows only where Anthropic says the grant
    /// can be used now.
    func items(now: Date) -> [ResetItem] {
        availableGrants(now: now).flatMap { grant -> [ResetItem] in
            guard let endsAt = grant.endsAt else { return [] }
            let item = ResetItem(
                kind: grant.kind, expiresAt: endsAt, claim: .claudeGrant(grant.id),
                usable: grant.usableNow && !grant.paused, confirmDetail: grant.confirmDetail
            )
            return Array(repeating: item, count: grant.resetsLeft)
        }
    }

    /// The grants whose resets the row counts: eligible, with a reset left, and not yet expired.
    func availableGrants(now: Date) -> [Grant] {
        guard eligible else { return [] }
        return grants.filter { grant in
            grant.resetsLeft >= 1 && !(grant.endsAt.map { $0 <= now } ?? false)
        }
    }

    static let lineLabel = "Rate Limit Resets"

    func line(now: Date) -> MetricLine {
        var count = 0
        var expiries: [Date] = []
        for grant in availableGrants(now: now) {
            count += grant.resetsLeft
            if let endsAt = grant.endsAt { expiries += Array(repeating: endsAt, count: grant.resetsLeft) }
        }
        return .values(
            label: Self.lineLabel,
            values: [MetricValue(number: Double(count), kind: .count, label: "available")],
            expiriesAt: expiries.sorted()
        )
    }
}
