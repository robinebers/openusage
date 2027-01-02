import XCTest
@testable import OpenUsage

/// A unified Cursor account (Cursor, X and Grok merged) has one weekly included pool, pays additional usage
/// from prepaid credits, and keeps those credits in `GetComplatCreditBalance`. Shapes from SCO-181.
@MainActor
final class CursorUnifiedAccountTests: XCTestCase {
    nonisolated private static let weeklyUsage = #"""
    {"autoBucketModels":["fake-model"],"billingCycleEnd":"1795333076119","billingCycleStart":"1794728276119",
     "displayMessage":"fake","displayThreshold":200,"enabled":true,
     "planUsage":{"autoPercentUsed":0.1083130246412131,"bonusTooltip":"fake","totalPercentUsed":0.1083130246412131},
     "spendLimitUsage":{"limitType":"user"}}
    """#

    nonisolated private static let mergedPlan = #"""
    {"isMerged":true,"planInfo":{"billingCycleEnd":"1797320277830","includedUsagePeriod":"INCLUDED_USAGE_PERIOD_WEEKLY",
     "includedUsageResetsAt":"1795333076119","planName":"Ultra","price":""}}
    """#

    nonisolated private static let sand = #"""
    {"additionalUsageLimit":{"resetsAt":"2026-12-01T00:00:00Z","spentCents":"0","state":"STATE_NONE"},
     "billingBrand":"SAND_BILLING_BRAND_GROK","currentPeriodStart":"2026-11-15T07:37:56.119Z","cursorPlanName":"Ultra",
     "grokPlanLabel":"fake","hasAvailableUsage":true,"hasNonZeroIncludedLimit":true,"isUnified":true,
     "nextResetTimestampUtc":"2026-11-22T07:37:56.119Z","prepaidAvailableCents":"0","usagePercent":0.1083130246412131}
    """#

    nonisolated private static let stripe = #"""
    {"customerBalance":0,"isOnBillableAuto":true,"membershipType":"unified_ultra","planAccess":{"isMerged":true,"status":"ready"},
     "subscriptionStatus":"active"}
    """#

    nonisolated private static let summary = #"""
    {"billingCycleEnd":"2026-12-01T00:00:00.000Z","billingCycleStart":"2026-11-01T00:00:00.000Z","isUnlimited":false,
     "individualUsage":{"onDemand":{"enabled":false,"limit":null,"remaining":null,"used":0},
                        "plan":{"enabled":true,"limit":55395,"remaining":55395,"used":0}},
     "limitType":"user","membershipType":"unified_ultra","teamUsage":{}}
    """#

    nonisolated private static let complatBalance = #"""
    {"cursorCreditInFlightCents":"0","cursorCreditPendingCents":"0","cursorCreditRefundRequestedCents":"0",
     "usdRemainingCents":"581149"}
    """#

    nonisolated private static func usageStatus(_ monthly: String) -> String {
        #"""
        {"availability":"available","monthlyUsage":{\#(monthly),"creditsUsedCents":0,
         "periodStart":"2026-11-01T00:00:00.000Z","resetsAt":"2026-12-01T00:00:00.000Z"},
         "weeklyIncludedStatus":{"status":"metered"},
         "weeklyIncludedUsage":{"budgetCents":55395,"periodStart":"2026-11-15T07:37:56.119Z","resetCounter":3,
                                "resetsAt":"2026-11-22T07:37:56.119Z","usedCents":69},
         "weeklyIncludedUsageByProduct":[{"cents":35,"product":"fake"},{"cents":34,"product":"fake-2"}]}
        """#
    }

    nonisolated private static let uncappedStatus = usageStatus(#""additionalUsageOff":false,"limitCents":null,"usedCents":0"#)

    nonisolated private static let dailyUsage = #"""
    {"availability":"available","startTime":"2027-01-01T00:00:00Z","endTime":"2027-01-31T00:00:00Z",
     "totalTokens":987,"totalContractedCost":"0","series":[{"dimensions":{"usageType":"included"},
     "points":[{"dayStartTime":"2027-01-29T00:00:00Z","tokens":987,"contractedCost":"0"}]}]}
    """#

    private func refresh(
        plan: String = mergedPlan,
        usageStatus: String? = uncappedStatus,
        daily: String? = dailyUsage,
        complat: String? = complatBalance,
        activeGrants: String? = #"{"usageLimitPolicyStatus":{"canConfigureSpendLimit":true}}"#,
        visibleGrants: String? = "{}"
    ) async throws -> (data: [String: WidgetData], paths: [String]) {
        let now = try XCTUnwrap(OpenUsageISO8601.date(from: "2027-01-30T12:00:00Z"))
        let read = try await refreshCursor(now: { now }, routes: [
            CursorUsageClient.usageURL: Self.weeklyUsage,
            CursorUsageClient.planURL: plan,
            CursorUsageClient.creditsURL: "{}",
            CursorUsageClient.stripeURL: Self.stripe,
            CursorUsageClient.grokBotUsageURL: Self.sand,
            CursorUsageClient.usageSummaryURL: Self.summary,
            CursorUsageClient.complatCreditBalanceURL: complat,
            CursorUsageClient.usageStatusURL: usageStatus,
            CursorUsageClient.activeGrantsURL: activeGrants,
            CursorUsageClient.visibleGrantsURL: visibleGrants,
            CursorUsageClient.dailyUsageURL: daily,
            CursorUsageClient.usageEventsURL: #"{"totalUsageEventsCount":0}"#
        ])
        return (read.data, read.paths)
    }

    func testAUnifiedAccountShowsOneWeeklyPoolAdditionalUsageAndItsCreditBalance() async throws {
        let (data, paths) = try await refresh()

        XCTAssertEqual(paths.filter { $0 == CursorUsageClient.dailyUsageURL.path }.count, 2)
        XCTAssertFalse(paths.contains(CursorUsageClient.usageEventsURL.path))
        XCTAssertEqual(data["Today"]?.unboundedDetail, "$0 · 0 tokens")
        XCTAssertEqual(data["Yesterday"]?.unboundedDetail, "$0 · 987 tokens")
        XCTAssertEqual(data["Last 30 Days"]?.unboundedDetail, "$0 · 987 tokens")
        XCTAssertEqual(Set(data.keys), ["Total Usage", "Extra Usage", "Credits", "Today", "Yesterday", "Last 30 Days"])
        XCTAssertEqual(try XCTUnwrap(data["Total Usage"]?.used), 0.1083, accuracy: 0.0001)
        XCTAssertEqual(data["Total Usage"]?.resetsAt, Date(timeIntervalSince1970: 1_795_333_076.119))
        XCTAssertEqual(data["Credits"]?.values.first?.number, 5811.49, "the dashboard's Credits card")
        XCTAssertEqual(data["Extra Usage"]?.values.first?.number, 0, "no cap: what was spent this month, shown at $0")
        XCTAssertEqual(data["Extra Usage"]?.values.first?.kind, .dollars)
        XCTAssertNil(data["Extra Usage"]?.limit)
        XCTAssertTrue(paths.contains(CursorUsageClient.complatCreditBalanceURL.path))
        for unread in [CursorUsageClient.creditsURL, CursorUsageClient.stripeURL, CursorUsageClient.grokBotUsageURL] {
            XCTAssertFalse(paths.contains(unread.path), "\(unread.path) is read only for accounts that are not unified")
        }
    }

    func testUnavailableDailyUsageDoesNotReportZeroOrHideTheWeeklyPool() async throws {
        let (data, paths) = try await refresh(daily: nil)
        XCTAssertEqual(paths.filter { $0 == CursorUsageClient.dailyUsageURL.path }.count, 1)
        XCTAssertNotNil(data["Total Usage"])
        for title in ["Today", "Yesterday", "Last 30 Days"] {
            XCTAssertEqual(data[title]?.unboundedDetail, WidgetData.noDataDetail)
        }
    }

    func testAUnifiedAccountWithAMonthlyLimitShowsAdditionalUsageAgainstIt() async throws {
        let (data, _) = try await refresh(
            usageStatus: Self.usageStatus(#""additionalUsageOff":false,"limitCents":10000,"usedCents":2500"#)
        )

        XCTAssertEqual(data["Extra Usage"]?.kind, .dollars)
        XCTAssertEqual(data["Extra Usage"]?.used, 25)
        XCTAssertEqual(data["Extra Usage"]?.limit, 100)
        XCTAssertEqual(data["Extra Usage"]?.resetsAt, OpenUsageISO8601.date(from: "2026-12-01T00:00:00.000Z"))
    }

    func testAUnifiedAccountHidesAdditionalUsageWhenItIsOff() async throws {
        for monthly in [
            #""additionalUsageOff":true,"limitCents":null,"usedCents":0"#,
            #""limitCents":0,"usedCents":0"#
        ] {
            let (data, _) = try await refresh(usageStatus: Self.usageStatus(monthly))

            XCTAssertNil(data["Extra Usage"], monthly)
            XCTAssertNotNil(data["Credits"], monthly)
        }
    }

    func testAUnifiedAccountShowsZeroCreditsWhenCursorOmitsTheBalance() async throws {
        let (data, _) = try await refresh(complat: "{}")

        XCTAssertEqual(data["Credits"]?.values.first?.number, 0, "Connect JSON leaves out a zero balance")
    }

    // 2100-01-01, so the grant outlives the real clock these refreshes run on.
    nonisolated private static let grantExpiry = Date(timeIntervalSince1970: 4_102_444_800)

    nonisolated private static func activeGrant(_ amounts: String, source: String = "unified_3p_allowance") -> String {
        #"""
        {"usageLimitPolicyStatus":{"canConfigureSpendLimit":true},"activeGrants":[{"grantId":"1",\#(amounts)
         "expiresAtMs":"4102444800000","allowedModelIds":["fake-model"],"grantType":"promo","source":"\#(source)"}]}
        """#
    }

    nonisolated private static let visibleGrant = #"""
    {"grants":[{"expiresAtMs":"4102444800000","displayName":"Third-Party Model Credits","percentUsed":12,
     "applicableProducts":["cursor"]}]}
    """#

    func testModelCreditsShowTheDollarsOfTheThirdPartyGrant() async throws {
        let (data, paths) = try await refresh(
            activeGrants: Self.activeGrant(#""totalCents":"7500","remainingCents":"7486","#),
            visibleGrants: Self.visibleGrant
        )

        let credits = try XCTUnwrap(data["Model Credits"])
        XCTAssertEqual(credits.kind, .dollars)
        XCTAssertEqual(credits.used, 0.14, accuracy: 0.0001)
        XCTAssertEqual(credits.limit, 75)
        XCTAssertEqual(credits.resetsAt, Self.grantExpiry)
        XCTAssertNil(credits.periodDurationMs)
        XCTAssertEqual(data["Credits"]?.values.first?.number, 5811.49, "prepaid credits stay apart")
        XCTAssertFalse(paths.contains(CursorUsageClient.visibleGrantsURL.path))
    }

    func testSpentModelCreditsReadAsUsedUp() async throws {
        let (data, _) = try await refresh(activeGrants: Self.activeGrant(#""totalCents":"7500","#))

        XCTAssertEqual(data["Model Credits"]?.isSpent, true, "Connect JSON leaves out a zero remainder")
    }

    func testModelCreditsFallBackToThePercentWithoutDollars() async throws {
        for active in [nil, "{}", Self.activeGrant("")] {
            let (data, _) = try await refresh(activeGrants: active, visibleGrants: Self.visibleGrant)

            XCTAssertEqual(data["Model Credits"]?.kind, .percent)
            XCTAssertEqual(data["Model Credits"]?.used, 12)
            XCTAssertEqual(data["Model Credits"]?.resetsAt, Self.grantExpiry)
        }
    }

    func testOtherAndExpiredGrantsAreNotModelCredits() async throws {
        let (data, _) = try await refresh(
            activeGrants: Self.activeGrant(#""totalCents":"2500","remainingCents":"2500","#, source: "promo_campaign"),
            visibleGrants: #"{"grants":[{"displayName":"Projects Credit","totalCents":"2500","remainingCents":"2500"}]}"#
        )
        XCTAssertNil(data["Model Credits"])

        let body = ProviderParse.jsonObject(Data(Self.activeGrant(#""totalCents":"7500","remainingCents":"100","#).utf8))
        XCTAssertNotNil(CursorModelCredits.line(activeGrants: body, now: Self.grantExpiry.addingTimeInterval(-1)))
        XCTAssertNil(CursorModelCredits.line(activeGrants: body, now: Self.grantExpiry))
    }

    func testAnAccountThatIsNotUnifiedNeverReadsTheUnifiedEndpoints() async throws {
        for plan in [#"{"planInfo":{"planName":"Ultra"}}"#, #"{"isMerged":false,"planInfo":{"planName":"Ultra"}}"#] {
            let (data, paths) = try await refresh(plan: plan)

            XCTAssertNotNil(data["Build Models"], plan)
            XCTAssertNotNil(data["Grok Bot"], plan)
            XCTAssertEqual(data["Credits"]?.values.first?.number, 0, "grants {} and Stripe 0, as before")
            XCTAssertFalse(paths.contains(CursorUsageClient.complatCreditBalanceURL.path), plan)
            XCTAssertFalse(paths.contains(CursorUsageClient.usageStatusURL.path), plan)
            XCTAssertFalse(paths.contains(CursorUsageClient.dailyUsageURL.path), plan)
            XCTAssertFalse(paths.contains(CursorUsageClient.activeGrantsURL.path), plan)
            XCTAssertFalse(paths.contains(CursorUsageClient.visibleGrantsURL.path), plan)
            XCTAssertTrue(paths.contains(CursorUsageClient.creditsURL.path), plan)
            XCTAssertTrue(paths.contains(CursorUsageClient.stripeURL.path), plan)
        }
    }
}
