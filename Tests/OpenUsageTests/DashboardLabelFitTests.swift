import AppKit
import SwiftUI
import XCTest
@testable import OpenUsage

@MainActor
final class DashboardLabelFitTests: QuietWindowTestCase {
    func testCommonReadingsKeepTheCompactColumns() throws {
        func width(_ text: Text) -> CGFloat { NSHostingView(rootView: text.fixedSize()).fittingSize.width }
        let columns = DashboardColumns()
        XCTAssertLessThanOrEqual(width(Text("Free Requests").font(DashboardMetricRow.font)), DashboardGrid.labelWidth)
        XCTAssertLessThanOrEqual(width(Text("100%").font(DashboardMetricRow.font).monospacedDigit()), columns.value)
        XCTAssertLessThanOrEqual(width(Text("23h 59m").font(DashboardMetricRow.resetFont).monospacedDigit()), columns.reset)
        try assertBarWidth(94, columns: columns)
    }

    func testEnglishClockResetsStayWithinEightyPoints() {
        let english = Locale(identifier: "en_US")
        let mornings: [Date] = (0..<7).map { Date(timeIntervalSince1970: 1_794_394_680 + Double($0) * 86_400) } // Wed 2026-11-11 10:58 UTC
        for date in mornings + mornings.map({ $0.addingTimeInterval(12 * 3600) }) {
            for label in [TimeFormatSetting.twelveHour.weekdayTime(date, base: english, timeZone: .gmt), TimeFormatSetting.twentyFourHour.weekdayTime(date, base: english, timeZone: .gmt)] {
                let text = Text(label).font(DashboardMetricRow.resetFont).monospacedDigit().fixedSize()
                XCTAssertLessThanOrEqual(NSHostingView(rootView: text).fittingSize.width, 80, label)
            }
        }
    }

    func testColumnsGrowIndependentlyAndShrinkWhenWideReadingsLeave() async throws {
        let readings = Readings()
        _ = show(WideReadings(readings: readings).frame(width: rowWidth))
        try await waitUntil { readings.columns.value > 36 && readings.columns.reset > 48 }
        let wide = readings.columns
        let amount = Text("$999.99").font(DashboardMetricRow.font).monospacedDigit().fixedSize()
        let clock = Text("Wed 10:58 PM").font(DashboardMetricRow.resetFont).monospacedDigit().fixedSize()
        XCTAssertGreaterThanOrEqual(wide.value, NSHostingView(rootView: amount).fittingSize.width)
        XCTAssertGreaterThanOrEqual(wide.reset, NSHostingView(rootView: clock).fittingSize.width)
        try assertBarWidth(rowWidth - DashboardGrid.labelWidth - 3 * DashboardGrid.columnGap - wide.value - wide.reset, columns: wide)

        readings.amount = "72%"
        try await waitUntil { readings.columns == DashboardColumns(reset: wide.reset) }
        readings.reset = "11mo 29d"
        try await waitUntil { readings.columns.reset > 48 && readings.columns.reset < wide.reset }
        readings.reset = "4d"
        try await waitUntil { readings.columns == DashboardColumns() }
    }

    private var rowWidth: CGFloat { PanelMetrics.width - 2 * PanelMetrics.margin - 2 * DashboardGrid.cardPadding }

    private func assertBarWidth(_ expected: CGFloat, columns: DashboardColumns) throws {
        let row = metric("3%", reset: nil)
            .environment(\.dashboardColumns, columns)
            .environment(\.drawsLevelsAsShapes, true)
            .padding(.leading, 12)
        let map = try InkMap(rendering: row, width: rowWidth + 12, scale: 2)
        let start = 12 + DashboardGrid.labelWidth + DashboardGrid.columnGap
        let end = start + expected
        XCTAssertGreaterThan(map.count(x: (end - 2)..<end, y: 9..<13), 0)
        XCTAssertEqual(map.count(x: (end + 1)..<(end + 7), y: 9..<13), 0)
    }

    func testLongAccountNameLeavesThePlanReadable() throws {
        let width = PanelMetrics.width - 2 * PanelMetrics.margin - 2 * DashboardGrid.cardPadding
        let plan = "SuperGrok Heavy"
        let planTextWidth = NSHostingView(rootView: Text(plan).font(DashboardGrid.planFont).fixedSize()).fittingSize.width
        func planInk(beside label: String) throws -> Int {
            let provider = Provider(id: "grok", kind: .grok, accountLabel: label)
            let caption = DashboardAccountCaption(account: DashboardAccount(provider: provider, lines: []), plan: plan)
                .environment(AccountRenameStore?.none)
                .padding(.leading, 8) // Keep InkMap's reference column outside the text.
            let map = try InkMap(rendering: caption, width: width + 8, scale: 2)
            let right = width + 8 - DashboardGrid.planPadding
            return map.count(x: (right - ceil(planTextWidth))..<right, y: 0..<CGFloat(map.height) / map.scale)
        }

        let fullPlan = try planInk(beside: "Work")
        XCTAssertGreaterThan(fullPlan, 0)
        XCTAssertEqual(try planInk(beside: "a-very-long-account-name-that-cannot-fit@example.com"), fullPlan)
    }
}

@MainActor
private func metric(_ value: String, reset: String?) -> DashboardMetricRow {
    DashboardMetricRow(model: DashboardRowModel(
        label: "Weekly", mark: .bar(fill: 1, severity: .normal, value: value, reset: reset)
    ))
}

@MainActor @Observable
private final class Readings {
    var columns = DashboardColumns()
    var amount = "$999.99"
    var reset = "Wed 10:58 PM"
}

private struct WideReadings: View {
    let readings: Readings

    var body: some View {
        VStack(spacing: 0) {
            metric("3%", reset: nil)
            metric(readings.amount, reset: "4d")
            metric("9%", reset: readings.reset)
        }
        .environment(\.dashboardColumns, readings.columns)
        .onPreferenceChange(DashboardColumns.self) { readings.columns = $0 }
    }
}
