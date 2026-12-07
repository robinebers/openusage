import XCTest
@testable import OpenUsage

@MainActor
final class MenuBarSelectionTests: QuietWindowTestCase {
    func testDefaultReadingsUseOnlyThePreferredLimitsAndBalancesTheAccountReports() {
        func readings(_ kind: ProviderKind, _ lines: [MetricLine]) -> [String] {
            let account = Account(kind: kind, label: kind.displayName)
            let provider = AccountProviderRuntime.provider(for: account)
            let registry = WidgetRegistry(providers: [provider], descriptors: AccountProviderRuntime.widgetDescriptors(for: account))
            let defaults = isolatedDefaults()
            let layout = LayoutStore(registry: registry, defaults: defaults)
            let data = WidgetDataStore.forTesting([], registry: registry, defaults: defaults)
            data.snapshots[provider.id] = ProviderSnapshot(provider: provider, plan: nil, lines: lines)
            return data.menuBarItems(using: layout).map(\.label)
        }

        let session = MetricLine.percent("Session", 100)
        let weekly = MetricLine.percent("Weekly", 0)
        let monthly = MetricLine.percent("Monthly", 50)
        for kind in [ProviderKind.claude, .codex, .muse, .zai] {
            XCTAssertEqual(readings(kind, [session, weekly]), ["Session", "Weekly"], kind.displayName)
        }
        let sonnet = MetricLine.percent("Sonnet", 10)
        XCTAssertEqual(readings(.claude, [session, sonnet]), ["Session"])
        XCTAssertEqual(readings(.claude, [sonnet, .percent("Fable", 80)]), ["Sonnet"])
        XCTAssertEqual(readings(.antigravity, [session, weekly, .percent("Claude", 50)]), ["Gemini 5h", "Gemini Weekly"])
        XCTAssertEqual(readings(.antigravity, [weekly, .percent("Claude", 50)]), ["Gemini Weekly"])
        XCTAssertEqual(readings(.opencodeGo, [session, weekly, monthly]), ["Session", "Weekly", "Monthly"])
        XCTAssertEqual(readings(.opencodeGo, [session, monthly]), ["Session", "Monthly"])

        let agent = MetricLine.progress(label: "Agent Usage", used: 2, limit: 20, format: .dollars)
        let orb = MetricLine.progress(label: "Orb Hours", used: 10, limit: 750, format: .count(suffix: "hours"))
        let free = MetricLine.percent("Amp Free", 60)
        XCTAssertEqual(readings(.amp, [agent, orb, free]), ["Agent Usage", "Orb Hours"])
        XCTAssertEqual(readings(.amp, [agent, free]), ["Agent Usage"])
        XCTAssertEqual(readings(.amp, [free]), ["Amp Free"])

        let daily = MetricLine.percent("Daily quota", 10)
        let devinWeekly = MetricLine.percent("Weekly quota", 20)
        let zero = [MetricValue(number: 0, kind: .dollars)]
        let extra = MetricLine.values(label: "Extra usage balance", values: zero)
        XCTAssertEqual(readings(.devin, [daily, devinWeekly, extra]), ["Weekly", "Extra Usage"])
        XCTAssertEqual(readings(.devin, [daily, devinWeekly]), ["Weekly"])
        XCTAssertEqual(readings(.devin, [daily, extra]), ["Extra Usage"])
        XCTAssertEqual(readings(.devin, [daily]), ["Daily"])
        let keyLimit = MetricLine.progress(label: "Key Limit", used: 5, limit: 10, format: .dollars)
        XCTAssertEqual(readings(.openrouter, [.values(label: "Balance", values: zero), keyLimit]), ["Balance"])
        XCTAssertEqual(readings(.openrouter, [keyLimit]), ["Key Limit"])
    }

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
        XCTAssertEqual(ids(layout), ["claude.weekly", "codex.session", "codex.weekly", "cursor.credits"])
        data.snapshots["claude"]?.lines = [.percent("Session", 100), .percent("Weekly", 20)]
        XCTAssertEqual(ids(layout).prefix(2), ["claude.session", "claude.weekly"])
        data.snapshots["claude"]?.lines = [.percent("Weekly", 20)]
        XCTAssertEqual(ids(layout), ["claude.weekly", "codex.session", "codex.weekly", "cursor.credits"])
        XCTAssertTrue(layout.state.menuBarSelections.isEmpty)
        let cards = data.accounts(in: layout.displayGroups)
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
        XCTAssertTrue(layout.reorderMetric(dragged: "claude.weekly", target: "claude.session", in: "claude"))
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.id), ["claude.weekly", "claude.session", "codex.weekly"])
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
