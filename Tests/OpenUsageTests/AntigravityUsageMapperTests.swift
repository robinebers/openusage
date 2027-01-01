import SwiftUI
import XCTest
@testable import OpenUsage

final class AntigravityUsageMapperTests: XCTestCase {
    private func response(_ buckets: String, status: String = "SUCCESS", name: String = "usage") -> Data {
        Data("""
        {"status":"\(status)","command":{"name":"\(name)","data":{"groups":[{"buckets":[\(buckets)]}]}}}
        """.utf8)
    }

    @MainActor
    func testCLIQuotasMatchSavedRowsInDashboardOrder() throws {
        let data = Data("""
        {"status":"SUCCESS","command":{"name":"usage","data":{"description":"Usage","groups":[
          {"name":"Claude and GPT models","buckets":[
            {"id":"3p-weekly","window":"weekly","remaining_fraction":0.25},
            {"id":"3p-5h","window":"5h","remaining_fraction":0.5,"reset_time":"2026-12-07T01:02:03.123Z"}
          ]},
          {"name":"Gemini Models","buckets":[
            {"id":"gemini-weekly","window":"weekly","remaining_fraction":0},
            {"id":"gemini-5h","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}
          ]},
          {"name":"Gemini 4 Argon","buckets":[
            {"id":"gemini-argon-wtu-weekly","window":"weekly","remaining_fraction":0.75}
          ]}
        ]}}}
        """.utf8)
        let usage = try AntigravityUsageMapper.map(data)
        let reset = try XCTUnwrap(OpenUsageISO8601.date(from: "2026-12-07T01:02:03.123Z"))
        XCTAssertNil(usage.plan)
        XCTAssertEqual(usage.lines, [
            .percent("Session", 0, periodMs: MetricPeriod.sessionMs),
            .percent("Weekly", 100, periodMs: MetricPeriod.weekMs),
            .percent("Argon Weekly", 25, periodMs: MetricPeriod.weekMs),
            .percent("Claude", 50, resetsAt: reset, periodMs: MetricPeriod.sessionMs),
            .percent("Claude Weekly", 75, periodMs: MetricPeriod.weekMs)
        ])
        let descriptors = Account(kind: .antigravity, label: "Work").provider.widgetDescriptors
        XCTAssertEqual(descriptors.map(\.key), ["geminiPro", "geminiWeekly", "argonWeekly", "claude", "claudeWeekly"])
        XCTAssertEqual(descriptors.compactMap(\.limitResource).map(\.key), [
            "geminiSession", "geminiWeekly", "argonWeekly", "nonGeminiSession", "nonGeminiWeekly"
        ])
        XCTAssertEqual(descriptors.map(\.metricLabel), usage.lines.map(\.label))
        XCTAssertEqual(descriptors.map(\.sample.startsOnFirstUse), [true, false, false, true, false])
    }

    @MainActor
    func testWeeklyWindowIsReadableInTheDashboardColumn() throws {
        let descriptors = Account(kind: .antigravity, label: "Work").provider.widgetDescriptors
        let metric = try XCTUnwrap(descriptors.first { $0.key == "claudeWeekly" })
        let row = DashboardMetricRow(model: metric.sample.dashboardRow(now: Date()))
            .frame(width: PanelMetrics.width).padding().background(.white).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: row)
        renderer.scale = 4
        let text = try recognizedLines(in: XCTUnwrap(renderer.cgImage)).joined(separator: " ")
        XCTAssertTrue(text.contains("Weekly"), text)
    }

    func testSmallOverflowAfterResetPreservesOtherQuotasAndResetTime() throws {
        let reset = try XCTUnwrap(OpenUsageISO8601.date(from: "2027-01-02T23:10:25Z"))
        for fraction in ["1.0008984", "1.001"] {
            let data = response("""
            {"id":"gemini-weekly","window":"weekly","remaining_fraction":\(fraction),"reset_time":"2027-01-02T23:10:25Z"},
            {"id":"gemini-5h","window":"5h","remaining_fraction":0.75}
            """)
            XCTAssertEqual(try AntigravityUsageMapper.map(data).lines, [
                .percent("Session", 25, periodMs: MetricPeriod.sessionMs),
                .percent("Weekly", 0, resetsAt: reset, periodMs: MetricPeriod.weekMs)
            ])
        }
    }

    func testIgnoresUnknownAndDisabledPayloadsButValidatesEnabledOnes() throws {
        let valid = #"{"id":"gemini-5h","window":"5h","remaining_fraction":1,"reset_time":"2028-02-29T03:02:03.123456+02:00"}"#
        let reset = try XCTUnwrap(OpenUsageISO8601.date(from: "2028-02-29T01:02:03.123Z"))
        for extra in [
            #"{"id":"future","window":{},"disabled":"unknown"}"#,
            #"{"id":"3p-weekly","disabled":true,"remaining_fraction":"unavailable"}"#
        ] {
            XCTAssertEqual(try AntigravityUsageMapper.map(response("\(valid),\(extra)")).lines, [
                .percent("Session", 0, resetsAt: reset, periodMs: MetricPeriod.sessionMs)
            ])
        }
        for date in ["2026-02-31T10:30:00Z", "2026-12-06T10:30:00Zgarbage", "2026-12-06T24:15:00Z"] {
            let invalid = #"{"id":"3p-5h","window":"5h","remaining_fraction":0,"reset_time":"\#(date)"}"#
            XCTAssertThrowsError(try AntigravityUsageMapper.map(response("\(valid),\(invalid)")), date)
        }
    }

    func testRejectsFailuresMalformedQuotasAndUnknownOnlyOutput() {
        let valid = #"{"id":"gemini-5h","window":"5h","remaining_fraction":0.5}"#
        let invalid = [
            Data("not JSON".utf8), response(valid, status: "ERROR"), response(valid, name: "other"),
            response(""), response(#"{"id":"future","window":"weekly","remaining_fraction":1}"#),
            response("\(valid),\(valid)"),
            response(#"{"id":"3p-5h","window":"weekly","remaining_fraction":1}"#),
            response(#"{"id":"3p-5h","window":"5h","remaining_fraction":true}"#),
            response(#"{"id":"gemini-weekly","window":"weekly","remaining_fraction":1.001001}"#),
            response(#"{"id":"3p-5h","window":"5h","remaining_fraction":1.01}"#),
            response(#"{"id":"3p-5h","window":"5h","remaining_fraction":-0.1}"#),
            response(#"{"id":"3p-5h","window":"5h","remaining_fraction":0,"reset_time":"bad"}"#)
        ]
        for data in invalid {
            XCTAssertThrowsError(try AntigravityUsageMapper.map(data)) { error in
                XCTAssertEqual(error as? ProviderError, .invalidResponse)
            }
        }
    }
}
