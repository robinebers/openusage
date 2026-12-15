import XCTest
@testable import OpenUsage

final class CapyUsageClientTests: XCTestCase {
    static let now = OpenUsageISO8601.date(from: "2026-12-15T09:41:00Z")!
    static let billing = #"""
    {"balance":{"grantedCredits":320,"usedCredits":208.45,"remainingCredits":111.55,"unlimited":false,
                "sources":[{"kind":"plan","resetsAt":"2027-01-04T00:00:00Z"},{"kind":"purchase","resetsAt":null}]},
     "period":{"start":"2026-12-04T00:00:00Z","end":"2027-01-04T00:00:00Z"},
     "included":[
       {"feature":"review_credits","granted":100,"used":28,"remaining":72,"resetsAt":"2026-12-22T00:00:00Z"},
       {"feature":"machine_hours","granted":30000,"used":15634,"remaining":14366,"resetsAt":"2027-01-04T00:00:00Z"}]}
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

    static func page(_ items: String, cursor: String? = nil) -> HTTPResponse {
        .json(#"{"items":[\#(items)],"cursor":\#(cursor.map { "\"\($0)\"" } ?? "null")}"#)
    }

    func testBillingAndSeriesFillEveryMetricAndCountEachChargeAndTokenOnce() async throws {
        let http = Self.http { query in
            XCTAssertEqual(query["from"], "2026-11-16T00:00:00.000Z")
            XCTAssertEqual(query["to"], "2026-12-15T09:41:00.000Z")
            XCTAssertEqual(query["granularity"], "day")
            if query["cursor"] == "2:a+b" {
                return Self.page(#"""
                {"start":"2026-12-14T00:00:00Z","billedDollars":2,"tokens":{"outputTokens":10},"referenceDollars":{"byok":4}},
                {"start":"2026-12-15T00:00:00Z","billedDollars":1.5,"referenceDollars":{"connectedSubscription":5,"byok":6},
                 "tokens":{"inputTokens":100,"outputTokens":20,"cacheReadTokens":80}}
                """#)
            }
            return Self.page(#"""
            {"start":"2026-11-20T00:00:00Z","billedDollars":10},
            {"start":"2026-12-05T00:00:00Z","tokens":{"inputTokens":2}},
            {"start":"2026-12-14T00:00:00Z","billedDollars":1}
            """#, cursor: "2:a+b")
        }

        let usage = try await CapyUsageClient(http: http).fetch(token: "session-jwt", organization: "org_1", now: Self.now)

        let date = { OpenUsageISO8601.date(from: $0)! }
        XCTAssertEqual(usage.credits, .init(remaining: 111.55, granted: 320, resetsAt: date("2027-01-04T00:00:00Z")))
        XCTAssertEqual(usage.reviewCredits, .init(remaining: 72, granted: 100, resetsAt: date("2026-12-22T00:00:00Z")))
        XCTAssertEqual(usage.machineMinutes, .init(remaining: 14_366, granted: 30_000, resetsAt: date("2027-01-04T00:00:00Z")))
        XCTAssertEqual(usage.today, .init(billedDollars: 1.5, tokens: 120, connectedSubscription: 5, byok: 6))
        XCTAssertEqual(usage.yesterday, .init(billedDollars: 3, tokens: 10, byok: 4))
        XCTAssertEqual(usage.last30Days, .init(billedDollars: 14.5, tokens: 132, connectedSubscription: 5, byok: 10))
        XCTAssertEqual(usage.period?.totals, CapyUsage.Totals(billedDollars: 4.5, tokens: 132, connectedSubscription: 5, byok: 10))
        XCTAssertEqual(http.requests.count, 3)
    }

    func testAPeriodStartingMidDayReadsItsClippedPartSeparately() async throws {
        let billing = #"{"period":{"start":"2026-12-15T08:00:00Z","end":"2027-01-15T08:00:00Z"}}"#
        let http = Self.http(billing: billing) { query in
            if query["from"] == "2026-12-15T08:00:00.000Z" { return Self.page(#"{"start":"2026-12-15T08:00:00Z","billedDollars":2}"#) }
            XCTAssertEqual(query["to"], "2026-12-15T08:00:00.000Z")
            return Self.page(#"{"start":"2026-12-15T00:00:00Z","billedDollars":3}"#)
        }
        let usage = try await CapyUsageClient(http: http).fetch(token: "session-jwt", organization: "org_1", now: Self.now)
        XCTAssertEqual(usage.today, .init(billedDollars: 5))
        XCTAssertEqual(usage.period?.totals, CapyUsage.Totals(billedDollars: 2))
        XCTAssertNil(usage.credits)
    }

    func testRefusalsAndBrokenPagesNeverPublishPartialUsage() async {
        let cases: [(HTTPResponse, ProviderError)] = [
            (.status(401), .signInExpired(.capy)),
            (.status(403), .unavailable("Capy didn’t allow this account to see the organization’s billing.")),
            (.status(503), .requestFailed(503)),
            (Self.page(#"{"start":"2026-12-14T00:00:00Z"}"#, cursor: "loop"), .invalidResponse)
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
