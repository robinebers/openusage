import XCTest
@testable import OpenUsage

final class ProviderSnapshotCacheTests: XCTestCase {
    func testASnapshotSavedUnderTheV12KeyLoadsFromItsWireShape() throws {
        let defaults = isolatedDefaults()
        let saved = #"""
        {"snapshots":{"codex@abc":{"providerID":"codex@abc","displayName":"ChatGPT","refreshedAt":"2026-10-31T08:00:00Z",
        "lines":[{"values":{"label":"Yesterday","values":[{"number":4200,"kind":"count","label":"tokens"}],"expiriesAt":[]}}]}}}
        """#
        defaults.set(Data(saved.utf8), forKey: "openusage.providerSnapshots.v12")

        let snapshot = try XCTUnwrap(ProviderSnapshotCache(userDefaults: defaults).load()["codex@abc"])
        XCTAssertEqual(snapshot.line(label: "Yesterday"), .values(label: "Yesterday", values: [MetricValue(number: 4200, kind: .count, label: "tokens")]))
        XCTAssertNil(snapshot.usageBreakdowns)
    }
}
