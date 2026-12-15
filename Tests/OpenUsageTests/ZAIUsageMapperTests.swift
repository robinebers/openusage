import XCTest
@testable import OpenUsage

final class ZAIUsageMapperTests: XCTestCase {
    private let liveQuota = #"""
    {"code":200,"msg":"Operation successful","data":{"limits":[
      {"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":17,"nextResetTime":1782724971179},
      {"type":"TOKENS_LIMIT","unit":6,"number":1,"percentage":3,"nextResetTime":1783305486997},
      {"type":"TIME_LIMIT","unit":5,"number":1,"usage":1000,"currentValue":0,"remaining":1000,"percentage":0,"nextResetTime":1785292686976,"usageDetails":[{"modelCode":"search-prime","usage":0},{"modelCode":"web-reader","usage":0},{"modelCode":"zread","usage":0}]}
    ],"level":"pro"},"success":true}
    """#

    // Captured from a GLM Coding Lite plan on 2026-08-13. Z.ai renamed the percentage quota type
    // from TOKENS_LIMIT to CREDIT_LIMIT and no longer includes reset time for the active 5-hour window.
    private let liveCreditQuota = #"""
    {"code":200,"msg":"Operation successful","data":{"limits":[
      {"type":"CREDIT_LIMIT","unit":3,"number":5,"usage":2000,"currentValue":0,"remaining":2000,"percentage":0},
      {"type":"CREDIT_LIMIT","unit":6,"number":1,"usage":10000,"currentValue":9855,"remaining":145,"percentage":98,"nextResetTime":1786685679998}
    ],"level":"lite"},"success":true}
    """#

    private let liveSubscription = #"""
    {"code":200,"msg":"Operation successful","data":[{"productName":"GLM Coding Pro","status":"VALID","nextRenewTime":"2026-07-29","billingCycle":"monthly","inCurrentPeriod":true}],"success":true}
    """#

    func testMapsLiveResponseToSessionWeeklyAndWebSearches() throws {
        let mapped = try ZAIUsageMapper.map(
            quotaBody: Data(liveQuota.utf8),
            subscriptionBody: Data(liveSubscription.utf8)
        )

        XCTAssertEqual(mapped.plan, "GLM Coding Pro")

        let session = try XCTUnwrap(progress(mapped.lines, "Session"))
        XCTAssertEqual(session.used, 17, accuracy: 0.001)
        XCTAssertEqual(session.periodDurationMs, 5 * 60 * 60 * 1000)

        let weekly = try XCTUnwrap(progress(mapped.lines, "Weekly"))
        XCTAssertEqual(weekly.used, 3, accuracy: 0.001)
        XCTAssertEqual(weekly.periodDurationMs, 7 * 24 * 60 * 60 * 1000)

        let web = try XCTUnwrap(progress(mapped.lines, "Web Searches"))
        XCTAssertEqual(web.used, 0, accuracy: 0.001)
        XCTAssertEqual(web.limit, 1000, accuracy: 0.001)
    }

    func testMapsCurrentCreditLimitResponseToSessionAndWeekly() throws {
        let mapped = try ZAIUsageMapper.map(quotaBody: Data(liveCreditQuota.utf8), subscriptionBody: nil)

        let session = try XCTUnwrap(progress(mapped.lines, "Session"))
        XCTAssertEqual(session.used, 0, accuracy: 0.001)
        XCTAssertEqual(session.periodDurationMs, 5 * 60 * 60 * 1000)

        let weekly = try XCTUnwrap(progress(mapped.lines, "Weekly"))
        XCTAssertEqual(weekly.used, 98, accuracy: 0.001)
        XCTAssertEqual(weekly.periodDurationMs, 7 * 24 * 60 * 60 * 1000)
    }

    func testTeamUsesCreditBalancesEvenWithoutAPercentageOrResetTime() throws {
        let body = Data(#"""
        {"success":true,"data":{"limits":[
          {"type":"CREDIT_LIMIT","unit":6,"number":1,"usage":66000,"remaining":52800,"nextResetTime":1794100000000},
          {"type":"CREDIT_LIMIT","unit":3,"number":5,"usage":15000,"remaining":11250,"percentage":99},
          {"type":"TIME_LIMIT","unit":5,"number":1}
        ]}}
        """#.utf8)

        let lines = try ZAIUsageMapper.mapTeam(quotaBody: body).lines

        XCTAssertEqual(lines.map(\.label), ["Session", "Weekly"])
        XCTAssertEqual(try XCTUnwrap(progress(lines, "Session")).used, 25, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(progress(lines, "Weekly")).used, 20, accuracy: 0.001)
        guard case .progress(_, _, _, _, let sessionReset, _) = lines.first,
              case .progress(_, _, _, _, let weeklyReset, _) = lines.last else {
            return XCTFail("Expected progress meters")
        }

        XCTAssertNil(sessionReset)
        XCTAssertEqual(weeklyReset, Date(timeIntervalSince1970: 1794100000))
    }

    func testTeamKeepsAValidWindowButDoesNotGuessAnInvalidBalance() throws {
        let body = Data(#"""
        {"success":true,"data":{"limits":[
          {"type":"CREDIT_LIMIT","unit":3,"number":5,"usage":15000,"remaining":15001,"percentage":0},
          {"type":"CREDIT_LIMIT","unit":6,"number":1,"usage":66000,"remaining":0}
        ]}}
        """#.utf8)

        let lines = try ZAIUsageMapper.mapTeam(quotaBody: body).lines

        XCTAssertEqual(lines.map(\.label), ["Weekly"])
        XCTAssertEqual(try XCTUnwrap(progress(lines, "Weekly")).used, 100, accuracy: 0.001)
    }

    func testTeamWithoutAccessibleQuotaDoesNotAskForAPersonalSubscription() {
        for body in [
            #"{"data":{"limits":[]}}"#,
            #"{"success":true,"data":{}}"#,
            #"{"success":false,"code":500,"msg":"current user has no coding plan"}"#,
            #"{"success":false,"code":403,"msg":"forbidden"}"#
        ] {
            XCTAssertThrowsError(try ZAIUsageMapper.mapTeam(quotaBody: Data(body.utf8)), body) { error in
                XCTAssertEqual(
                    error as? ProviderError,
                    .unavailable("No Z.ai Team quota is available. Check the Team Plan key, Organization ID, and Project ID.")
                )
            }
        }
    }

    func testMissingRequiredValuesNeverBecomeZeroUsage() {
        let malformedLimits = [
            #"{"data":{"limits":[{"type":"TOKENS_LIMIT","unit":3,"number":5}]}}"#,
            #"{"data":{"limits":[{"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":true}]}}"#,
            #"{"data":{"limits":[{"type":"TIME_LIMIT","usage":1000}]}}"#,
            #"{"data":{"limits":[{"type":"TIME_LIMIT","currentValue":10}]}}"#,
            #"{"data":{"limits":[{"type":"TIME_LIMIT","currentValue":-1,"usage":1000}]}}"#
        ]

        for body in malformedLimits {
            XCTAssertThrowsError(try ZAIUsageMapper.mapQuota(Data(body.utf8)), body) { error in
                XCTAssertEqual(error as? ProviderError, .invalidResponse, body)
            }
        }
    }

    func testMalformedEnvelopeIsRejectedButExplicitEmptyLimitsRemainValid() throws {
        for body in ["not-json", #"{"data":[]}"#, #"{"data":{}}"#, #"{"data":{"limits":{}}}"#] {
            XCTAssertThrowsError(try ZAIUsageMapper.mapQuota(Data(body.utf8)), body) { error in
                XCTAssertEqual(error as? ProviderError, .invalidResponse, body)
            }
        }

        let lines = try ZAIUsageMapper.mapQuota(Data(#"{"data":{"limits":[]}}"#.utf8))
        XCTAssertTrue(lines.isEmpty)
    }

    func testAKeyWithNoCodingPlanSaysSoAndAnyOtherFailedBodyStaysInvalid() {
        let noPlan = Data(#"{"code":500,"msg":"当前用户不存在coding plan","success":false}"#.utf8)
        XCTAssertThrowsError(try ZAIUsageMapper.mapQuota(noPlan)) { error in
            XCTAssertEqual(error as? ProviderError, .unavailable("No active GLM Coding Plan. Subscribe at z.ai/subscribe to see usage."))
        }

        let other = Data(#"{"code":500,"msg":"internal error","success":false}"#.utf8)
        XCTAssertThrowsError(try ZAIUsageMapper.mapQuota(other)) { error in
            XCTAssertEqual(error as? ProviderError, .invalidResponse)
        }
    }

    func testAKeyZaiRefusesInsideAnOKResponseIsRejected() {
        let refused = Data(#"{"code":401,"msg":"token expired or incorrect","success":false}"#.utf8)
        XCTAssertThrowsError(try ZAIUsageMapper.mapQuota(refused)) { error in
            XCTAssertEqual(error as? ProviderError, .signInExpired(.zai))
        }
    }

    func testUnknownLimitsShowNothingAndDoNotHideKnownMeters() throws {
        let unknown = #"{"type":"FUTURE_LIMIT"},{"type":"TOKENS_LIMIT","unit":99,"number":1,"percentage":70}"#
        XCTAssertTrue(try ZAIUsageMapper.mapQuota(Data(#"{"data":{"limits":[\#(unknown)]}}"#.utf8)).isEmpty)

        let known = #"{"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":25}"#
        let lines = try ZAIUsageMapper.mapQuota(Data(#"{"data":{"limits":[\#(unknown),\#(known)]}}"#.utf8))

        XCTAssertNotNil(lines.first { $0.label == "Session" })
        XCTAssertNil(lines.first { $0.label == "Weekly" })
    }

    private func progress(_ lines: [MetricLine], _ label: String) -> (used: Double, limit: Double, periodDurationMs: Int?)? {
        guard case .progress(_, let used, let limit, _, _, let period) = lines.first(where: { $0.label == label }) else {
            return nil
        }
        return (used, limit, period)
    }
}
