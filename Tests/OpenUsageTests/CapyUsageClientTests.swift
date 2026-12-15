import XCTest
@testable import OpenUsage

final class CapyUsageClientTests: XCTestCase {
    private static let now = OpenUsageISO8601.date(from: "2026-12-31T00:15:00Z")!
    private static let noPlan = HTTPResponse.json(#"""
    {"currency":"USD","unlimited":false,"remainingDollars":null,"periodStart":null,"periodEnd":null}
    """#)

    func testOrganizationSeriesUsesTheSameUTCWindowAcrossPagesAndCountsEachChargeAndTokenOnce() async throws {
        let http = RoutingHTTPClient { request in
            XCTAssertEqual(request.method, "GET")
            XCTAssertEqual(request.headers["Authorization"], "Bearer synthetic")
            if request.url.absoluteString == "https://api.capy.ai/api/v1/usage/balance" {
                return .json(#"""
                {"currency":"USD","remainingDollars":-1.25,"unlimited":false,
                 "periodStart":"2026-12-01T00:00:00.000Z","periodEnd":"2027-01-01T00:00:00.000Z"}
                """#)
            }
            let query = Self.query(request)
            XCTAssertEqual(request.url.host(), "api.capy.ai")
            XCTAssertEqual(request.url.path(), "/api/v1/usage/series")
            XCTAssertEqual(query["from"], "2026-12-01T00:00:00.000Z")
            XCTAssertEqual(query["to"], "2026-12-31T00:15:00.000Z")
            XCTAssertEqual(query["granularity"], "day")
            XCTAssertNil(query["groupBy"])
            if let cursor = query["cursor"] {
                XCTAssertEqual(cursor, "2:a+b&c=")
                XCTAssertTrue(request.url.absoluteString.contains("%2B"))
                return Self.page(request, items: #"""
                {"start":"2026-12-30T00:00:00Z","billedDollars":2,"tokens":{"outputTokens":10},
                 "referenceDollars":{"byok":4}},
                {"start":"2026-12-31T00:00:00.000Z","end":"2026-12-31T00:15:00.000Z","dimensions":{},
                 "llmDollars":0.5,"imageDollars":0.25,"vmDollars":0.25,"standaloneTokenFeeDollars":0.5,
                 "billedDollars":1.5,"referenceDollars":{"connectedSubscription":5,"byok":6},
                 "tokens":{"inputTokens":100,"outputTokens":20,"cacheReadTokens":80,"cacheWriteTokens":10}}
                """#)
            }
            return Self.page(request, items: #"""
            {"start":"2026-12-01T00:00:00Z","billedDollars":10},
            {"start":"2026-12-02T00:00:00Z","tokens":{"inputTokens":2}},
            {"start":"2026-12-30T00:00:00Z","billedDollars":1}
            """#, cursor: "2:a+b&c=")
        }

        let usage = try await CapyUsageClient(http: http).fetch(token: "synthetic", now: Self.now)

        XCTAssertEqual(http.requests.count, 3)
        XCTAssertEqual(usage.credits, CapyUsage.Balance(remaining: -1.25))
        XCTAssertNil(usage.reviewCredits)
        XCTAssertNil(usage.machineMinutes)
        XCTAssertEqual(usage.today, .init(billedDollars: 1.5, tokens: 120, connectedSubscription: 5, byok: 6))
        XCTAssertEqual(usage.yesterday, .init(billedDollars: 2, tokens: 10, byok: 4))
        XCTAssertEqual(usage.last30Days, .init(billedDollars: 3.5, tokens: 132, connectedSubscription: 5, byok: 10))
        let period = try XCTUnwrap(usage.period)
        XCTAssertEqual(period.start, OpenUsageISO8601.date(from: "2026-12-01T00:00:00Z"))
        XCTAssertEqual(period.end, OpenUsageISO8601.date(from: "2027-01-01T00:00:00Z"))
        XCTAssertEqual(period.totals, CapyUsage.Totals(billedDollars: 13.5, tokens: 132, connectedSubscription: 5, byok: 10))
    }

    func testPeriodBeginningMidDayOnlyIncludesItsClippedPartOfToday() async throws {
        let boundary = "2026-12-31T00:10:00.500Z"
        let http = RoutingHTTPClient { request in
            if request.url.lastPathComponent == "balance" {
                return .json(#"""
                {"currency":"USD","remainingDollars":0,"unlimited":false,
                 "periodStart":"\#(boundary)","periodEnd":"2027-01-31T00:10:00.500Z"}
                """#)
            }
            let query = Self.query(request)
            if query["from"] == boundary {
                XCTAssertEqual(query["to"], "2026-12-31T00:15:00.000Z")
                return Self.page(request, items: #"{"start":"\#(boundary)","billedDollars":2}"#)
            }
            XCTAssertEqual(query["from"], "2026-12-02T00:00:00.000Z")
            XCTAssertEqual(query["to"], boundary)
            return Self.page(request, items: #"{"start":"2026-12-31T00:00:00Z","billedDollars":3}"#)
        }

        let usage = try await CapyUsageClient(http: http).fetch(token: "synthetic", now: Self.now)

        XCTAssertEqual(usage.credits, CapyUsage.Balance(remaining: 0))
        XCTAssertEqual(usage.period?.totals, CapyUsage.Totals(billedDollars: 2))
        XCTAssertEqual(usage.today, .init(billedDollars: 5))
        XCTAssertEqual(usage.yesterday, .init())
        XCTAssertEqual(usage.last30Days, usage.today)
    }

    func testRefreshReplacesRecentUsageAndKeepsZeroWindowsWithoutInventingABalance() async throws {
        let settled = TestSwitch(false)
        let http = RoutingHTTPClient { request in
            if request.url.lastPathComponent == "balance" {
                return settled.value ? Self.noPlan : .json(#"""
                {"currency":"USD","unlimited":true,"remainingDollars":null,"periodStart":null,"periodEnd":null}
                """#)
            }
            return Self.page(request, items: settled.value ? "" : #"{"start":"2026-12-30T00:00:00Z","billedDollars":2}"#)
        }
        let client = CapyUsageClient(http: http)
        let initial = try await client.fetch(token: "synthetic", now: Self.now)
        XCTAssertEqual(initial.credits, CapyUsage.Balance(unlimited: true))
        XCTAssertEqual(initial.yesterday.billedDollars, 2)

        settled.value = true
        let refreshed = try await client.fetch(token: "synthetic", now: Self.now)
        XCTAssertEqual(refreshed, CapyUsage())
    }

    func testBalanceErrorsStopBeforeReadingProjectScopedUsage() async {
        let cases: [(Int, ProviderError)] = [
            (401, .signInExpired(.capy)), (403, .requestFailed(403)),
            (429, .rateLimited(retryAfter: 60)), (503, .requestFailed(503))
        ]
        for (status, expected) in cases {
            let http = RoutingHTTPClient { _ in .status(status, headers: ["retry-after": "60"]) }
            do {
                _ = try await CapyUsageClient(http: http).fetch(token: "synthetic", now: Self.now)
                XCTFail("Expected HTTP \(status) to fail")
            } catch {
                XCTAssertEqual(error as? ProviderError, expected)
            }
            XCTAssertEqual(http.requests.count, 1)
        }
    }

    func testFailedOrMalformedNextPageNeverPublishesPartialUsage() async {
        for expected in [ProviderError.requestFailed(503), .invalidResponse] {
            let http = RoutingHTTPClient { request in
                if request.url.lastPathComponent == "balance" { return Self.noPlan }
                if Self.query(request)["cursor"] != nil && expected == .requestFailed(503) { return .status(503) }
                return Self.page(request, items: #"{"start":"2026-12-30T00:00:00Z","billedDollars":2}"#, cursor: "1:loop")
            }
            do {
                _ = try await CapyUsageClient(http: http).fetch(token: "synthetic", now: Self.now)
                XCTFail("Expected the failing page to invalidate the read")
            } catch {
                XCTAssertEqual(error as? ProviderError, expected)
            }
            XCTAssertEqual(http.requests.count, 3)
        }
    }

    private static func query(_ request: HTTPRequest) -> [String: String] {
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    private static func page(_ request: HTTPRequest, items: String, cursor: String? = nil) -> HTTPResponse {
        let query = query(request)
        let next = cursor.map { "\"\($0)\"" } ?? "null"
        return .json(#"""
        {"currency":"USD","from":"\#(query["from"] ?? "")","to":"\#(query["to"] ?? "")","granularity":"day",
         "groupBy":[],"items":[\#(items)],"cursor":\#(next)}
        """#)
    }
}
