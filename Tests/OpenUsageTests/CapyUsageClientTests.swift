import XCTest
@testable import OpenUsage

final class CapyUsageClientTests: XCTestCase {
    static let now = OpenUsageISO8601.date(from: "2026-12-15T09:41:00Z")!
    static let billing = #"""
    {"balance":{"grantedCredits":320000,"usedCredits":208450,"remainingCredits":111550,"unlimited":false,
                "sources":[{"kind":"plan","resetsAt":"2027-01-04T00:00:00Z"},{"kind":"purchase","resetsAt":null}]},
     "period":{"start":"2026-12-04T00:00:00Z","end":"2027-01-04T00:00:00Z"},
     "included":[
       {"feature":"review_credits","granted":100,"used":28,"remaining":72,"resetsAt":"2026-12-22T00:00:00Z"},
       {"feature":"machine_hours","granted":500,"used":260.5,"remaining":239.5,"resetsAt":"2027-01-04T00:00:00Z"}]}
    """#

    static func http(billing: String = billing, pages: @escaping @Sendable ([String: String]) -> HTTPResponse) -> RoutingHTTPClient {
        RoutingHTTPClient { request in
            XCTAssertEqual(request.headers["Authorization"], "Bearer session-jwt")
            switch request.url.path() {
            case "/app/orgs/org_1/billing": return .json(billing)
            case "/app/orgs/org_1/billing/usage/series": return pages(query(request))
            default: return .status(404)
            }
        }
    }

    static func query(_ request: HTTPRequest) -> [String: String] {
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    static func series(_ buckets: String...) -> HTTPResponse {
        .json(#"{"timeZone":"UTC","bucket":"day","keys":[],"buckets":[\#(buckets.joined(separator: ","))]}"#)
    }

    static func bucket(_ day: String, _ slices: String) -> String {
        #"{"start":"\#(day)T00:00:00.000Z","totalCredits":0,"slices":[\#(slices)]}"#
    }

    func testBillingAndSeriesFillEveryMetricInDollarsAndMinutesAndCountEachChargeAndTokenOnce() async throws {
        let recent = [
            Self.bucket("2026-12-05", #"{"key":"paid","credits":0,"tokens":{"inputTokens":2,"outputTokens":0,"cacheReadTokens":0,"cacheWriteTokens":0}}"#),
            Self.bucket("2026-12-14", #"""
            {"key":"paid","credits":3000,"tokens":{"inputTokens":0,"outputTokens":10,"cacheReadTokens":0,"cacheWriteTokens":0}},
            {"key":"token_fee","credits":500},{"key":"byok","credits":4000}
            """#),
            Self.bucket("2026-12-15", #"""
            {"key":"paid","credits":1500},{"key":"byok","credits":6000},
            {"key":"subscription","credits":5000,"tokens":{"inputTokens":100,"outputTokens":20,"cacheReadTokens":80,"cacheWriteTokens":40}}
            """#)
        ]
        let http = Self.http { query in
            XCTAssertEqual(query["timeZone"], "UTC")
            XCTAssertEqual(query["dimension"], "route")
            XCTAssertEqual(query["to"], "2026-12-15T09:41:00.000Z")
            if query["from"] == "2026-12-04T00:00:00.000Z" { return Self.series(recent[0], recent[1], recent[2]) }
            XCTAssertEqual(query["from"], "2026-11-16T00:00:00.000Z")
            return Self.series(Self.bucket("2026-11-20", #"{"key":"paid","credits":10000}"#), recent[0], recent[1], recent[2])
        }

        let usage = try await CapyUsageClient(http: http).fetch(token: "session-jwt", organization: "org_1", now: Self.now)

        let date = { OpenUsageISO8601.date(from: $0)! }
        XCTAssertEqual(usage.credits, .init(remaining: 111.55, granted: 320, resetsAt: date("2027-01-04T00:00:00Z")))
        XCTAssertEqual(usage.reviewCredits, .init(remaining: 72, granted: 100, resetsAt: date("2026-12-22T00:00:00Z")))
        XCTAssertEqual(usage.machineMinutes, .init(remaining: 14_370, granted: 30_000, resetsAt: date("2027-01-04T00:00:00Z")))
        XCTAssertEqual(usage.today, .init(billedDollars: 1.5, tokens: 140, connectedSubscription: 5, byok: 6))
        XCTAssertEqual(usage.yesterday, .init(billedDollars: 3.5, tokens: 10, byok: 4))
        XCTAssertEqual(usage.last30Days, .init(billedDollars: 15, tokens: 152, connectedSubscription: 5, byok: 10))
        XCTAssertEqual(usage.period?.totals, CapyUsage.Totals(billedDollars: 5, tokens: 152, connectedSubscription: 5, byok: 10))
        XCTAssertEqual(http.requests.count, 3)
    }

    func testThePeriodReadsItsOwnRangeEvenWhenItStartsMidDay() async throws {
        let billing = #"{"period":{"start":"2026-12-15T08:00:00Z","end":"2027-01-15T08:00:00Z"}}"#
        let http = Self.http(billing: billing) { query in
            if query["from"] == "2026-12-15T08:00:00.000Z" { return Self.series(Self.bucket("2026-12-15", #"{"key":"paid","credits":2000}"#)) }
            return Self.series(Self.bucket("2026-12-15", #"{"key":"paid","credits":3000}"#))
        }
        let usage = try await CapyUsageClient(http: http).fetch(token: "session-jwt", organization: "org_1", now: Self.now)
        XCTAssertEqual(usage.today, .init(billedDollars: 3))
        XCTAssertEqual(usage.period?.totals, CapyUsage.Totals(billedDollars: 2))
        XCTAssertNil(usage.credits)
    }

    func testRefusalsAndBrokenPagesNeverPublishPartialUsage() async {
        let cases: [(HTTPResponse, ProviderError)] = [
            (.status(401), .signInExpired(.capy)),
            (.status(403), .unavailable("Capy didn’t allow this account to see the organization’s billing.")),
            (.status(503), .requestFailed(503)),
            (.json(#"{"buckets":[{"start":"2026-12-14T00:00:00Z"}]}"#), .invalidResponse),
            (.json(#"{"items":[]}"#), .invalidResponse)
        ]
        for (answer, expected) in cases {
            let http = Self.http { _ in answer }
            do {
                _ = try await CapyUsageClient(http: http).fetch(token: "session-jwt", organization: "org_1", now: Self.now)
                XCTFail("expected \(expected)")
            } catch {
                XCTAssertEqual(error as? ProviderError, expected)
            }
        }
    }
}
