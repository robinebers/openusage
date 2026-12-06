import XCTest
@testable import OpenUsage

/// Shaped like ChatGPT's live answers for a Pro sign-in (recorded through a CLIProxyAPI hub, ids removed).
enum CodexUsageFixtures {
    static func usage(planType: String = "pro", individualLimit: String = "null") -> String {
        """
        {"plan_type":"\(planType)","rate_limit":{"allowed":true,"limit_reached":false,
         "primary_window":{"limit_window_seconds":604800,"reset_after_seconds":481662,"reset_at":1793915535,"used_percent":29},
         "secondary_window":null},"additional_rate_limits":null,"code_review_rate_limit":null,
         "credits":{"approx_cloud_messages":[0,0],"approx_local_messages":[0,0],"balance":"0","has_credits":false,
          "overage_limit_reached":false,"unlimited":false},
         "spend_control":{"individual_limit":\(individualLimit),"reached":false},"rate_limit_reached_type":null,"promo":null,
         "rate_limit_reset_credits":{"applicable_available_count":0,"available_count":0}}
        """
    }

    /// Only the active days are named, plus today's explicit zero once it has been reported.
    static func counts(reportsToday: Bool = true) -> String {
        guard reportsToday else { return activeCounts }
        let today = #"{"date":"2026-10-31","clients":[],"totals":{"text_total_tokens":0,"turns":0}}"#
        return activeCounts.replacingOccurrences(of: "\"data\":[", with: "\"data\":[" + today + ",")
    }

    private static let activeCounts = #"""
    {"balance_unit":"credit","group_by":"day","data":[
     {"date":"2026-10-02","clients":[],"totals":{"cached_text_input_tokens":470000000,"credits":16259.4,"text_output_tokens":363029,
      "text_total_tokens":495363029,"threads":40,"turns":392,"uncached_text_input_tokens":25000000,"users":1}},
     {"date":"2026-10-29",
      "clients":[{"cached_text_input_tokens":471808,"client_id":"CODEX_CLI","credits":6.335318,"text_output_tokens":2238,
        "text_total_tokens":567638,"threads":0,"turns":0,"uncached_text_input_tokens":93592,"users":0},
       {"client_id":"CODEX_DESKTOP_APP","credits":0.0,"threads":51,"turns":71,"users":1}],
      "models":[{"credits":0.0,"model":"gpt-6.1-sol","threads":40,"turns":55,"users":1},
       {"credits":0.0,"model":"gpt-6-astra","threads":3,"turns":31,"users":1}],
      "totals":{"cached_text_input_tokens":1475954688,"credits":68877.04709850001,"text_output_tokens":2180573,
       "text_total_tokens":1511437552,"threads":60,"turns":86,"uncached_text_input_tokens":33302291,"users":1}},
     {"date":"2026-10-30","clients":[],"totals":{"cached_text_input_tokens":7183232,"credits":105.64575,"text_output_tokens":27164,
      "text_total_tokens":8139475,"threads":0,"turns":0,"uncached_text_input_tokens":929079,"users":0}}]}
    """#

    /// Shaped like the Codex client's team fixture: plan usage in `credits`, charged credits in
    /// `credit_usage_credits` and `on_demand_credits`, and no `units`.
    static let workspaceBreakdown = #"""
    {"data":[
     {"date":"2026-10-29","premium_usage_values":{"credit_usage_credits":{"cli":3.0}},
      "models":[{"model":"gpt-6-astra","on_demand_credits":3.0}]},
     {"date":"2026-10-30","product_surface_usage_values":{"desktop_app":20.0},
      "premium_usage_values":{"credit_usage_credits":{"cli":4.0,"desktop_app":8.5},"total_usage_credits":{},
       "uncached_text_input_tokens_by_surface":{},"cached_text_input_tokens_by_surface":{},"text_output_tokens_by_surface":{},
       "text_total_tokens_by_surface":{}},
      "models":[{"credits":12.5,"model":"gpt-6-astra","speed":"fast","on_demand_credits":8.0},
       {"credits":2.5,"model":"gpt-6-astra","speed":"standard","on_demand_credits":2.0},
       {"credits":5.0,"model":"gpt-6.1-sol","speed":"standard","on_demand_credits":2.5}]}]}
    """#

    /// A report in relative units, as a personal plan's token report is.
    static let relativeBreakdown = #"""
    {"units":"percent","group_by":"day","data":[{"date":"2026-10-30","product_surface_usage_values":{"desktop_app":100.0},
     "models":[{"credits":100.0,"model":"gpt-6-astra","speed":"fast"}]}]}
    """#

    static let enterpriseCredits = #"""
    {"breakdown":"model","unit":"credits","series":[{"key":"gpt-6-astra","label":"GPT-6 Astra","total":10.0},
     {"key":"gpt-6.1-sol","label":"GPT-6.1 Sol","total":2.5}],
     "data":[{"date":"2026-10-30","values":{"gpt-6-astra":10.0,"gpt-6.1-sol":2.5}}]}
    """#
}

@MainActor
final class CodexUsageHistoryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_793_433_600 + 8 * 3600)

    private func makeAccount(
        planType: String = "pro", individualLimit: String = "null", workspaceBreakdown: String = CodexUsageFixtures.workspaceBreakdown,
        reports: TestSwitch<Int?> = TestSwitch(nil), creditStatus: TestSwitch<Int?> = TestSwitch(nil),
        reportsToday: TestSwitch<Bool> = TestSwitch(true), clock: TestClock? = nil, defaults: UserDefaults? = nil
    ) throws -> (WidgetDataStore, AccountProviderRuntime, RoutingHTTPClient, TestClock) {
        let clock = clock ?? TestClock(now)
        let usage = CodexUsageFixtures.usage(planType: planType, individualLimit: individualLimit)
        let http = RoutingHTTPClient { request in
            let body: String
            switch request.url.path {
            case CodexUsageClient.usageURL.path: body = usage
            case "/backend-api/wham/analytics/daily-workspace-usage-counts": body = CodexUsageFixtures.counts(reportsToday: reportsToday.value)
            case "/backend-api/wham/usage/daily-workspace-user-token-usage-breakdown": body = workspaceBreakdown
            case "/backend-api/wham/usage/daily-workspace-user-credit-usage": body = CodexUsageFixtures.enterpriseCredits
            default: return .status(404)
            }
            if request.url.path.hasPrefix("/backend-api/wham/usage/"), let status = creditStatus.value {
                return .status(status, headers: ["retry-after": "3600"])
            }
            if request.url.path != CodexUsageClient.usageURL.path, let status = reports.value {
                return .status(status)
            }
            return .json(body)
        }
        let runtime = try AccountProviderRuntime.forTesting(
            .codex, label: "ChatGPT",
            credential: .oauth(OAuthTokens(accessToken: "access", refreshToken: "refresh", extras: ["chatgpt_account_id": "acct-fake"])),
            http: http, now: { clock.now }
        )
        return (WidgetDataStore.forTesting([runtime], defaults: defaults ?? isolatedDefaults(), now: { clock.now }), runtime, http, clock)
    }

    private func rows(_ store: WidgetDataStore, _ runtime: AccountProviderRuntime) -> [String: String] {
        var rows: [String: String] = [:]
        for descriptor in runtime.widgetDescriptors where descriptor.historyRow != nil {
            let data = store.data(for: descriptor)
            if data.hasData { rows[descriptor.key] = data.unboundedDetail }
        }
        return rows
    }

    private func reportRequests(_ http: RoutingHTTPClient) -> [HTTPRequest] {
        http.requests.filter { $0.url.path.hasPrefix("/backend-api/wham/usage/") || $0.url.path.hasPrefix("/backend-api/wham/analytics/") }
    }

    private func query(_ request: HTTPRequest) -> [String] {
        (URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { "\($0.name)=\($0.value ?? "")" }
    }

    private func descriptor(_ runtime: AccountProviderRuntime, _ key: String) throws -> WidgetDescriptor {
        try XCTUnwrap(runtime.widgetDescriptors.first { $0.key == key })
    }

    func testAPersonalPlanShowsTheTokensOfEachUTCRangeAndNoDollars() async throws {
        let (store, runtime, http, _) = try makeAccount()

        _ = await store.refresh(providerID: runtime.provider.id, force: true)

        XCTAssertNil(store.errorMessage(for: runtime.provider.id))
        XCTAssertEqual(rows(store, runtime), [
            "today": "0 tokens",
            "yesterday": "8.1M tokens",
            "last30": "2B tokens"
        ])
        let requests = reportRequests(http)
        XCTAssertEqual(requests.map(\.url.path), ["/backend-api/wham/analytics/daily-workspace-usage-counts"],
                       "personal plans only need counts for token totals and model turns")
        let counts = try XCTUnwrap(requests.first { $0.url.path.hasSuffix("daily-workspace-usage-counts") })
        XCTAssertEqual(query(counts), ["start_date=2026-10-02", "end_date=2026-10-31", "group_by=day", "workspace_user=true"])
        XCTAssertEqual(counts.headers["ChatGPT-Account-Id"], "acct-fake")
        XCTAssertEqual(counts.headers["Authorization"], "Bearer access")
    }

    func testAPersonalPlansModelSharesUseAllReportedTurnsEvenWhenOnlySomeAreAttributed() async throws {
        let (store, runtime, _, _) = try makeAccount()

        _ = await store.refresh(providerID: runtime.provider.id, force: true)

        let last30 = try XCTUnwrap(store.usageBreakdown(for: try descriptor(runtime, "last30")))
        XCTAssertNil(last30.totals[.credits])
        XCTAssertEqual(last30.totals[.turns], 478)
        XCTAssertEqual(last30.totals[.tokens], 2_014_940_056)
        XCTAssertEqual(last30.tokenParts.map(\.title), ["Cache Read", "Input", "Output"])
        XCTAssertEqual(last30.models.map(\.name), ["gpt-6.1-sol", "gpt-6-astra"])
        XCTAssertEqual(last30.models.compactMap(\.share).map(ModelFigure.share.text), ["12%", "6%"],
                       "55 and 31 named turns out of the 478 reported across the sparse month")
        let oct29 = try XCTUnwrap(OpenUsageISO8601.date(from: "2026-10-29T00:00:00Z"))
        let (dayStore, dayRuntime, _, _) = try makeAccount(clock: TestClock(oct29))
        _ = await dayStore.refresh(providerID: dayRuntime.provider.id, force: true)
        let full = try XCTUnwrap(dayStore.usageBreakdown(for: try descriptor(dayRuntime, "today")))
        XCTAssertEqual(full.models.compactMap(\.share).map(ModelFigure.share.text), ["64%", "36%"])
    }

    func testRelaunchImmediatelyShowsTheCachedHistoryDetailsWithoutARequest() async throws {
        let defaults = isolatedDefaults()
        let (store, runtime, http, _) = try makeAccount(planType: "team", defaults: defaults)
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        let snapshot = try XCTUnwrap(store.snapshots[runtime.provider.id])
        let fresh = snapshot.refreshedAt.addingTimeInterval(1)
        let newRuntime = AccountProviderRuntime(account: runtime.account, vault: runtime.vault, http: http, now: { fresh })
        let reopened = WidgetDataStore.forTesting([newRuntime], defaults: defaults, now: { fresh })
        let requestCount = http.requests.count

        let outcome = await reopened.refresh(providerID: newRuntime.provider.id)
        XCTAssertEqual(outcome, .cacheHit)
        XCTAssertEqual(http.requests.count, requestCount)
        for key in ["today", "yesterday", "last30"] {
            let row = try descriptor(newRuntime, key)
            let detail = try XCTUnwrap(store.usageBreakdown(for: row))
            XCTAssertTrue(reopened.data(for: row).hasData)
            XCTAssertEqual(reopened.usageBreakdown(for: row), detail)
        }
    }

    func testATeamPlanShowsTheChargedCreditsOfTheWorkspaceReportAndRanksModelsByThem() async throws {
        let (store, runtime, http, _) = try makeAccount(planType: "team")

        _ = await store.refresh(providerID: runtime.provider.id, force: true)

        XCTAssertEqual(rows(store, runtime)["yesterday"], "8.1M tokens")
        XCTAssertEqual(rows(store, runtime)["today"], "0 tokens")
        let breakdown = try XCTUnwrap(requestsFor(http, "daily-workspace-user-token-usage-breakdown"))
        XCTAssertEqual(query(breakdown), ["start_date=2026-10-02", "end_date=2026-10-31", "group_by=day"])
        let yesterday = try XCTUnwrap(store.usageBreakdown(for: try descriptor(runtime, "yesterday")))
        XCTAssertEqual(yesterday.modelFigures, [.share], "a workspace reports only credits per model")
        XCTAssertEqual(yesterday.models.map(\.name), ["gpt-6-astra", "gpt-6.1-sol"])
        XCTAssertEqual(yesterday.models.compactMap(\.share).map(ModelFigure.share.text), ["80%", "20%"])
    }

    func testAWorkspaceReportWithoutChargedCreditsShowsNoCredits() async throws {
        for breakdown in [CodexUsageFixtures.relativeBreakdown, "{}"] {
            let (store, runtime, _, _) = try makeAccount(planType: "team", workspaceBreakdown: breakdown)

            _ = await store.refresh(providerID: runtime.provider.id, force: true)

            XCTAssertEqual(rows(store, runtime), [
                "today": "0 tokens", "yesterday": "8.1M tokens", "last30": "2B tokens"
            ], breakdown)
            let yesterday = store.usageBreakdown(for: try descriptor(runtime, "yesterday"))
            XCTAssertEqual(yesterday?.models, [], breakdown)
            XCTAssertNil(yesterday?.totals[.credits], breakdown)
        }
    }

    func testBusinessEducationAndEnterprisePlansReadTheirChargedCreditsByModel() async throws {
        for planType in ["business", "edu", "enterprise"] {
            let (store, runtime, http, _) = try makeAccount(planType: planType)

            _ = await store.refresh(providerID: runtime.provider.id, force: true)

            let credits = try XCTUnwrap(requestsFor(http, "daily-workspace-user-credit-usage"), planType)
            XCTAssertEqual(query(credits), ["start_date=2026-10-02", "end_date=2026-10-31", "breakdown=model"], planType)
            XCTAssertEqual(rows(store, runtime)["yesterday"], "8.1M tokens", planType)
            let yesterday = try XCTUnwrap(store.usageBreakdown(for: try descriptor(runtime, "yesterday")))
            XCTAssertEqual(yesterday.models.map(\.name), ["gpt-6-astra", "gpt-6.1-sol"], planType)
        }
    }

    func testADayTheCountsDoNotReportYetReadsZeroTokensWithNothingToShow() async throws {
        let reportsToday = TestSwitch(false)
        let (store, runtime, _, clock) = try makeAccount(reportsToday: reportsToday)

        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertEqual(rows(store, runtime), [
            "today": "0 tokens", "yesterday": "8.1M tokens", "last30": "2B tokens"
        ], "a day with no use still shows Today, and the range sums the days that report")
        XCTAssertTrue(try XCTUnwrap(store.usageBreakdown(for: try descriptor(runtime, "today"))).isEmpty)

        reportsToday.value = true
        clock.set(now.addingTimeInterval(61 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertEqual(rows(store, runtime)["today"], "0 tokens")
    }

    func testHistoryIsReadOnceAnHourAtOnceOnANewUTCDayAndOnAForcedReread() async throws {
        let (store, runtime, http, clock) = try makeAccount()
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertEqual(reportRequests(http).count, 1)

        clock.set(now.addingTimeInterval(30 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertEqual(reportRequests(http).count, 1, "an hour has not passed")
        XCTAssertEqual(rows(store, runtime)["yesterday"], "8.1M tokens", "the rows keep the last read")

        clock.set(now.addingTimeInterval(61 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertEqual(reportRequests(http).count, 2)

        clock.set(now.addingTimeInterval(62 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true, rereadHourly: true)
        XCTAssertEqual(reportRequests(http).count, 3, "a forced reread reads at once")

        clock.set(Date(timeIntervalSince1970: 1_793_491_500))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertEqual(reportRequests(http).count, 4, "a new UTC day is read on the first refresh after midnight")
        let counts = try XCTUnwrap(reportRequests(http).last { $0.url.path.hasSuffix("daily-workspace-usage-counts") })
        XCTAssertEqual(Array(query(counts).prefix(2)), ["start_date=2026-10-31", "end_date=2026-11-01"],
                       "today, and yesterday, which was read before it ended")
    }

    func testFailedCountsKeepTheCardAndSumOnlyPreviouslyReadDays() async throws {
        let reports = TestSwitch<Int?>(500)
        let (store, runtime, http, clock) = try makeAccount(reports: reports)

        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertNil(store.errorMessage(for: runtime.provider.id))
        XCTAssertEqual(rows(store, runtime), ["today": "0 tokens", "yesterday": "0 tokens", "last30": "0 tokens"])
        XCTAssertEqual(store.data(for: try descriptor(runtime, "weekly")).used, 29)

        reports.value = nil
        clock.set(now.addingTimeInterval(10 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertEqual(reportRequests(http).count, 1, "a failed read waits an hour")

        clock.set(now.addingTimeInterval(61 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        let month = try descriptor(runtime, "last30")
        XCTAssertEqual(store.usageBreakdown(for: month)?.totals[.tokens], 2_014_940_056)

        reports.value = 503
        clock.set(now.addingTimeInterval(122 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertEqual(rows(store, runtime)["today"], "0 tokens")
        XCTAssertEqual(rows(store, runtime)["yesterday"], "0 tokens")
        XCTAssertEqual(store.usageBreakdown(for: month)?.totals[.tokens], 2_006_800_581,
                       "Oct 2 and Oct 29 remain available after the reread of today and yesterday fails")
    }

    func testMissingWorkspaceCreditsDoNotHideOrBlockTokenCounts() async throws {
        let status = TestSwitch<Int?>(429)
        let (store, runtime, http, clock) = try makeAccount(planType: "team", creditStatus: status)
        let month = try descriptor(runtime, "last30")
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertNotNil(store.usageBreakdown(for: month))

        status.value = nil
        clock.set(now.addingTimeInterval(30 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true, rereadHourly: true)
        XCTAssertEqual(reportRequests(http).filter { $0.url.path.hasSuffix("usage-counts") }.count, 2)
        XCTAssertEqual(reportRequests(http).filter { $0.url.path.hasSuffix("token-usage-breakdown") }.count, 1)
        XCTAssertEqual(rows(store, runtime)["last30"], "2B tokens")

        clock.set(now.addingTimeInterval(61 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        let full = try XCTUnwrap(store.usageBreakdown(for: month))
        XCTAssertEqual(full.totals[.credits], 15.5)

        status.value = 503
        clock.set(now.addingTimeInterval(122 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertEqual(rows(store, runtime), ["today": "0 tokens", "yesterday": "8.1M tokens", "last30": "2B tokens"])
        let partial = try XCTUnwrap(store.usageBreakdown(for: month))
        XCTAssertEqual(partial.totals[.tokens], full.totals[.tokens])
        XCTAssertEqual(partial.totals[.credits], 3, "only Oct 29's charge remains after the credit reread fails")
    }

    func testTheCreditLimitShowsWhatTheWorkspaceLetsTheMemberSpend() async throws {
        let limit = #"{"source":"workspace_spend_controls","limit":"25000","used":"8000","remaining":"17000","used_percent":32,"remaining_percent":68,"reset_after_seconds":86400,"reset_at":1793520000}"#
        let (store, runtime, _, _) = try makeAccount(planType: "team", individualLimit: limit)

        _ = await store.refresh(providerID: runtime.provider.id, force: true)

        let data = store.data(for: try descriptor(runtime, "creditLimit"))
        XCTAssertEqual(data.used, 8_000)
        XCTAssertEqual(data.limit, 25_000)
        XCTAssertEqual(data.resetsAt, Date(timeIntervalSince1970: 1_793_520_000))

        let (unlimitedStore, unlimited, _, _) = try makeAccount()
        _ = await unlimitedStore.refresh(providerID: unlimited.provider.id, force: true)
        XCTAssertFalse(unlimitedStore.data(for: try descriptor(unlimited, "creditLimit")).hasData, "a Pro plan has no credit limit")
    }

    private func requestsFor(_ http: RoutingHTTPClient, _ route: String) -> HTTPRequest? {
        reportRequests(http).first { $0.url.path.hasSuffix(route) }
    }
}

final class CodexUsageReportsTests: XCTestCase {
    func testAMalformedDayRejectsTheWholeReport() {
        for body in [
            #"{"data":{}}"#,
            #"{"data":[{"date":"2026-10-30"}]}"#,
            #"{"data":[{"date":"2026-10-30","totals":{"turns":-1}}]}"#,
            #"{"data":[{"date":"2026-10-30","totals":{"turns":3,"text_total_tokens":"lots"}}]}"#,
            #"{"data":[{"totals":{"turns":3}}]}"#
        ] {
            XCTAssertNil(CodexUsageReports.counts(Data(body.utf8)), body)
        }
        XCTAssertNil(CodexUsageReports.workspaceCredits(Data(
            #"{"data":[{"date":"2026-10-30","premium_usage_values":{"credit_usage_credits":{"cli":"lots"}}}]}"#.utf8
        )))
        XCTAssertNil(CodexUsageReports.enterpriseCredits(Data(#"{"data":[{"date":"2026-10-30","values":{"a":"lots"}}]}"#.utf8)))
    }

    func testRecordsForOneDateAddUpAndADateTheCountsLeaveOutHasNoTurns() throws {
        let counts = try XCTUnwrap(CodexUsageReports.counts(Data(#"""
        {"data":[{"date":"2026-10-30","totals":{"turns":10,"text_total_tokens":100}},
                 {"date":"2026-10-30","totals":{"turns":10,"text_total_tokens":100}},
                 {"date":"2026-10-29","totals":{"turns":3,"text_total_tokens":null}}]}
        """#.utf8)))
        XCTAssertEqual(counts.days["2026-10-30"]?.totals.values, [.turns: 20, .tokens: 200])
        XCTAssertEqual(counts.days["2026-10-29"]?.totals.values, [.turns: 3])
        XCTAssertEqual(counts.quietDay.totals.values, [:])
    }

    func testAModelWithoutChargedCreditsLeavesTheOtherModelsAndDayTotalIntact() throws {
        let report = try XCTUnwrap(CodexUsageReports.workspaceCredits(Data(#"""
        {"data":[{"date":"2026-10-30","premium_usage_values":{"credit_usage_credits":{"cli":2.5,"desktop_app":10}},
                  "models":[{"model":"a","credits":9,"on_demand_credits":2},{"model":"b","credits":9}]}]}
        """#.utf8)))

        XCTAssertEqual(report.days["2026-10-30"]?.totals.values, [.credits: 12.5])
        XCTAssertEqual(report.days["2026-10-30"]?.byModel, ["a": UsageTotals(values: [.credits: 2])])
    }

    func testASecondRecordWithoutAttributionKeepsTheFirstRecordsNamedTurnShare() throws {
        let named = #"{"date":"2026-10-30","totals":{"turns":3,"text_total_tokens":9},"models":[{"model":"A","turns":3}]}"#
        let unnamed = #"{"date":"2026-10-30","totals":{"turns":1,"text_total_tokens":1}}"#
        for records in [[named, unnamed], [unnamed, named]] {
            let details = try october30("{\"data\":[" + records.joined(separator: ",") + "]}")
            XCTAssertEqual(details.totals[.turns], 4)
            XCTAssertEqual(details.totals[.tokens], 10)
            XCTAssertEqual(details.models(by: .share).map(\.name), ["A"])
            XCTAssertEqual(details.models(by: .share).first?.share, 0.75)
        }
    }

    func testModelThatReportsTokensWithoutTurnsRetainsItsTokenRanking() throws {
        let details = try october30(
            #"{"data":[{"date":"2026-10-30","totals":{"turns":2,"text_total_tokens":50},"models":[{"model":"A","credits":0,"text_total_tokens":50}]}]}"#
        )
        XCTAssertEqual(details.models(by: .tokens).first?.tokens, 50)
    }

    /// The Today breakdown of a counts report, read on Oct 30.
    private func october30(_ source: String) throws -> UsageBreakdown {
        let report = try XCTUnwrap(CodexUsageReports.counts(Data(source.utf8)))
        let date = try XCTUnwrap(OpenUsageISO8601.date(from: "2026-10-30T00:00:00Z"))
        let day = try XCTUnwrap(report.days["2026-10-30"])
        return try XCTUnwrap(UsageBreakdown(.today, in: UsageHistory(calendar: Calendar.utc, asOf: date, days: [date: day])))
    }
}
