import XCTest
@testable import OpenUsage

@MainActor
final class WidgetMeterStyleTests: XCTestCase {
    func testMeterStyleFlipsEveryBoundedFormat() async {
        let cases: [(name: String, format: ProgressFormat, used: Double, limit: Double, remaining: String, consumed: String)] = [
            ("percent", .percent, 80, 100, "20%", "80%"),
            ("dollars", .dollars, 80, 100, "$20", "$80"),
            ("count", .count(suffix: "credits"), 320, 1_000, "680", "320")
        ]

        for item in cases {
            let (store, descriptor) = await makeStore(format: item.format, used: item.used, limit: item.limit)

            let remaining = store.data(for: descriptor)
            XCTAssertEqual(remaining.valueText, item.remaining, item.name)
            XCTAssertEqual(barValue(remaining.dashboardRow()), item.remaining, item.name)
            XCTAssertEqual(remaining.fraction, 1 - item.used / item.limit, accuracy: 0.0001, item.name)

            store.meterStyle = .used
            let used = store.data(for: descriptor)
            XCTAssertEqual(used.valueText, item.consumed, item.name)
            XCTAssertEqual(barValue(used.dashboardRow()), item.consumed, item.name)
            XCTAssertEqual(used.fraction, item.used / item.limit, accuracy: 0.0001, item.name)
        }
    }

    func testOutOfRangePercentSamplesClampAcrossEveryRenderingPath() async {
        for (suite, raw, clamped) in [("negative", -5.0, 0.0), ("over", 130.0, 100.0)] {
            let (store, descriptor) = await makeStore(format: .percent, used: raw, limit: 100)
            let usedText = "\(Int(clamped))%"
            let remainingText = "\(100 - Int(clamped))%"

            for (mode, value) in [
                (WidgetDisplayMode.remaining, remainingText),
                (.used, usedText)
            ] {
                store.meterStyle = mode
                let data = store.data(for: descriptor)
                XCTAssertEqual(data.used, clamped, suite)
                XCTAssertEqual(data.valueText, value, suite)
                XCTAssertEqual(data.dashboardRow().mark, .bar(fill: mode == .remaining ? 1 - clamped / 100 : clamped / 100, severity: clamped == 100 ? .critical : .normal, value: value, reset: nil, isUsedUp: clamped == 100), suite)
                XCTAssertEqual(data.menuBarValue, value, suite)
            }
        }
    }

    func testMeterStylePersistsAcrossStoreInstances() {
        let defaults = isolatedDefaults()

        let store = WidgetDataStore.forTesting([], defaults: defaults)
        XCTAssertEqual(store.meterStyle, .remaining)

        store.meterStyle = .used

        let reloaded = WidgetDataStore.forTesting([], defaults: defaults)
        XCTAssertEqual(reloaded.meterStyle, .used)
    }

    private func barValue(_ row: DashboardRowModel) -> String? {
        guard case .bar(_, _, let value, _, _) = row.mark else { return nil }
        return value
    }

    private func makeStore(format: ProgressFormat, used: Double, limit: Double) async -> (WidgetDataStore, WidgetDescriptor) {
        let provider = Provider(id: "test", kind: .codex)
        let descriptor = WidgetDescriptor(
            provider: provider, key: "metric", metricLabel: "Metric",
            sample: WidgetData(title: "Metric", kind: format.metricKind, used: used, limit: limit)
        )
        let store = await refreshedStore(provider, [descriptor], lines: [.progress(label: "Metric", used: used, limit: limit, format: format)])
        return (store, descriptor)
    }
}
