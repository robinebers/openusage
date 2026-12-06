import XCTest
@testable import OpenUsage

final class RetainedProviderUsageTests: XCTestCase {
    func testCopilotMapperUsesProviderReportedRemainingCredits() throws {
        let mapped = try CopilotUsageMapper.map(body: [
            "copilot_plan": "pro",
            "quota_snapshots": [
                "premium_interactions": ["entitlement": 100, "remaining": 75]
            ]
        ])

        XCTAssertEqual(mapped.plan, "Pro")
        guard case .progress(_, let used, let limit, _, _, _) =
            mapped.lines.first(where: { $0.label == "Credits" })
        else { return XCTFail("expected Credits meter") }
        XCTAssertEqual(used, 25)
        XCTAssertEqual(limit, 100)
    }
}
