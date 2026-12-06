import XCTest
@testable import OpenUsage

/// Grok's credits config is proto-JSON, so a zero-valued field is omitted rather than written; the
/// mapper reads an absent percent or cap as 0 and a present but malformed one, a period that does
/// not move forward, or a body without the config as `ProviderError.invalidResponse`.
final class GrokUsageMapperTests: XCTestCase {
    func testGrokMapperMapsWeeklyPoolAndPayAsYouGoCap() throws {
        let response = HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(#"{"config":{"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","start":"2026-07-03T04:01:09Z","end":"2026-07-10T04:01:09Z"},"creditUsagePercent":37.5,"onDemandCap":{"val":2500}}}"#.utf8)
        )

        let mapped = try GrokUsageMapper.mapCreditsConfig(response)

        XCTAssertTrue(mapped.lines.contains { $0.label == "Weekly limit" })
        // The saved reading holds only the amount; the row adds the word "cap" in the app's language.
        XCTAssertEqual(mapped.lines.first { $0.label == "Pay-as-you-go cap" }, .badge(label: "Pay-as-you-go cap", text: "$25"))
    }

    func testA412OtherThanTheTeamPrincipalsRefusalIsARequestFailure() throws {
        let other = HTTPResponse(statusCode: 412, headers: [:], body: Data(#"{"error":"precondition failed"}"#.utf8))
        XCTAssertThrowsError(try GrokUsageMapper.mapCreditsConfig(other)) { error in
            XCTAssertEqual(error as? ProviderError, .requestFailed(412))
        }
    }

    func testAPayAsYouGoCapTooLargeForAnIntIsAnInvalidResponse() {
        let body = #"""
        {"config":{"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","start":"2026-06-30T21:36:52Z",
         "end":"2026-07-07T21:36:52Z"},"onDemandCap":{"val":1e300}}}
        """#
        XCTAssertThrowsError(try GrokUsageMapper.mapCreditsConfig(HTTPResponse(statusCode: 200, headers: [:], body: Data(body.utf8)))) { error in
            XCTAssertEqual(error as? ProviderError, .invalidResponse)
        }
    }

    func testAbsentZeroValuedFieldsDecodeAsZero() throws {
        guard case .progress(_, let used, _, _, _, _) = try GrokUsageMapper.mapCreditsConfig(Self.response(percent: nil)).lines.first
        else { return XCTFail("expected Weekly limit") }
        XCTAssertEqual(used, 0)
        XCTAssertEqual(try GrokUsageMapper.mapCreditsConfig(Self.response(onDemandCap: nil)).lines.map(\.label), ["Weekly limit"],
                       "a cap of 0 has no row")
    }

    func testRejectsNonNumericFields() {
        for response in [Self.response(percent: "high"), Self.response(onDemandCap: "lots")] {
            XCTAssertThrowsError(try GrokUsageMapper.mapCreditsConfig(response)) { error in
                XCTAssertEqual(error as? ProviderError, .invalidResponse)
            }
        }
    }

    func testRejectsPeriodThatDoesNotMoveForward() {
        let reversed = Self.response(start: "2026-07-07T21:36:52.140114+00:00", end: "2026-06-30T21:36:52.140114+00:00")
        XCTAssertThrowsError(try GrokUsageMapper.mapCreditsConfig(reversed)) { error in
            XCTAssertEqual(error as? ProviderError, .invalidResponse)
        }
    }

    func testRejectsMissingConfigFields() {
        for body in ["{}", #"{"config":{}}"#, #"{"config":{"currentPeriod":{}}}"#, "not json"] {
            let response = HTTPResponse(statusCode: 200, headers: [:], body: Data(body.utf8))
            XCTAssertThrowsError(try GrokUsageMapper.mapCreditsConfig(response), body) { error in
                XCTAssertEqual(error as? ProviderError, .invalidResponse)
            }
        }
    }

    private static func response(
        percent: Any? = 99.0,
        onDemandCap: Any? = 2500,
        start: String = "2026-06-30T21:36:52.140114+00:00",
        end: String = "2026-07-07T21:36:52.140114+00:00"
    ) -> HTTPResponse {
        var config: [String: Any] = ["currentPeriod": ["type": "USAGE_PERIOD_TYPE_WEEKLY", "start": start, "end": end]]
        if let percent { config["creditUsagePercent"] = percent }
        if let onDemandCap { config["onDemandCap"] = ["val": onDemandCap] }
        return HTTPResponse(statusCode: 200, headers: [:], body: try! JSONSerialization.data(withJSONObject: ["config": config]))
    }
}
