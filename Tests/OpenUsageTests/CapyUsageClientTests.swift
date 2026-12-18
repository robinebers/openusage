import XCTest
@testable import OpenUsage

final class CapyUsageClientTests: XCTestCase {
    static let now = OpenUsageISO8601.date(from: "2026-12-15T09:41:00Z")!
    static let balance = #"""
    {"organization":{"id":"org_1","name":"Studio"},
     "grantedDollars":320,"usedDollars":208.45,"remainingDollars":111.55,"resetsAt":"2027-01-04T00:00:00.000Z","unlimited":false,
     "included":[
       {"feature":"review_credits","unit":"credits","granted":100,"used":28,"remaining":72,"resetsAt":"2026-12-22T00:00:00.000Z"},
       {"feature":"machine_minutes","unit":"minutes","granted":30000,"used":15634,"remaining":14366,"resetsAt":"2027-01-04T00:00:00.000Z"}]}
    """#

    static func http(balance: String = balance, series: @escaping @Sendable ([String: String]) -> HTTPResponse) -> RoutingHTTPClient {
        RoutingHTTPClient { request in
            XCTAssertEqual(request.headers["Authorization"], "Bearer capy_key")
            switch request.url.path() {
            case "/api/v1/usage/balance": return .json(balance)
            case "/api/v1/usage/series": return series(query(request))
            default: return .status(404)
            }
        }
    }

    static func query(_ request: HTTPRequest) -> [String: String] {
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    static func page(_ items: String..., cursor: String? = nil) -> HTTPResponse {
        .json(#"{"currency":"USD","from":"","to":"","granularity":"day","groupBy":["item"],"items":[\#(items.joined(separator: ","))],"cursor":\#(cursor.map { "\"\($0)\"" } ?? "null")}"#)
    }

    static func item(_ day: String, type: String, label: String? = nil, billed: Double = 0, subscription: Double = 0, byok: Double = 0,
                     input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0) -> String {
        #"""
        {"start":"\#(day)T00:00:00.000Z","end":"","dimensions":{"itemType":"\#(type)","label":\#(label.map { "\"\($0)\"" } ?? "null")},
         "llmDollars":0,"imageDollars":0,"vmDollars":0,"standaloneTokenFeeDollars":0,"billedDollars":\#(billed),
         "referenceDollars":{"connectedSubscription":\#(subscription),"byok":\#(byok)},
         "tokens":{"inputTokens":\#(input),"outputTokens":\#(output),"cacheReadTokens":\#(cacheRead),"cacheWriteTokens":\#(cacheWrite)}}
        """#
    }

    func testTheBalanceReadsCreditsReviewsAndMinutesWithTheirOwnResets() throws {
        let usage = try CapyUsageClient.usage(fromBalance: Data(Self.balance.utf8))
        let date = { OpenUsageISO8601.date(from: $0)! }
        XCTAssertEqual(usage.organization, "Studio")
        XCTAssertEqual(usage.credits, .init(remaining: 111.55, granted: 320, resetsAt: date("2027-01-04T00:00:00Z")))
        XCTAssertEqual(usage.reviewCredits, .init(remaining: 72, granted: 100, resetsAt: date("2026-12-22T00:00:00Z")))
        XCTAssertEqual(usage.machineMinutes, .init(remaining: 14_366, granted: 30_000, resetsAt: date("2027-01-04T00:00:00Z")))
    }

    func testTodaysBalanceAnswerStillShowsCreditsAndOtherUnitsAreNeverConverted() throws {
        let today = #"{"currency":"USD","remainingDollars":70,"unlimited":false,"periodStart":null,"periodEnd":null}"#
        XCTAssertEqual(try CapyUsageClient.usage(fromBalance: Data(today.utf8)), CapyUsage(credits: .init(remaining: 70)))

        let hours = #"{"unlimited":true,"included":[{"feature":"machine_minutes","unit":"hours","remaining":2}]}"#
        let usage = try CapyUsageClient.usage(fromBalance: Data(hours.utf8))
        XCTAssertNil(usage.machineMinutes)
        XCTAssertEqual(usage.credits?.unlimited, true)

        for broken in [#"{"unlimited":false,"included":[{"feature":"review_credits"},{"feature":"review_credits"}]}"#,
                       #"{"unlimited":false,"remainingDollars":"lots"}"#, #"{"remainingDollars":1}"#] {
            XCTAssertThrowsError(try CapyUsageClient.usage(fromBalance: Data(broken.utf8))) {
                XCTAssertEqual($0 as? ProviderError, .invalidResponse)
            }
        }
    }

    func testTheSeriesFillsEveryDayWithItsAPIValueTokensAndModelsAcrossPages() async throws {
        let http = Self.http { query in
            XCTAssertEqual(query["from"], "2026-11-16T00:00:00.000Z")
            XCTAssertEqual(query["to"], "2026-12-15T09:41:00.000Z")
            XCTAssertEqual(query["granularity"], "day")
            XCTAssertEqual(query["groupBy"], "item")
            XCTAssertEqual(query["limit"], "1000")
            if query["cursor"] == "2:a+b" {
                return Self.page(
                    Self.item("2026-12-15", type: "llm", label: "Claude Opus 5.5", subscription: 5, input: 100, output: 20, cacheRead: 80),
                    Self.item("2026-12-15", type: "llm", label: "Claude Opus 5.5", billed: 1.5, byok: 6, output: 20),
                    Self.item("2026-12-15", type: "machine", billed: 0.5)
                )
            }
            return Self.page(
                Self.item("2026-11-01", type: "llm", label: "Too Old", billed: 99),
                Self.item("2026-11-20", type: "image", label: "Nano Banana 2", billed: 10),
                Self.item("2026-12-14", type: "llm", label: "GPT-6.3 Astra", billed: 3, byok: 4, output: 10),
                cursor: "2:a+b"
            )
        }

        let days = try await CapyUsageClient(http: http).days(key: "capy_key", now: Self.now)
        let history = UsageHistory(calendar: .utc, asOf: Self.now, days: days)

        XCTAssertEqual(days.count, 30)
        XCTAssertEqual(history.summary(over: .today).usage.totals[.spend], 13)
        XCTAssertEqual(history.summary(over: .today).usage.totals[.tokens], 140)
        XCTAssertEqual(history.summary(over: .yesterday).usage.totals, UsageTotals(values: [
            .spend: 7, .tokens: 10, .inputTokens: 0, .cacheReadTokens: 0, .cacheWriteTokens: 0, .outputTokens: 10
        ]))
        let month = history.summary(over: .lastDays(30))
        XCTAssertEqual(month.unread, 0)
        XCTAssertEqual(month.usage.totals[.spend], 30)
        XCTAssertEqual(month.usage.byModel?.keys.sorted(), ["Claude Opus 5.5", "GPT-6.3 Astra"])
        XCTAssertEqual(month.usage.byModel?["Claude Opus 5.5"], UsageTotals(values: [.spend: 12.5, .tokens: 140]))
        XCTAssertEqual(history.summary(over: .lastDays(30)).usage.totals[.cacheReadTokens], 80)
    }

    func testABriefUsageOutageIsReadAgainBeforeItFails() async throws {
        let calls = TestSwitch(0)
        let http = Self.http { _ in
            calls.value += 1
            return calls.value < 3 ? .status(503) : Self.page(Self.item("2026-12-15", type: "llm", label: "GPT-6.3 Astra", billed: 2))
        }
        let days = try await CapyUsageClient(http: http, retryDelay: .zero).days(key: "capy_key", now: Self.now)
        XCTAssertEqual(UsageHistory(calendar: .utc, asOf: Self.now, days: days).summary(over: .today).usage.totals[.spend], 2)
        XCTAssertEqual(http.requests.count, 3)
    }

    func testRefusalsAndBrokenPagesNeverPublishPartialUsage() async {
        let cases: [(HTTPResponse, ProviderError)] = [
            (.status(401), .signInExpired(.capy)),
            (.status(403), .unavailable("Capy didn’t allow this key to read the organization’s usage. Use a key with access to the whole organization.")),
            (.status(503), .requestFailed(503)),
            (Self.page(Self.item("2026-12-14", type: "llm"), cursor: "1:loop"), .invalidResponse),
            (.json(#"{"items":[{"start":"2026-12-14T00:00:00.000Z"}],"cursor":null}"#), .invalidResponse)
        ]
        for (answer, expected) in cases {
            do {
                _ = try await CapyUsageClient(http: Self.http { _ in answer }, retryDelay: .zero).days(key: "capy_key", now: Self.now)
                XCTFail("expected \(expected)")
            } catch {
                XCTAssertEqual(error as? ProviderError, expected)
            }
        }
    }
}
