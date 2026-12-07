import XCTest
@testable import OpenUsage

@MainActor
final class LayoutPersistenceTests: XCTestCase {
    func testALayoutWithStarsAndHiddenMetricsKeepsItsHiddenMetrics() throws {
        let defaults = isolatedDefaults()
        let saved: [String: Any] = [
            "hiddenMetricIDs": ["claude.weekly", "claude.extra"],
            "pinnedMetricIDs": ["claude.session", "codex.session"],
            "providerOrder": ["codex", "claude", "cursor"],
            "metricOrderByProvider": ["claude": ["claude.today", "claude.session"]],
            "seededProviderIDs": ["claude", "codex", "cursor"],
        ]
        defaults.set(try JSONSerialization.data(withJSONObject: saved), forKey: LayoutPersistence.previousKey)

        let store = LayoutStore(registry: .mock, defaults: defaults)

        XCTAssertEqual(store.orderedProviders().map(\.id), ["codex", "claude", "cursor"], "the provider order survives")
        XCTAssertEqual(store.orderedSupportedMetrics(for: "claude").prefix(2).map(\.id), ["claude.today", "claude.session"], "the metric order survives")
        XCTAssertEqual(Set(MockData.descriptors.map(\.id)).subtracting(store.visibleDescriptors.map(\.id)), ["claude.weekly", "claude.extra"],
                       "a metric saved as hidden stays hidden")
        XCTAssertTrue(store.menuBarPriorityOnly, "a layout that predates Priority pins has no pins")
        XCTAssertTrue(store.state.menuBarSelections.isEmpty, "old menu bar stars are not Priority pins")
        XCTAssertEqual(store.state.menuBarAllLimitsByDefault, ["claude", "codex", "cursor"])
    }

    func testALayoutSavedWithoutHiddenMetricsStillLoads() throws {
        let defaults = isolatedDefaults()
        let saved: [String: Any] = [
            "providerOrder": ["codex", "claude", "cursor"],
            "metricOrderByProvider": ["claude": ["claude.today", "claude.session"]],
            "seededProviderIDs": ["claude", "codex", "cursor"],
        ]
        defaults.set(try JSONSerialization.data(withJSONObject: saved), forKey: LayoutPersistence.previousKey)

        let store = LayoutStore(registry: .mock, defaults: defaults)

        XCTAssertEqual(store.orderedProviders().map(\.id), ["codex", "claude", "cursor"])
        XCTAssertEqual(store.orderedSupportedMetrics(for: "claude").prefix(2).map(\.id), ["claude.today", "claude.session"])
        XCTAssertEqual(Set(store.visibleDescriptors.map(\.id)), Set(MockData.descriptors.map(\.id)))
    }

    /// Cursor is now Grok Build (#1757). A Cursor account and its layout, as 0.8.1 saved them, load with every
    /// id the layout points at unchanged, and the account shows under the new name.
    func testASavedCursorAccountKeepsItsLayoutAndShowsAsGrokBuild() throws {
        let defaults = isolatedDefaults()
        let accounts = Data(#"""
        [{"id":"3F2A9C1E-0000-4000-8000-000000000001","kind":"cursor","label":"dev@example.com","addedAt":786000000},
         {"id":"7B4D2E6A-0000-4000-8000-000000000002","kind":"claude","label":"Work","addedAt":786000100}]
        """#.utf8)
        let layout = Data(#"""
        {"hiddenMetricIDs":["cursor@3f2a9c1e.api"],"priorityPinIDs":["cursor@3f2a9c1e.auto"],
         "providerOrder":["claude@7b4d2e6a","cursor@3f2a9c1e"],
         "metricOrderByProvider":{"cursor@3f2a9c1e":["cursor@3f2a9c1e.credits","cursor@3f2a9c1e.auto","cursor@3f2a9c1e.usage"]},
         "seededProviderIDs":["claude@7b4d2e6a","cursor@3f2a9c1e"],"unifiedProviderKinds":["claude"]}
        """#.utf8)
        defaults.set(accounts, forKey: AccountStore.storageKey)
        defaults.set(layout, forKey: LayoutPersistence.previousKey)

        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        let registry = WidgetRegistry.from(ProviderCatalog.make(accounts: store.accounts, vault: store.credentialVault, hubKeys: store.hubKeys))
        let layoutStore = LayoutStore(registry: registry, defaults: defaults)

        let cursor = try XCTUnwrap(store.accounts.first)
        XCTAssertEqual(cursor.kind, .cursor)
        XCTAssertEqual(cursor.cardID, "cursor@3f2a9c1e")
        XCTAssertEqual(cursor.label, "dev@example.com")
        XCTAssertEqual(layoutStore.orderedProviders().map(\.id), ["claude@7b4d2e6a", "cursor@3f2a9c1e"])
        XCTAssertEqual(layoutStore.orderedSupportedMetrics(for: "cursor@3f2a9c1e").prefix(3).map(\.key), ["credits", "auto", "usage"])
        XCTAssertFalse(layoutStore.isMetricShown("cursor@3f2a9c1e.api"))
        XCTAssertEqual(layoutStore.state.menuBarSelections[cursor.cardID], ["cursor@3f2a9c1e.auto"])
        XCTAssertTrue(layoutStore.unifiesAccounts(of: .claude))
        XCTAssertEqual(defaults.data(forKey: AccountStore.storageKey), accounts, "the saved accounts are not rewritten")
        XCTAssertEqual(defaults.data(forKey: LayoutPersistence.previousKey), layout)
        let migrated = try XCTUnwrap(defaults.data(forKey: LayoutPersistence.key))
        XCTAssertEqual(try JSONDecoder().decode(LayoutState.self, from: migrated), layoutStore.state)

        let provider = try XCTUnwrap(layoutStore.provider(id: "cursor@3f2a9c1e"))
        XCTAssertEqual(provider.displayName, "Grok Build")
        XCTAssertEqual(provider.fullName, "Grok Build · dev@example.com")
        let models = try XCTUnwrap(registry.descriptors(for: "cursor@3f2a9c1e").first { $0.key == "auto" })
        let cached = ProviderSnapshot(
            providerID: "cursor@3f2a9c1e", displayName: "Cursor", plan: "Pro",
            lines: [.progress(label: "Cursor Models", used: 30, limit: 100, format: .percent)]
        )
        XCTAssertEqual(models.title, "Build Models")
        XCTAssertNotNil(cached.line(label: models.metricLabel), "a snapshot 0.8.1 cached still fills the Build Models row")
    }
}
