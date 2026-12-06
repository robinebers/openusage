import XCTest
@testable import OpenUsage

enum OllamaFixtures {
    /// 20:30 UTC on 30 October, already 31 October in Dubai, so rows read on the local clock would miss.
    static let now = Date(timeIntervalSince1970: 1_793_392_200)
    static let utcToday = 1_793_318_400
    /// A free ollama.com account: no allowance, no session or weekly limits, no purchased credits, no usage.
    static let freeAccount = #"{"ID":"u1","Email":"free@example.com","Name":"free","Plan":"free"}"#
    static let freeBalance = #"{"included":{"balance_usd":0,"allowance_usd":0,"period":{"from":"2026-10-14T00:00:00Z","until":"2026-11-14T00:00:00Z"}},"purchased":{"balance_usd":0}}"#
    private static let zeros = #""request_count":0,"usage_usd":0,"input_tokens":0,"cached_input_tokens":0,"output_tokens":0"#

    /// `/api/usage` for the range the request asks for: a bucket per UTC day up to `now`, each with the
    /// fields `bucket` gives the day that many days back.
    static func usage(_ request: HTTPRequest, totals: String, bucket: (_ daysAgo: Int) -> String) -> HTTPResponse {
        let query = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let range = query.first { $0.name == "range" }?.value ?? "7d"
        let days = range == "30d" ? 30 : 7
        let iso = ISO8601DateFormatter()
        let buckets = (0...days).reversed().map { daysAgo in
            let from = Date(timeIntervalSince1970: TimeInterval(utcToday - daysAgo * 86_400))
            let until = daysAgo == 0 ? now : from.addingTimeInterval(86_400)
            return #"{"from":"\#(iso.string(from: from))","until":"\#(iso.string(from: until))",\#(bucket(daysAgo))}"#
        }
        let start = iso.string(from: Date(timeIntervalSince1970: TimeInterval(utcToday - days * 86_400)))
        let body = #"{"range":"\#(range)","scope":"self","granularity":"day","group_by":"model","from":"\#(start)","#
            + #""until":"\#(iso.string(from: now))","totals":{\#(totals)},"buckets":[\#(buckets.joined(separator: ","))]}"#
        return .json(body)
    }

    /// A day of 4 requests worth $0.25 over two models, today twice that so far, a quiet yesterday, and a
    /// costly day 30 days back that Last 30 Days leaves out. A legacy plan reports request counts only.
    static func usage(_ request: HTTPRequest, legacy: Bool) -> HTTPResponse {
        func metrics(_ scale: Int, _ parts: (requests: Int, usd: Double, input: Int, cached: Int, output: Int)) -> String {
            let requests = #""request_count":\#(parts.requests * scale)"#
            guard !legacy else { return requests }
            return requests + #","usage_usd":\#(parts.usd * Double(scale)),"input_tokens":\#(parts.input * scale),"#
                + #""cached_input_tokens":\#(parts.cached * scale),"output_tokens":\#(parts.output * scale)"#
        }
        return usage(request, totals: #""request_count":0"#) { daysAgo in
            let scale = [0: 2, 1: 0, 30: 400][daysAgo] ?? 1
            let groups = scale == 0 ? "" : #"{"model":"glm-5.3-flash",\#(metrics(scale, (3, 0.2, 2_500, 1_000, 200)))},"#
                + #"{"model":"gpt-oss:120b",\#(metrics(scale, (1, 0.05, 500, 0, 100)))}"#
            return #"\#(daysAgo == 0 ? #""partial":true,"# : "")\#(metrics(scale, (4, 0.25, 3_000, 1_000, 300))),"groups":[\#(groups)]"#
        }
    }

    /// An account's three endpoints. Without `usage`, every day answers with zeros and no model groups, as
    /// ollama.com does for an unused key.
    static func route(
        balance: String, account: String = freeAccount, usage: (@Sendable (HTTPRequest) -> HTTPResponse)? = nil
    ) -> @Sendable (HTTPRequest) async throws -> HTTPResponse {
        { request in
            switch request.url.path {
            case OllamaUsageClient.balancePath: .json(balance)
            case OllamaUsageClient.usagePath: usage?(request) ?? Self.usage(request, totals: zeros) { _ in #"\#(zeros),"groups":[]"# }
            default: .json(account)
            }
        }
    }
}

@MainActor
final class OllamaUsageHistoryTests: XCTestCase {
    nonisolated private static let now = OllamaFixtures.now
    nonisolated private static let balance = #"{"included":{"balance_usd":72.5,"allowance_usd":100}}"#
    private static let historyKeys = ["today", "yesterday", "last30", "requests"]

    private func makeAccount(
        usage status: TestSwitch<Int?> = TestSwitch(nil), legacy: Bool = false
    ) throws -> (WidgetDataStore, AccountProviderRuntime, RoutingHTTPClient, TestClock) {
        try makeAccount(OllamaFixtures.route(balance: Self.balance, account: #"{"Plan":"pro"}"#) { request in
            status.value.map { HTTPResponse(statusCode: $0, headers: [:], body: Data()) } ?? OllamaFixtures.usage(request, legacy: legacy)
        })
    }

    private func makeAccount(
        _ route: @escaping @Sendable (HTTPRequest) async throws -> HTTPResponse
    ) throws -> (WidgetDataStore, AccountProviderRuntime, RoutingHTTPClient, TestClock) {
        let account = Account(kind: .ollama, label: "Ollama")
        let vault = InMemoryCredentialVault()
        try vault.save(.apiKey("ollama-key"), for: account.id)
        let clock = TestClock(Self.now)
        let http = RoutingHTTPClient(handler: route)
        let runtime = AccountProviderRuntime(account: account, vault: vault, http: http, now: { clock.now })
        return (WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults(), now: { clock.now }), runtime, http, clock)
    }

    private func rows(_ store: WidgetDataStore, _ runtime: AccountProviderRuntime) -> [String: String] {
        var rows: [String: String] = [:]
        for descriptor in runtime.widgetDescriptors where Self.historyKeys.contains(descriptor.key) {
            let data = store.data(for: descriptor)
            if data.hasData { rows[descriptor.key] = data.unboundedDetail }
        }
        return rows
    }

    private func usageQueries(_ http: RoutingHTTPClient) -> [String?] {
        http.requests.filter { $0.url.path == OllamaUsageClient.usagePath }.map(\.url.query)
    }

    private static let fullRows = [
        "today": "$0.50 · 6.6K tokens",
        "yesterday": "$0 · 0 tokens",
        "last30": "$7.50 · 99K tokens",
        "requests": "120 in 30 days"
    ]

    func testTheRowsShowWhatOllamaReportedForEachUTCDayAndTokensCountCachedInputOnce() async throws {
        let (store, runtime, http, _) = try makeAccount()

        _ = await store.refresh(providerID: runtime.provider.id, force: true)

        XCTAssertNil(store.errorMessage(for: runtime.provider.id))
        XCTAssertEqual(rows(store, runtime), Self.fullRows)
        XCTAssertEqual(usageQueries(http), ["range=30d&group_by=model"], "one call reads all 30 days")
        let request = try XCTUnwrap(http.requests.first { $0.url.path == OllamaUsageClient.usagePath })
        XCTAssertEqual(request.url.host, "ollama.com")
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.headers["Authorization"], "Bearer ollama-key")
        let balance = try XCTUnwrap(http.requests.first { $0.url.path == OllamaUsageClient.balancePath })
        XCTAssertEqual(balance.url, URL(string: "https://ollama.com/api/balance"))
        XCTAssertEqual(balance.headers["Authorization"], "Bearer ollama-key")
        let monthly = store.data(for: try XCTUnwrap(runtime.widgetDescriptors.first { $0.key == "monthly" }))
        XCTAssertEqual(monthly.used, 27.5)
        XCTAssertEqual(monthly.limit, 100)
        XCTAssertEqual(monthly.kind, .dollars)
    }

    func testTodayAndYesterdayAreReadAgainHourlyFromTheLastSevenDaysAndOnCommandR() async throws {
        let (store, runtime, http, clock) = try makeAccount()
        _ = await store.refresh(providerID: runtime.provider.id, force: true)

        clock.set(Self.now.addingTimeInterval(5 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertEqual(usageQueries(http).count, 1, "no history read within the hour")
        XCTAssertEqual(rows(store, runtime), Self.fullRows, "the rows keep the last read meanwhile")

        clock.set(Self.now.addingTimeInterval(61 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        clock.set(Self.now.addingTimeInterval(62 * 60))
        _ = await store.refresh(providerIDs: [runtime.provider.id], force: true)

        XCTAssertEqual(usageQueries(http), ["range=30d&group_by=model", "range=7d&group_by=model", "range=7d&group_by=model"])
        XCTAssertEqual(rows(store, runtime), Self.fullRows)
    }

    func testALegacyPlanThatReportsOnlyRequestsShowsItsRequestsAndZeroRanges() async throws {
        let (store, runtime, _, _) = try makeAccount(legacy: true)

        _ = await store.refresh(providerID: runtime.provider.id, force: true)

        XCTAssertEqual(rows(store, runtime), [
            "today": "$0 · 0 tokens", "yesterday": "$0 · 0 tokens", "last30": "$0 · 0 tokens", "requests": "120 in 30 days"
        ])
    }

    func testASuccessfulReadCoversOmittedDaysWithoutInventingFigures() async {
        let sparse = #"{"granularity":"day","buckets":[{"from":"2026-10-29T00:00:00Z","until":"2026-10-30T00:00:00Z","request_count":3}]}"#
        let answer = TestSwitch(HTTPResponse.json(sparse))
        let http = RoutingHTTPClient { _ in answer.value }
        let source = OllamaHistorySource(client: OllamaUsageClient(http: http), apiKey: "key", accountID: "ollama")
        let dates = UsageHistory.dayStarts(0..<2, now: Self.now, calendar: source.calendar)
        let read = await source.read(dates, asOf: Self.now)
        XCTAssertEqual(read.days[dates[0]], UsageDay(totals: UsageTotals()))
        XCTAssertEqual(read.days[dates[1]]?.totals.values, [.requests: 3])

        answer.value = HTTPResponse(statusCode: 500, headers: [:], body: Data())
        let failed = await source.read(dates, asOf: Self.now)
        XCTAssertTrue(failed.days.isEmpty)
    }

    func testAFailedReadZeroesTheRangesKeepsTheCardAndWaitsAnHour() async throws {
        let status = TestSwitch<Int?>(500)
        let (store, runtime, http, clock) = try makeAccount(usage: status)

        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertNil(store.errorMessage(for: runtime.provider.id))
        XCTAssertEqual(rows(store, runtime), ["today": "$0 · 0 tokens", "yesterday": "$0 · 0 tokens", "last30": "$0 · 0 tokens"],
                       "Requests has no range to show")
        let monthly = try XCTUnwrap(runtime.widgetDescriptors.first { $0.key == "monthly" })
        XCTAssertTrue(store.data(for: monthly).hasData)

        status.value = nil
        clock.set(Self.now.addingTimeInterval(5 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertEqual(usageQueries(http).count, 1, "a failed read waits an hour too")

        clock.set(Self.now.addingTimeInterval(61 * 60))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertEqual(usageQueries(http), ["range=30d&group_by=model", "range=30d&group_by=model"], "every day is still unread")
        XCTAssertEqual(rows(store, runtime), Self.fullRows)
    }

    func testEachWindowRowHasABreakdownOnUTCDaysAndTheRequestsRowHasNone() async throws {
        let (store, runtime, _, _) = try makeAccount()
        let descriptor = { (key: String) in try XCTUnwrap(runtime.widgetDescriptors.first { $0.key == key }) }

        _ = await store.refresh(providerID: runtime.provider.id, force: true)

        let today = try XCTUnwrap(store.usageBreakdown(for: try descriptor("today")))
        XCTAssertEqual(today.totals.values, [
            .usageValue: 0.5, .requests: 8, .tokens: 6_600, .inputTokens: 6_000, .cacheReadTokens: 2_000, .outputTokens: 600
        ])
        XCTAssertEqual(today.modelFigures, [.cost, .tokens])
        XCTAssertEqual(today.models.map(\.name), ["glm-5.3-flash", "gpt-oss:120b"])
        XCTAssertEqual(today.models.map(\.dollars), [0.4, 0.1])
        XCTAssertEqual(today.models.map(\.tokens), [5_400, 1_200])
        let last30 = try XCTUnwrap(store.usageBreakdown(for: try descriptor("last30")))
        XCTAssertEqual(last30.models.map(\.tokens), [81_000, 18_000])
        XCTAssertNil(store.usageBreakdown(for: try descriptor("requests")))
    }

    func testDaysParseOllamasBucketsAndAnyMalformedBucketRejectsTheRead() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        func days(_ buckets: String, granularity: String = "day") -> [Date: UsageDay]? {
            OllamaHistorySource.days(Data(#"{"granularity":"\#(granularity)","buckets":[\#(buckets)]}"#.utf8), calendar: utc)
        }
        let september30 = try XCTUnwrap(OpenUsageISO8601.date(from: "2026-09-30T00:00:00Z"))
        let day = #""from":"2026-09-30T00:00:00Z","until":"2026-10-01T00:00:00Z""#
        let documented = #"{\#(day),"request_count":8,"usage_usd":0.0166,"input_tokens":52000,"cached_input_tokens":30000,"#
            + #""output_tokens":7000,"groups":[{"model":"glm-5.3-flash","request_count":6,"usage_usd":0.0066,"#
            + #""input_tokens":48000,"cached_input_tokens":30000,"output_tokens":6000},{"model":"glm-5.3","#
            + #""request_count":2,"usage_usd":0.01,"input_tokens":4000,"cached_input_tokens":0,"output_tokens":1000}]}"#

        let parsed = try XCTUnwrap(days(documented)?[september30])
        XCTAssertEqual(parsed.totals.values, [
            .requests: 8, .usageValue: 0.0166, .tokens: 59_000, .inputTokens: 52_000, .cacheReadTokens: 30_000, .outputTokens: 7_000
        ])
        XCTAssertEqual(parsed.byModel?["glm-5.3"]?[.tokens], 5_000)
        XCTAssertEqual(days(#"{\#(day),"request_count":3}"#)?[september30]?.totals.values, [.requests: 3], "a legacy day has requests only")
        XCTAssertNil(days(#"{\#(day),"request_count":9,"groups":[{"model":"a","request_count":1}],"remainder":{"request_count":8}}"#)?[september30]?.byModel,
                     "usage beyond the named models leaves the day unsplit")
        XCTAssertEqual(days(#"{\#(day),"request_count":0,"groups":[]}"#)?[september30]?.byModel, [:])

        for bucket in [
            #"{\#(day)}"#,
            #"{\#(day),"request_count":-1}"#,
            #"{\#(day),"request_count":1,"usage_usd":"lots"}"#,
            #"{\#(day),"request_count":1,"groups":[{"request_count":1}]}"#,
            #"{\#(day),"request_count":2,"groups":[{"model":"a","request_count":1},{"model":"a","request_count":1}]}"#,
            #"{"from":"2026-09-30T02:00:00Z","until":"2026-09-30T03:00:00Z","request_count":1}"#,
            #"{"from":"2026-09-30T00:00:00Z","until":"2026-10-02T00:00:00Z","request_count":1}"#,
            #"{\#(day),"request_count":1},{\#(day),"request_count":1}"#
        ] {
            XCTAssertNil(days(bucket), bucket)
        }
        XCTAssertNil(days(#"{\#(day),"request_count":1}"#, granularity: "hour"))
    }

    func testAFreeAccountRefreshesWithAZeroBalanceZeroUsageAndNoMonthlyRow() async throws {
        let (store, runtime, _, _) = try makeAccount(OllamaFixtures.route(balance: OllamaFixtures.freeBalance))
        _ = await store.refresh(providerID: runtime.provider.id, force: true)

        XCTAssertNil(store.errorMessage(for: runtime.provider.id))
        XCTAssertEqual(store.plan(for: runtime.provider.id), "Free")
        var shown: [String: String] = [:]
        for descriptor in runtime.widgetDescriptors {
            let data = store.data(for: descriptor)
            if data.hasData { shown[descriptor.key] = data.unboundedDetail }
        }
        XCTAssertEqual(shown, [
            "purchasedCredits": "$0 left",
            "today": "$0 · 0 tokens",
            "yesterday": "$0 · 0 tokens",
            "last30": "$0 · 0 tokens",
            "requests": "0 in 30 days"
        ], "a $0 allowance is no monthly allowance; the balance and the usage rows show at 0")
    }

    func testABalanceBodyWithoutAnIncludedObjectIsStillInvalid() async throws {
        for body in [#"{"purchased":{"balance_usd":0}}"#, #"{"ok":true}"#, "[]"] {
            let (store, runtime, _, _) = try makeAccount(OllamaFixtures.route(balance: body))
            _ = await store.refresh(providerID: runtime.provider.id, force: true)
            XCTAssertEqual(store.errorMessage(for: runtime.provider.id), ProviderError.invalidResponse.localizedDescription, body)
        }
    }
}
