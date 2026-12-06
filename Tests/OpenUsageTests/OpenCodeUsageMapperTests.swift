import XCTest
@testable import OpenUsage

final class OpenCodeUsageMapperTests: XCTestCase {
    private let capturedAt = Date(timeIntervalSince1970: 1_800_000_000)
    private let sessionPeriod = TimeInterval(MetricPeriod.sessionMs) / 1000

    /// A usage response with the three windows, each a percent and the reset OpenCode reports for it.
    private func usage(
        rolling: (percent: Double, resetsAt: Date),
        weekly: (percent: Double, resetsAt: Date)? = nil,
        monthly: (percent: Double, resetsAt: Date)? = nil,
        headers: [String: String] = [:]
    ) throws -> HTTPResponse {
        let windows = [
            "rolling": rolling,
            "weekly": weekly ?? (1, capturedAt.addingTimeInterval(3 * 86_400)),
            "monthly": monthly ?? (0, capturedAt.addingTimeInterval(20 * 86_400))
        ].mapValues { ["percent": $0.percent, "resetsAt": OpenUsageISO8601.string(from: $0.resetsAt)] as [String: Any] }
        return try response(["usage": windows], headers: headers)
    }

    private func response(_ body: [String: Any], headers: [String: String] = [:]) throws -> HTTPResponse {
        HTTPResponse(statusCode: 200, headers: headers, body: try JSONSerialization.data(withJSONObject: body))
    }

    private func date(_ text: String) throws -> Date {
        try XCTUnwrap(OpenUsageISO8601.date(from: text))
    }

    func testThePlanTakesTheNameOpenCodeGivesTheProduct() throws {
        for (product, plan) in [("go", "Go"), ("go-plus", "Go Plus"), ("go-teams", "Go Teams")] {
            XCTAssertEqual(try OpenCodeUsageMapper.plan(goStatus: Data(#"{"product":"\#(product)"}"#.utf8)), plan)
        }
        XCTAssertThrowsError(try OpenCodeUsageMapper.plan(goStatus: Data(#"{"product":null}"#.utf8)))
    }

    func testMeterLinesMatchDashboardPercentsAndResets() throws {
        let lines = try OpenCodeUsageMapper.meterLines(response(["usage": [
            "rolling": ["status": "ok", "percent": 12, "resetsAt": "2026-07-12T13:30:00.662Z"],
            "weekly": ["status": "ok", "percent": 8, "resetsAt": "2026-07-13T00:00:00.662Z"],
            "monthly": ["status": "rate-limited", "percent": 100, "resetsAt": "2026-08-04T11:18:32.662Z"]
        ]]))

        XCTAssertEqual(lines, [
            .percent("Session", 12, resetsAt: try date("2026-07-12T13:30:00.662Z"), periodMs: MetricPeriod.sessionMs),
            .percent("Weekly", 8, resetsAt: try date("2026-07-13T00:00:00.662Z"), periodMs: MetricPeriod.weekMs),
            .percent("Monthly", 100, resetsAt: try date("2026-08-04T11:18:32.662Z"), periodMs: MetricPeriod.monthMs)
        ])
    }

    /// An untouched rolling window has nothing to roll off, so the API answers `resetsAt = now + 5h`
    /// and slides it forward every request. That placeholder is dropped at capture time so the Session
    /// row reads "Not started" off the missing reset rather than counting down to a moving target.
    func testUntouchedRollingWindowDropsPlaceholderReset() throws {
        let placeholder = capturedAt.addingTimeInterval(sessionPeriod + 0.8) // live endpoint overshoots slightly
        let lines = try OpenCodeUsageMapper.meterLines(usage(rolling: (0, placeholder)), capturedAt: capturedAt)

        XCTAssertEqual(lines[0], .percent("Session", 0, periodMs: MetricPeriod.sessionMs))
    }

    func testSubOnePercentRollingWindowKeepsAnchoredReset() throws {
        for age in [30.0, 60.0] {
            let anchored = capturedAt.addingTimeInterval(sessionPeriod - age)
            let lines = try OpenCodeUsageMapper.meterLines(usage(rolling: (0, anchored)), capturedAt: capturedAt)

            XCTAssertEqual(lines[0], .percent("Session", 0, resetsAt: anchored, periodMs: MetricPeriod.sessionMs),
                           "active session aged \(age)s lost its reset")
        }
    }

    func testPlaceholderComparisonIsBoundedOnBothSides() throws {
        func mappedReset(offsetFromFullPeriod offset: TimeInterval) throws -> Date? {
            let reset = capturedAt.addingTimeInterval(sessionPeriod + offset)
            let lines = try OpenCodeUsageMapper.meterLines(usage(rolling: (0, reset), weekly: (0, capturedAt.addingTimeInterval(3 * 86_400))),
                                                           capturedAt: capturedAt)
            guard case let .progress(_, _, _, _, resetsAt, _) = lines[0] else {
                XCTFail("session is not a progress line")
                return nil
            }
            return resetsAt
        }

        XCTAssertNil(try mappedReset(offsetFromFullPeriod: -OpenCodeUsageMapper.placeholderResetTolerance))
        XCTAssertNil(try mappedReset(offsetFromFullPeriod: OpenCodeUsageMapper.placeholderResetTolerance))
        XCTAssertNotNil(try mappedReset(offsetFromFullPeriod: -OpenCodeUsageMapper.placeholderResetTolerance - 0.5))
        XCTAssertNotNil(try mappedReset(offsetFromFullPeriod: OpenCodeUsageMapper.placeholderResetTolerance + 0.5))
        XCTAssertNotNil(try mappedReset(offsetFromFullPeriod: 5 * 60), "an implausibly distant reset is not a placeholder")
    }

    /// The placeholder is measured from the response's `Date` header, whatever the local clock says, and
    /// from the local clock when the header is missing or malformed.
    func testThePlaceholderIsMeasuredFromTheHTTPDateElseFromTheLocalClock() throws {
        let serverDate = try date("2027-01-15T08:00:00.000Z")
        let cases: [(headers: [String: String], clock: Date)] = [
            (["date": "Fri, 15 Jan 2027 08:00:00 GMT"], serverDate.addingTimeInterval(2 * 60)),
            ([:], serverDate),
            (["date": "not-an-http-date"], serverDate)
        ]
        for (headers, clock) in cases {
            let response = try usage(
                rolling: (0, serverDate.addingTimeInterval(sessionPeriod + 0.5)),
                weekly: (0, try date("2027-01-18T00:00:00.000Z")),
                monthly: (0, try date("2027-02-10T08:00:00.000Z")),
                headers: headers
            )
            let lines = try OpenCodeUsageMapper.meterLines(response, capturedAt: clock)

            XCTAssertEqual(lines[0], .percent("Session", 0, periodMs: MetricPeriod.sessionMs), "\(headers)")
        }
    }

    func testFullPeriodWeeklyAndMonthlyResetsSurviveAtZeroUsage() throws {
        let weeklyReset = capturedAt.addingTimeInterval(7 * 86_400)
        let monthlyReset = capturedAt.addingTimeInterval(30 * 86_400)
        let lines = try OpenCodeUsageMapper.meterLines(
            usage(rolling: (0, capturedAt.addingTimeInterval(2 * 3600)), weekly: (0, weeklyReset), monthly: (0, monthlyReset)),
            capturedAt: capturedAt
        )

        XCTAssertEqual(lines[1], .percent("Weekly", 0, resetsAt: weeklyReset, periodMs: MetricPeriod.weekMs))
        XCTAssertEqual(lines[2], .percent("Monthly", 0, resetsAt: monthlyReset, periodMs: MetricPeriod.monthMs))
    }

    func testMissingOrMalformedResetIsInvalid() throws {
        let missingWeekly: [String: Any] = [
            "rolling": ["percent": 0, "resetsAt": "2027-01-15T13:00:00.000Z"],
            "weekly": ["percent": 0],
            "monthly": ["percent": 0, "resetsAt": "2027-02-10T08:00:00.000Z"]
        ]
        let malformedRolling: [String: Any] = [
            "rolling": ["percent": 0, "resetsAt": "not-a-date"],
            "weekly": ["percent": 0, "resetsAt": "2027-01-18T00:00:00.000Z"],
            "monthly": ["percent": 0, "resetsAt": "2027-02-10T08:00:00.000Z"]
        ]
        for windows in [missingWeekly, malformedRolling] {
            XCTAssertThrowsError(try OpenCodeUsageMapper.meterLines(response(["usage": windows]))) { error in
                XCTAssertEqual(error as? ProviderError, .invalidResponse)
            }
        }
    }

    func testPercentIsClamped() throws {
        let reset = capturedAt.addingTimeInterval(3600)
        let lines = try OpenCodeUsageMapper.meterLines(
            usage(rolling: (150, reset), weekly: (-4, reset), monthly: (35, reset)), capturedAt: capturedAt
        )

        XCTAssertEqual(lines, [
            .percent("Session", 100, resetsAt: reset, periodMs: MetricPeriod.sessionMs),
            .percent("Weekly", 0, resetsAt: reset, periodMs: MetricPeriod.weekMs),
            .percent("Monthly", 35, resetsAt: reset, periodMs: MetricPeriod.monthMs)
        ])
    }

    func testMissingUsageOrWindowIsInvalid() throws {
        for body: [String: Any] in [[:], ["usage": ["weekly": ["percent": 1]]]] {
            XCTAssertThrowsError(try OpenCodeUsageMapper.meterLines(response(body))) { error in
                XCTAssertEqual(error as? ProviderError, .invalidResponse)
            }
        }
    }

    func testErrorTypeFromDocumentedErrorBody() {
        func errorType(_ body: String, status: Int) -> String? {
            OpenCodeUsageMapper.errorType(in: .json(body, status: status))
        }
        XCTAssertEqual(
            errorType(#"{"type":"error","error":{"type":"EntitlementError","message":"OpenCode Go subscription required."}}"#, status: 403),
            "EntitlementError"
        )
        XCTAssertEqual(errorType(#"{"type":"error","error":{"type":"AuthError","message":"Unauthorized"}}"#, status: 401), "AuthError")
        XCTAssertNil(errorType("<html>", status: 403))
    }
}
