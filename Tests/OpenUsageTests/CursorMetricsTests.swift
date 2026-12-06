import XCTest
@testable import OpenUsage

@MainActor
final class CursorMetricsTests: XCTestCase {
    nonisolated private static let planInfo = #"""
    {"planInfo":{"billingCycleEnd":"1764547200000","includedUsagePeriod":"fake","planName":"Ultra","planOwner":"fake","price":"fake"}}
    """#

    nonisolated private static let stripe = #"""
    {"customerBalance":-2500,"individualMembershipType":"ultra","isOnBillableAuto":false,"isOnStudentPlan":false,
     "isTeamMember":false,"isYearlyPlan":false,"lastPaymentFailed":false,"membershipType":"ultra","paymentId":"fake",
     "studentDiscountApplied":false,"subscriptionStatus":"active","trialEligible":false,"trialLengthDays":0,
     "trialWasCancelled":false,"verifiedStudent":false}
    """#

    nonisolated private static let creditGrants = #"{"hasCreditGrants":true,"totalCents":10000,"usedCents":4000}"#

    nonisolated private static let grokBot = #"""
    {"billingBrand":"fake","currentPeriodStart":"2026-10-20T00:00:00Z","cursorPlanName":"fake","grokPlanLabel":"fake",
     "hasAvailableUsage":true,"hasNonZeroIncludedLimit":true,"nextResetTimestampUtc":"2026-10-27T00:00:00Z",
     "unifiedPlanMigration":{"href":"fake"},"upgradeRecommendations":[],"usagePercent":30}
    """#

    nonisolated private static let enterpriseUsage = #"{"billingCycleEnd":"1764547200000","billingCycleStart":"1761955200000","enabled":true,"planUsage":{}}"#
    nonisolated private static let requestUsage = #"{"gpt-4":{"numRequests":120,"maxRequestUsage":500},"startOfMonth":"2026-10-01T00:00:00Z"}"#
    nonisolated private static let enterpriseSummary = #"""
    {"billingCycleStart":"2026-10-01T00:00:00Z","billingCycleEnd":"2026-11-01T00:00:00Z","membershipType":"enterprise",
     "individualUsage":{"onDemand":{"enabled":true,"used":2500,"limit":10000}}}
    """#
    nonisolated private static let enterprisePoolUsage = #"""
    {"billingCycleEnd":"1764547200000","billingCycleStart":"1761955200000","enabled":true,
     "planUsage":{"apiPercentUsed":100,"autoPercentUsed":75,"limit":2000,"totalSpend":1500,"totalPercentUsed":76}}
    """#
    nonisolated private static let personalSummary = #"""
    {"billingCycleStart":"2026-10-01T00:00:00Z","billingCycleEnd":"2026-11-01T00:00:00Z","membershipType":"pro"}
    """#

    nonisolated private static let teamUsage = #"""
    {"billingCycleEnd":"1764547200000","billingCycleStart":"1761955200000","enabled":true,
     "planUsage":{"apiPercentUsed":10,"autoPercentUsed":5,"limit":2000,"totalSpend":300,"totalPercentUsed":7},
     "spendLimitUsage":{"limitType":"team"}}
    """#
    nonisolated private static let teamSummary = #"""
    {"billingCycleStart":"2026-10-01T00:00:00Z","billingCycleEnd":"2026-11-01T00:00:00Z","membershipType":"team",
     "individualUsage":{"onDemand":{"enabled":true,"used":1500,"limit":20000}}}
    """#

    private func refresh(
        usage: String,
        planName: String,
        summary: String? = nil,
        requests: String? = nil,
        events: String? = nil
    ) async throws -> (plan: String?, data: [String: WidgetData], paths: [String]) {
        try await refreshCursor(routes: [
            CursorUsageClient.usageURL: usage,
            CursorUsageClient.planURL: Self.planInfo.replacingOccurrences(of: "Ultra", with: planName),
            CursorUsageClient.creditsURL: Self.creditGrants,
            CursorUsageClient.stripeURL: Self.stripe,
            CursorUsageClient.grokBotUsageURL: Self.grokBot,
            CursorUsageClient.usageSummaryURL: summary,
            CursorUsageClient.restUsageURL: requests,
            CursorUsageClient.usageEventsURL: events
        ])
    }

    func testTheCardHasEveryOriginalMetricTitle() throws {
        let account = Account(kind: .cursor, label: "Cursor")
        let runtime = AccountProviderRuntime(account: account, vault: InMemoryCredentialVault())
        XCTAssertEqual(runtime.widgetDescriptors.map(\.sample.title), [
            "Total Usage", "Build Models", "Other Models", "Extra Usage", "Grok Bot", "Requests", "Credits",
            "Today", "Yesterday", "Last 30 Days"
        ])
    }

    func testAnIndividualSeatShowsUsagePoolsExtraUsageGrokBotAndCredits() async throws {
        let (plan, data, paths) = try await refresh(usage: CursorFixtures.individualUsage, planName: "Ultra")

        XCTAssertEqual(plan, "Ultra")
        XCTAssertEqual(Set(data.keys), ["Total Usage", "Build Models", "Other Models", "Extra Usage", "Grok Bot", "Credits",
                                        "Today", "Yesterday", "Last 30 Days"])
        XCTAssertEqual(data["Total Usage"]?.used, 25)
        XCTAssertEqual(data["Build Models"]?.used, 20)
        XCTAssertEqual(data["Other Models"]?.used, 40)
        XCTAssertEqual(data["Extra Usage"]?.kind, .dollars)
        XCTAssertEqual(data["Extra Usage"]?.used, 120)
        XCTAssertEqual(data["Extra Usage"]?.limit, 500)
        XCTAssertNotNil(data["Extra Usage"]?.resetsAt)
        XCTAssertEqual(data["Extra Usage"]?.resetsAt, data["Total Usage"]?.resetsAt, "Extra Usage resets with the billing cycle")
        XCTAssertEqual(data["Grok Bot"]?.used, 30)
        XCTAssertEqual(data["Grok Bot"]?.resetsAt, OpenUsageISO8601.date(from: "2026-10-27T00:00:00Z"))
        XCTAssertNil(data["Credits"]?.limit)
        XCTAssertEqual(data["Credits"]?.values.first?.number, 85, "grants $100 - $40 used + $25 prepaid")
        XCTAssertEqual(paths.filter { $0 == CursorUsageClient.usageSummaryURL.path }.count, 1, "only the hourly membership read")
        XCTAssertFalse(paths.contains(CursorUsageClient.restUsageURL.path))
    }

    func testARequestBasedEnterpriseSeatShowsRequestsAndExtraUsageFromTheRestEndpoints() async throws {
        for planName in ["Enterprise", "Pro"] {
            let (plan, data, _) = try await refresh(
                usage: Self.enterpriseUsage, planName: planName,
                summary: Self.enterpriseSummary, requests: Self.requestUsage
            )

            XCTAssertEqual(plan, "Enterprise", "GetPlanInfo says \(planName)")
            XCTAssertEqual(Set(data.keys), ["Total Usage", "Requests", "Extra Usage", "Grok Bot", "Today", "Yesterday", "Last 30 Days"],
                           planName)
            XCTAssertEqual(data["Requests"]?.kind, .count)
            XCTAssertEqual(data["Requests"]?.used, 120)
            XCTAssertEqual(data["Requests"]?.limit, 500)
            XCTAssertEqual(data["Total Usage"]?.used, 120)
            XCTAssertEqual(data["Extra Usage"]?.kind, .dollars, planName)
            XCTAssertEqual(data["Extra Usage"]?.used, 25, planName)
            XCTAssertEqual(data["Extra Usage"]?.limit, 100, planName)
        }
    }

    /// A token that names no user has no session cookie, so only the dashboard's RPCs are read. Grok Bot
    /// here reports no reset.
    func testTopLevelUsageFillsEveryCursorTile() async throws {
        let (plan, data, _) = try await refreshCursor(accessToken: "access", routes: [
            CursorUsageClient.usageURL: CursorFixtures.individualUsage,
            CursorUsageClient.planURL: #"{"planInfo":{"planName":"Pro"}}"#,
            CursorUsageClient.creditsURL: #"{"hasCreditGrants":false}"#,
            CursorUsageClient.grokBotUsageURL: Self.grokBot.replacingOccurrences(of: #""nextResetTimestampUtc":"2026-10-27T00:00:00Z","#, with: "")
        ])

        XCTAssertEqual(plan, "Pro")
        XCTAssertEqual(data["Total Usage"]?.used, 25)
        XCTAssertEqual(data["Total Usage"]?.limit, 100)
        XCTAssertEqual(data["Total Usage"]?.resetsAt, Date(timeIntervalSince1970: 1_764_547_200))
        for title in ["Total Usage", "Build Models", "Other Models", "Extra Usage", "Grok Bot"] {
            XCTAssertNotNil(data[title], "\(title) has no row")
        }
        XCTAssertNil(data["Grok Bot"]?.resetsAt)
    }

    /// #1424: a team's pooled spend limit must not read like a personal Extra Usage cap.
    func testATeamPoolReadsAsTeamSpendAndAPersonalCapStaysExtraUsage() async throws {
        let team = CursorFixtures.individualUsage.replacingOccurrences(
            of: #""individualLimit":50000,"individualRemaining":38000,"limitType":"user""#,
            with: #""pooledLimit":50000,"pooledUsed":12000,"pooledRemaining":38000,"limitType":"team""#
        )
        let teamRows = try await refresh(usage: team, planName: "Pro").data
        XCTAssertEqual(teamRows["Team Spend"]?.used, 120)
        XCTAssertEqual(teamRows["Team Spend"]?.limit, 500)
        XCTAssertNil(teamRows["Extra Usage"])

        let personalRows = try await refresh(usage: CursorFixtures.individualUsage, planName: "Pro").data
        XCTAssertEqual(personalRows["Extra Usage"]?.limit, 500)
        XCTAssertNil(personalRows["Team Spend"])
    }

    func testAPersonalSeatOnTheGenericRequestFallbackShowsItsRequestsAsTotalUsage() async throws {
        let (plan, data, _) = try await refresh(
            usage: Self.enterpriseUsage, planName: "Pro", summary: Self.personalSummary, requests: Self.requestUsage
        )

        XCTAssertEqual(plan, "Pro")
        XCTAssertEqual(data["Requests"]?.used, 120)
        XCTAssertEqual(data["Total Usage"]?.used, 120)
        XCTAssertEqual(data["Total Usage"]?.limit, 500)
    }

    func testAProReportedEnterpriseSeatShowsEnterpriseAndTakesExtraUsageFromUsageSummary() async throws {
        let (plan, data, _) = try await refresh(usage: Self.enterprisePoolUsage, planName: "Pro", summary: Self.enterpriseSummary)

        XCTAssertEqual(plan, "Enterprise", "GetPlanInfo still says Pro for this Enterprise seat")
        XCTAssertEqual(data["Total Usage"]?.used, 76)
        XCTAssertEqual(data["Build Models"]?.used, 75)
        XCTAssertEqual(data["Other Models"]?.used, 100)
        XCTAssertEqual(data["Extra Usage"]?.used, 25)
        XCTAssertEqual(data["Extra Usage"]?.limit, 100)
    }

    func testATeamMembershipRelabelsAProSeatWithoutChangingItsTotalUsage() async throws {
        for planUsage in [
            #"{"limit":2000,"totalSpend":400,"totalPercentUsed":20}"#,
            #"{"totalPercentUsed":20}"#,
            #"{"totalPercentUsed":20,"autoPercentUsed":10,"apiPercentUsed":30}"#,
            #"{"limit":2000,"totalSpend":400,"autoPercentUsed":10,"apiPercentUsed":30}"#
        ] {
            let (plan, data, _) = try await refresh(
                usage: #"{"enabled":true,"planUsage":\#(planUsage)}"#, planName: " Pro ", summary: Self.teamSummary
            )

            XCTAssertEqual(plan, "Team", planUsage)
            XCTAssertEqual(data["Total Usage"]?.kind, .percent, planUsage)
            XCTAssertEqual(data["Total Usage"]?.used, 20, planUsage)
        }
    }

    func testOnlyAMissingOrProPlanNameGivesWayToAnOrgMembership() {
        for plan in ["Ultra", "Business", "Enterprise", "Pro Plus"] {
            XCTAssertEqual(CursorUsageMapper.resolvedPlanLabel(planInfoName: plan, membershipType: "team"), plan)
        }
        for plan: String? in [nil, "", "  ", "Pro", " pro plan "] {
            XCTAssertEqual(CursorUsageMapper.resolvedPlanLabel(planInfoName: plan, membershipType: "enterprise"), "Enterprise")
        }
        XCTAssertEqual(CursorUsageMapper.resolvedPlanLabel(planInfoName: "Ultra", membershipType: "pro"), "Ultra")
    }

    func testATeamSeatTakesExtraUsageAndMembershipFromUsageSummary() async throws {
        let (plan, data, _) = try await refresh(usage: Self.teamUsage, planName: "Pro", summary: Self.teamSummary)

        XCTAssertEqual(plan, "Team", "GetPlanInfo still says Pro for team seats")
        XCTAssertEqual(data["Total Usage"]?.used, 7)
        XCTAssertEqual(data["Extra Usage"]?.used, 15)
        XCTAssertEqual(data["Extra Usage"]?.limit, 200)
    }

    func testTheTwoAccountShapesTogetherFillEveryCursorMetric() async throws {
        let individual = try await refresh(usage: CursorFixtures.individualUsage, planName: "Ultra", events: #"{"totalUsageEventsCount":0}"#)
        let enterprise = try await refresh(
            usage: Self.enterpriseUsage, planName: "Enterprise",
            summary: Self.enterpriseSummary, requests: Self.requestUsage
        )
        let runtime = AccountProviderRuntime(account: Account(kind: .cursor, label: "Cursor"), vault: InMemoryCredentialVault())
        XCTAssertEqual(
            Set(individual.data.keys).union(enterprise.data.keys),
            Set(runtime.widgetDescriptors.map(\.sample.title))
        )
    }
}
