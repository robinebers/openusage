import XCTest
@testable import OpenUsage

@MainActor
final class CursorDailyUsageTests: XCTestCase {
    nonisolated private static let totals = #"""
    {"availability":"available","startTime":"2027-01-01T00:00:00.000Z","endTime":"2027-01-03T00:00:00.000Z",
     "totalTokens":5000000100,"totalContractedCost":"1.2345678000",
     "series":[{"dimensions":{"usageType":"included"},"points":[
       {"dayStartTime":"2027-01-01T00:00:00.000Z","tokens":5000000000,"contractedCost":"0.0000000000"}]},
       {"dimensions":{"usageType":"credits"},"points":[
       {"dayStartTime":"2027-01-01T00:00:00.000Z","tokens":100,"contractedCost":"1.2345678000"}]}],
     "other":{"totalTokens":0,"totalContractedCost":"0.0000000000"}}
    """#

    /// The model chart can include both an "Other" series and an unlabelled remainder.
    /// The sum of its points exceeds the headline, even though each series is consistent.
    nonisolated private static let models = #"""
    {"availability":"available","startTime":"2027-01-01T00:00:00.000Z","endTime":"2027-01-03T00:00:00.000Z",
     "totalTokens":5000000100,"totalContractedCost":"1.2345678000",
     "series":[{"dimensions":{"model":"grok-5-beta-high"},"points":[
       {"dayStartTime":"2027-01-01T00:00:00.000Z","tokens":3000000000,"contractedCost":"0.0000000000"}]},
       {"dimensions":{"model":"grok-5-beta-max"},"points":[
       {"dayStartTime":"2027-01-01T00:00:00.000Z","tokens":2000000000,"contractedCost":"0.0000000000"}]},
       {"dimensions":{"model":"Other"},"points":[
       {"dayStartTime":"2027-01-01T00:00:00.000Z","tokens":80,"contractedCost":"0.0000000000"}]}],
     "other":{"points":[{"dayStartTime":"2027-01-01T00:00:00.000Z","tokens":100,"contractedCost":"1.2345678000"}]}}
    """#

    private let start = Date(timeIntervalSince1970: 1_798_761_600)
    private var today: Date { start.addingTimeInterval(86_400) }

    private func source(_ http: RoutingHTTPClient) -> CursorDailyUsage {
        CursorDailyUsage(client: .init(http: http, accessToken: CursorFixtures.accessToken), accountID: "cursor@1")
    }

    func testOnlyUsageTypesSupplyDailyTotalsWhenModelGroupsOverlap() async throws {
        let http = RoutingHTTPClient { request in
            let body = request.body.flatMap(ProviderParse.jsonObject)
            switch body?["groupBy"] as? [String] {
            case ["usageType"]: return .json(Self.totals)
            case ["model"]: return .json(Self.models)
            default: return .status(400)
            }
        }
        let result = await source(http).read([today, start], asOf: today.addingTimeInterval(50))
        XCTAssertEqual(result.days[today]?.totals, .zero([.spend, .tokens]))
        XCTAssertEqual(result.days[start]?.totals[.tokens], 5_000_000_100)
        XCTAssertEqual(result.days[start]?.totals[.spend], 1.2345678)
        XCTAssertEqual(result.days[start]?.byModel, [
            "Grok 5": UsageTotals(values: [.spend: 0, .tokens: 5_000_000_000])
        ])
        XCTAssertEqual(http.requests.count, 2)
        for request in http.requests {
            XCTAssertEqual(request.url, CursorUsageClient.dailyUsageURL)
            XCTAssertEqual(request.method, "POST")
            XCTAssertEqual(request.headers["Origin"], "https://cursor.com")
            XCTAssertEqual(request.headers["Cookie"], "WorkosCursorSessionToken=user_fake%3A%3A\(CursorFixtures.accessToken)")
            let body = try XCTUnwrap(request.body.flatMap(ProviderParse.jsonObject))
            XCTAssertEqual(body["scope"] as? String, "user")
            XCTAssertEqual(body["startTime"] as? String, "2027-01-01T00:00:00.000Z")
            XCTAssertEqual(body["endTime"] as? String, "2027-01-03T00:00:00.000Z")
        }
    }

    func testRateLimitedModelsKeepTheTotalsAndRespectRetryAfter() async {
        let http = RoutingHTTPClient { request in
            let body = request.body.flatMap(ProviderParse.jsonObject)
            if body?["groupBy"] as? [String] == ["usageType"] { return .json(Self.totals) }
            return .status(429, headers: ["retry-after": "120"])
        }
        let result = await source(http).read([today, start], asOf: today.addingTimeInterval(50))
        XCTAssertEqual(result.days[start]?.totals[.tokens], 5_000_000_100)
        XCTAssertEqual(result.days[start]?.totals[.spend], 1.2345678)
        XCTAssertNil(result.days[start]?.byModel)
        XCTAssertEqual(result.rateLimitedFor, 120)
    }

    func testQuietDaysNeedNoModelRequestAndDifferFromAFailedRead() async {
        let quiet = RoutingHTTPClient { _ in
            .json(#"""
            {"availability":"available","startTime":"2027-01-01T00:00:00Z","endTime":"2027-01-03T00:00:00Z",
             "totalTokens":0,"totalContractedCost":"0","series":[]}
            """#)
        }
        let read = await source(quiet).read([today, start], asOf: today)
        XCTAssertEqual(read.days.count, 2)
        XCTAssertEqual(read.days[today]?.totals, .zero([.spend, .tokens]))
        XCTAssertEqual(quiet.requests.count, 1)
        let failed = RoutingHTTPClient { _ in .status(503) }
        let unread = await source(failed).read([today, start], asOf: today)
        XCTAssertTrue(unread.days.isEmpty)
        XCTAssertEqual(failed.requests.count, 1)
    }

    func testIncompleteOrInvalidTotalsAreRejected() {
        for (old, new) in [("available", "unavailable"), ("5000000100", "1"), (#""tokens":100"#, #""tokens":-1"#),
                           ("2027-01-03", "2027-01-04"), ("dayStartTime", "missing"), ("contractedCost", "missing")] {
            let data = Data(Self.totals.replacingOccurrences(of: old, with: new).utf8)
            XCTAssertNil(CursorDailyUsage.parse(data, start: start, end: start.addingTimeInterval(172_800), groupBy: .usageType))
        }
    }
}
