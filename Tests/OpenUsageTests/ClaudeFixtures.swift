import Foundation
@testable import OpenUsage

enum ClaudeFixtures {
    static let orgUUID = "6a9f1c2e-1b4d-4c3a-9e8f-0123456789ab"

    /// Anthropic's endpoints for one login: usage, the reset-grants check, the profile, a token renewal that
    /// grants `token-b`, and the reset claim. Anything else is a 404.
    static func anthropic(
        usage: String = ProviderFixtures.claudeUsage,
        organizationType: String = "claude_max",
        grants: @escaping @Sendable () -> HTTPResponse = { grants(resetsLeft: 1) },
        claim: @escaping @Sendable (HTTPRequest) throws -> HTTPResponse = { _ in .status(500) }
    ) -> RoutingHTTPClient {
        RoutingHTTPClient { request in
            switch request.url.path {
            case "/api/oauth/usage":
                return request.isClaudeResetGrantsCheck ? grants() : .json(usage)
            case "/api/oauth/profile":
                return .json(#"{"account":{"uuid":"acct"},"organization":{"uuid":"\#(orgUUID)","organization_type":"\#(organizationType)"}}"#)
            case "/v1/oauth/token":
                return .json(#"{"access_token":"token-b","refresh_token":"refresh-b","expires_in":3600}"#)
            case "/api/organizations/\(orgUUID)/reset_rate_limits":
                return try claim(request)
            default:
                return .status(404)
            }
        }
    }

    /// A reset-grants answer with one grant, `g`.
    static func grants(resetsLeft: Int, endsAt: Date? = nil) -> HTTPResponse {
        let endsAtJSON = endsAt.map { "\"\(OpenUsageISO8601.string(from: $0))\"" } ?? "null"
        return .json(#"{"cedar_ember":{"eligible":true,"grants":[{"id":"g","resets_left":\#(resetsLeft),"ends_at":\#(endsAtJSON)}],"next_grant_id":"g"}}"#)
    }

    /// The `cedar_ember` block of Robin's Max 20x login on Nov 10 (handoffs/SCO-150/claude-login-5): one
    /// Weekly grant Anthropic spends next, then three Fable launch grants that say `type: "full"`. The
    /// deadlines are moved out so the grants stay claimable on a real clock.
    static let maxLoginGrants = """
        { "eligible": true, "at_limit": false, "exhausted": [], "next_grant_id": "free_reset_oct_2026",
          "grants": [
            { "id": "free_reset_oct_2026", "label": "Free limit reset", "type": "weekly", "gives_back_weekly": false,
              "clears": ["seven_day", "seven_day_overage_included"], "resets_total": 1, "resets_left": 1,
              "ends_at": "2099-12-16T04:59:00+00:00", "paused": false, "usable_now": true, "use_requires_limit": false },
            { "id": "launch-2610-fable", "label": "New model launch: one Fable reset for Max, Team Premium and Enterprise Premium",
              "type": "full", "gives_back_weekly": true, "clears": ["seven_day_overage_included"], "resets_total": 1,
              "resets_left": 1, "ends_at": "2100-03-09T07:59:00+00:00", "paused": false, "usable_now": true },
            { "id": "launch-2610-fable-12mo", "label": "New model launch: one more Fable reset at 12 months' tenure",
              "type": "full", "gives_back_weekly": true, "clears": ["seven_day_overage_included"], "resets_total": 1,
              "resets_left": 1, "ends_at": "2100-03-09T07:59:00+00:00", "paused": false, "usable_now": true },
            { "id": "launch-2610-fable-6mo", "label": "New model launch: one more Fable reset at 6 months' tenure",
              "type": "full", "gives_back_weekly": true, "clears": ["seven_day_overage_included"], "resets_total": 1,
              "resets_left": 1, "ends_at": "2100-03-09T07:59:00+00:00", "paused": false, "usable_now": true }
          ] }
        """
}
