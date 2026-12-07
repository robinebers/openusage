import XCTest
@testable import OpenUsage

@MainActor
final class MenuBarSelectionTests: QuietWindowTestCase {
    func testDefaultsFollowThePlanAndManualChoicesSurviveRelaunchAndRefresh() {
        let defaults = isolatedDefaults()
        let layout = LayoutStore(registry: .mock, defaults: defaults)
        let data = WidgetDataStore.forTesting([], registry: .mock, defaults: defaults)
        func ids(_ layout: LayoutStore) -> [String] { data.menuBarItems(using: layout).map(\.id) }
        XCTAssertEqual(ids(layout), [])
        data.snapshots["claude"] = ProviderSnapshot(provider: MockData.claude, plan: nil, lines: [.percent("Weekly", 20)])
        data.snapshots["codex"] = ProviderSnapshot(provider: MockData.codex, plan: nil, lines: [.percent("Session", 90), .percent("Weekly", 10)])
        data.snapshots["cursor"] = ProviderSnapshot(provider: MockData.cursor, plan: nil, lines: [
            .values(label: "Credits", values: [MetricValue(number: 18, kind: .dollars)])
        ])
        XCTAssertEqual(ids(layout), ["claude.weekly", "codex.session", "cursor.credits"])
        let cards = data.accounts(in: layout.displayGroups)
        XCTAssertTrue(layout.setMenuBar(["codex.weekly"], shown: true, in: cards))
        XCTAssertTrue(layout.setMenuBar(["codex.session", "claude.weekly", "cursor.credits"], shown: false, in: cards))
        XCTAssertEqual(ids(layout), ["codex.weekly"])
        XCTAssertEqual(data.priorityBoard(in: layout.displayGroups, now: Date()).attention.map(\.id), ["codex.session"])

        XCTAssertTrue(layout.setMenuBar(["codex.weekly"], shown: false, in: cards))
        data.snapshots["claude"] = ProviderSnapshot(provider: MockData.claude, plan: nil, lines: [.percent("Session", 99)])
        XCTAssertEqual(ids(LayoutStore(registry: .mock, defaults: defaults)), [], "an empty selection stays empty")
        XCTAssertTrue(layout.undo())
        XCTAssertEqual(ids(layout), ["codex.weekly"])
    }

    func testDraggingChangesOrderWithoutChangingMembershipOrPriorityRanking() {
        let defaults = isolatedDefaults()
        let layout = LayoutStore(registry: .mock, defaults: defaults)
        let data = WidgetDataStore.forTesting([], registry: .mock, defaults: defaults)
        data.snapshots["claude"] = ProviderSnapshot(provider: MockData.claude, plan: nil, lines: [.percent("Session", 91), .percent("Weekly", 95)])
        data.snapshots["codex"] = ProviderSnapshot(provider: MockData.codex, plan: nil, lines: [.percent("Weekly", 5)])
        let cards = data.accounts(in: layout.displayGroups)
        XCTAssertTrue(layout.reorderMetric(dragged: "claude.weekly", target: "claude.session", in: "claude"))
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.id), ["claude.session", "codex.weekly"])
        XCTAssertTrue(layout.setMenuBar(["claude.weekly"], shown: true, in: cards))
        XCTAssertTrue(layout.reorderFamily(dragged: "codex", target: "claude"))
        let restored = LayoutStore(registry: .mock, defaults: defaults)
        XCTAssertEqual(data.menuBarItems(using: restored).map(\.id), ["codex.weekly", "claude.weekly", "claude.session"])
        XCTAssertEqual(data.priorityBoard(in: restored.displayGroups, now: Date()).attention.map(\.id), ["claude.weekly", "claude.session"])
    }

    private func unifiedClaude(defaults: UserDefaults) -> (LayoutStore, WidgetDataStore) {
        let providers = ["personal", "work"].map { Provider(id: $0, kind: .claude) }
        let registry = WidgetRegistry(providers: providers, descriptors: providers.flatMap { provider in
            [WidgetDescriptor.percent(key: "session", provider: provider, title: "Session"),
             WidgetDescriptor.percent(key: "weekly", provider: provider, title: "Weekly")]
        })
        let layout = LayoutStore(registry: registry, defaults: defaults)
        let data = WidgetDataStore.forTesting([], registry: registry, defaults: defaults)
        data.snapshots["personal"] = ProviderSnapshot(provider: providers[0], plan: nil, lines: [.percent("Weekly", 20)])
        data.snapshots["work"] = ProviderSnapshot(provider: providers[1], plan: nil, lines: [.percent("Session", 5), .percent("Weekly", 40)])
        layout.setUnifiesAccounts(true, of: .claude)
        return (layout, data)
    }

    func testCombinedCardEditsBothAccountsAndRemembersItsOrderWithoutReorderingSeparateCards() throws {
        let defaults = isolatedDefaults()
        let (layout, data) = unifiedClaude(defaults: defaults)
        let card = try XCTUnwrap(data.accounts(in: layout.displayGroups).first)
        let weekly = try XCTUnwrap(card.lines.first { $0.descriptor.key == "weekly" })
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.label), ["Session", "Weekly"])
        XCTAssertTrue(layout.setMenuBar(weekly.metricIDs, shown: false, in: [card]))
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.label), ["Session"])
        XCTAssertTrue(layout.undo())
        XCTAssertTrue(layout.reorderMetric(dragged: weekly.id, target: "claude.unified.session", in: card))
        let restored = LayoutStore(registry: layout.registry, defaults: defaults)
        XCTAssertEqual(data.accounts(in: restored.displayGroups).first?.lines.map(\.data.title), ["Weekly", "Session"])
        XCTAssertEqual(data.menuBarItems(using: restored).map(\.label), ["Weekly", "Session"])
        restored.menuBarPriorityOnly = true
        XCTAssertTrue(data.menuBarItems(using: restored).isEmpty)
        data.snapshots["personal"]?.lines = [.percent("Weekly", 100)]
        XCTAssertEqual(data.menuBarItems(using: restored).map(\.id), [weekly.id])
        restored.setUnifiesAccounts(false, of: .claude)
        XCTAssertEqual(data.accounts(in: restored.displayGroups).last?.lines.map(\.data.title), ["Session", "Weekly"])
    }

    func testAHiddenCopyCannotKeepAUnifiedReadingChecked() throws {
        let (layout, data) = unifiedClaude(defaults: isolatedDefaults())
        func card() throws -> DashboardAccount { try XCTUnwrap(data.menuBarFamilies(using: layout).first?.accounts.first) }
        let both = try card()
        let weekly = try XCTUnwrap(both.lines.first { $0.descriptor.key == "weekly" })
        XCTAssertTrue(layout.setMenuBar(weekly.metricIDs, shown: true, in: [both]))
        XCTAssertTrue(layout.setMetric("personal.weekly", shown: false))
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.label), ["Session", "Weekly"])

        let unified = try card()
        let row = try XCTUnwrap(unified.lines.first { $0.id == weekly.id })
        XCTAssertTrue(layout.setMenuBar(row.metricIDs, shown: false, in: [unified]))
        XCTAssertFalse(row.isSelected(in: layout.menuBarIDs(for: unified)))
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.label), ["Session"])
        XCTAssertFalse(layout.setMenuBar(row.metricIDs, shown: false, in: [unified]))

        layout.setUnifiesAccounts(false, of: .claude)
        layout.setMetric("personal.weekly", shown: true)
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.id), ["personal.weekly", "work.session"])
    }

    func testRemovingAnAccountRemovesItsSelections() async throws {
        let defaults = isolatedDefaults()
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let personal = accounts.add(kind: .claude, label: "Personal", credential: .apiKey("key"))
        let work = accounts.add(kind: .claude, label: "Work", credential: .apiKey("key"))
        let container = AppContainer.forTesting(accounts: accounts, defaults: defaults, http: RoutingHTTPClient { _ in
            HTTPResponse(statusCode: 401, headers: [:], body: Data())
        })
        let layout = container.layout
        try await waitUntil { layout.provider(id: work.cardID) != nil }
        let cards = container.dataStore.accounts(in: layout.displayGroups)
        XCTAssertTrue(layout.setMenuBar(["\(personal.cardID).session", "\(work.cardID).session"], shown: true, in: cards))

        accounts.remove(personal.id)
        try await waitUntil { layout.provider(id: personal.cardID) == nil }

        XCTAssertEqual(layout.state.menuBarSelections, [work.cardID: ["\(work.cardID).session"]])
    }
}
