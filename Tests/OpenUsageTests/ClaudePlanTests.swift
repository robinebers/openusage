import XCTest
@testable import OpenUsage

/// Anthropic renamed Max 5x to Max and Max 20x to Ultra on Oct 30, 2026 (#1497).
final class ClaudePlanTests: XCTestCase {
    private func plan(_ organizationType: String, _ rateLimitTier: String?) throws -> String? {
        let tier = rateLimitTier.map { #","rate_limit_tier":"\#($0)""# } ?? ""
        let json = #"{"account":{"uuid":"acc-1"},"organization":{"uuid":"org-1","organization_type":"\#(organizationType)"\#(tier)}}"#
        let profile = try JSONDecoder().decode(ClaudeAccountProfile.self, from: Data(json.utf8))
        return ClaudeUsageMapper.formatLivePlan(profile: profile)
    }

    func testMaxTiersReadUnderAnthropicsNewPlanNamesAndOtherPlansKeepTheirs() throws {
        let cases: [(type: String, tier: String?, plan: String)] = [
            ("claude_max", "default_claude_max_5x", "Max"),
            ("claude_max", "default_claude_max_20x", "Ultra"),
            ("claude_max", nil, "Max"),
            // An Ultra tier or organization reads Ultra.
            ("claude_max", "default_claude_ultra", "Ultra"),
            ("claude_ultra", "default_claude_ultra", "Ultra"),
            ("claude_ultra", "default_claude_max_20x", "Ultra"),
            // Other plans keep their names.
            ("claude_pro", "default_claude_ai", "Pro"),
            ("claude_team", "default_claude_max_5x", "Team 5x"),
            ("claude_enterprise", nil, "Enterprise")
        ]
        for entry in cases {
            XCTAssertEqual(try plan(entry.type, entry.tier), entry.plan, "\(entry.type) \(entry.tier ?? "no tier")")
        }
    }
}
