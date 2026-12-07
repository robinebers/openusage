import XCTest
@testable import OpenUsage

@MainActor
final class StalenessLabelTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testASnapshotIsLabelledStaleFromTwoRefreshIntervalsOld() {
        let cases: [(age: TimeInterval?, hint: String?, name: String)] = [
            (nil, nil, "no snapshot"),
            (0, nil, "fresh"),
            (RefreshSetting.interval, nil, "one interval old"),
            (RefreshSetting.stalenessThreshold - 1, nil, "a second short of the threshold"),
            (-3_600, nil, "a clock that moved back"),
            (RefreshSetting.stalenessThreshold, "Last updated 10m ago", "exactly at the threshold"),
            (3 * 24 * 60 * 60, "Last updated 3d ago", "very stale reads in days")
        ]
        for (age, hint, name) in cases {
            let store = WidgetDataStore.forTesting([], defaults: isolatedDefaults(), now: { self.now })
            store.snapshots["devin"] = age.map { snapshot(refreshedAt: now.addingTimeInterval(-$0)) }
            XCTAssertEqual(store.stalenessHint(for: "devin"), hint, name)
        }
    }

    func testFailingRefreshKeepsFossilButLabelsItStale() async {
        let provider = Provider(id: "devin", kind: .claude)
        let descriptor = WidgetDescriptor(
            provider: provider, key: "weekly", metricLabel: "Weekly quota",
            sample: WidgetData(title: "Weekly", kind: .percent, used: 0, limit: 100)
        )
        let runtime = StubRuntime(
            provider: provider,
            descriptors: [descriptor],
            failure: RefreshFailure("Not logged in", kind: .refused)
        )
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults(), now: { self.now })
        store.snapshots["devin"] = snapshot(refreshedAt: now.addingTimeInterval(-3 * 60 * 60))

        await store.refreshAll()

        XCTAssertEqual(runtime.refreshCount, 1)
        XCTAssertEqual(store.plan(for: "devin"), "Team 5x", "stale-while-revalidate keeps the last good snapshot")
        XCTAssertNotNil(store.errorMessage(for: "devin"), "the failed refresh still raises the warning")
        XCTAssertEqual(store.stalenessHint(for: "devin"), "Last updated 3h ago",
                       "the fossil is now visibly labelled as old")
    }

    private func snapshot(refreshedAt: Date) -> ProviderSnapshot {
        ProviderSnapshot(
            providerID: "devin", displayName: "Devin", plan: "Team 5x",
            lines: [.progress(label: "Weekly quota", used: 40, limit: 100, format: .percent)],
            refreshedAt: refreshedAt
        )
    }
}
