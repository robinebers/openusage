import AppKit
import SwiftUI
import XCTest
@testable import OpenUsage

@MainActor
final class DisabledAccountTests: QuietWindowTestCase {
    private nonisolated static let ampUsage = #"{"ok":true,"result":{"displayText":"Signed in as amp@example.com (example)\nIndividual credits: $5 remaining"}}"#

    private func snapshot(_ account: Account) -> ProviderSnapshot {
        ProviderSnapshot(
            providerID: account.cardID, displayName: account.kind.displayName,
            lines: [.percent("Session", 10)], refreshedAt: Date()
        )
    }

    func testAccountsLoadEnabledAndKeepTheirDisabledStateAcrossARelaunch() throws {
        let defaults = isolatedDefaults()
        let legacy = #"[{"id":"8AD3B217-0000-4000-8000-000000000000","kind":"claude","label":"Old","addedAt":0}]"#
        defaults.set(Data(legacy.utf8), forKey: AccountStore.storageKey)
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        XCTAssertEqual(store.accounts.map(\.isEnabled), [true], "an account saved before disabling existed stays enabled")

        let changes = TestSwitch(0)
        store.didChange = { changes.value += 1 }
        let account = try XCTUnwrap(store.accounts.first)
        store.setEnabled(false, for: account.id)
        store.setEnabled(false, for: account.id)
        XCTAssertEqual(changes.value, 1, "a no-op change does not notify")
        XCTAssertEqual(store.accounts.map(\.isEnabled), [false])

        let relaunched = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        XCTAssertEqual(relaunched.accounts.map(\.id), [account.id])
        XCTAssertEqual(relaunched.accounts.map(\.label), ["Old"])
        XCTAssertEqual(relaunched.accounts.map(\.isEnabled), [false])
        relaunched.setEnabled(true, for: account.id)
        XCTAssertEqual(relaunched.accounts.map(\.isEnabled), [true])
    }

    func testDisabledAccountsLeaveTheDashboardMenuBarPriorityAndCLIWhileKeepingTheirLayout() throws {
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        let codex = try store.add(kind: .codex, label: "Work", credential: .apiKey("key"))
        let claude = try store.add(kind: .claude, label: "Home", credential: .apiKey("key"))
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, http: RoutingHTTPClient { _ in .status(500) })
        let layout = container.layout
        let dataStore = container.dataStore
        dataStore.snapshots[codex.cardID] = snapshot(codex)
        dataStore.snapshots[claude.cardID] = snapshot(claude)
        ProviderSnapshotCache(userDefaults: defaults).save(dataStore.snapshots)

        let hidden = "\(codex.cardID).weekly"
        let selected = ["\(codex.cardID).session"]
        XCTAssertTrue(layout.setMetric(hidden, shown: false))
        XCTAssertTrue(layout.setMenuBar(selected, shown: true, in: dataStore.accounts(in: layout.displayGroups)))
        XCTAssertTrue(layout.reorderMetric(dragged: "\(codex.cardID).spark", target: "\(codex.cardID).session", in: codex.cardID))
        let savedOrder = layout.state.metricOrderByProvider[codex.cardID]

        store.setEnabled(false, for: codex.id)

        XCTAssertEqual(layout.displayGroups.map(\.provider.id), [claude.cardID])
        XCTAssertFalse(layout.visibleDescriptors.contains { $0.providerID == codex.cardID })
        XCTAssertFalse(dataStore.accounts(in: layout.displayGroups).contains { $0.id == codex.cardID })
        XCTAssertFalse(dataStore.menuBarItems(using: layout).contains { $0.provider.id == codex.cardID })
        XCTAssertEqual(Set(try providers(in: UsageReader.read(defaults))), [claude.cardID])
        XCTAssertEqual(layout.state.hiddenMetricIDs, [hidden], "the account's hidden metrics stay saved")
        XCTAssertEqual(layout.state.menuBarSelections[codex.cardID], Set(selected), "its menu bar choices stay saved")
        XCTAssertEqual(layout.state.metricOrderByProvider[codex.cardID], savedOrder, "its metric order stays saved")

        store.setEnabled(true, for: codex.id)

        XCTAssertEqual(Set(layout.displayGroups.map(\.provider.id)), [codex.cardID, claude.cardID])
        XCTAssertFalse(layout.isMetricShown(hidden))
        XCTAssertEqual(layout.state.menuBarSelections[codex.cardID], Set(selected))
        XCTAssertEqual(layout.state.metricOrderByProvider[codex.cardID], savedOrder)
    }

    func testAHubLoginDisabledLocallySurvivesHubSync() throws {
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        let hub = CLIProxyHub(url: HubFixtures.url)
        try store.addHub(hub, key: "management-key")
        let logins = [HubFixtures.login("a", "claude")]
        try store.mirror(logins, from: hub.id)
        let account = try XCTUnwrap(store.accounts.first)
        store.setEnabled(false, for: account.id)

        try store.mirror(logins, from: hub.id)

        XCTAssertEqual(store.accounts.map(\.id), [account.id])
        XCTAssertEqual(store.accounts.map(\.isEnabled), [false], "a hub sync neither removes nor re-enables a locally disabled login")
    }

    func testDisabledAccountsAreLeftOutOfProviderAccountCounts() throws {
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        let enabled = try store.add(kind: .claude, label: "Work", credential: .apiKey("one"))
        let disabled = try store.add(kind: .claude, label: "Home", credential: .apiKey("two"))
        try store.add(kind: .codex, label: "ChatGPT", credential: .apiKey("three"))
        store.setEnabled(false, for: disabled.id)
        let sink = RecordingTelemetrySink()
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, telemetry: sink)

        container.telemetry.tick()

        let active = try XCTUnwrap(sink.events(named: "app_daily_active").first)
        XCTAssertEqual(active["enabled_providers"] as? [String], ["claude", "codex"])
        XCTAssertEqual(active["enabled_metric_ids"] as? [String], container.layout.visibleDescriptors.map(\.kindScopedKey))
        XCTAssertTrue(container.layout.visibleDescriptors.contains { $0.id.hasPrefix("\(enabled.cardID).") })
        XCTAssertFalse(container.layout.visibleDescriptors.contains { $0.id.hasPrefix("\(disabled.cardID).") })
        let providers = try XCTUnwrap(sink.events(named: "provider_accounts_daily").first?["providers"] as? [[String: Any]])
        XCTAssertEqual(providers.first { $0["provider_id"] as? String == "claude" }?["direct_count"] as? Int, 1)
    }

    func testADisabledAccountIsNotRefreshedAndEnablingItRefreshesIt() async throws {
        let defaults = isolatedDefaults()
        let requests = TestSwitch(0)
        let http = RoutingHTTPClient { _ in
            requests.value += 1
            return .json(Self.ampUsage)
        }
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        let amp = try store.add(kind: .amp, label: "Amp", credential: .oauth(OAuthTokens(accessToken: "amp-access")))
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, http: http)
        let dataStore = container.dataStore

        await container.refreshNow()
        XCTAssertEqual(requests.value, 1)
        XCTAssertNotNil(dataStore.snapshots[amp.cardID])

        store.setEnabled(false, for: amp.id)
        let forced = await dataStore.refresh(providerID: amp.cardID, force: true)
        XCTAssertEqual(forced, .skipped)
        await container.refreshNow()
        XCTAssertEqual(requests.value, 1, "a disabled account is never read, even by a forced Refresh")
        XCTAssertTrue(container.layout.displayGroups.isEmpty)

        store.setEnabled(true, for: amp.id)
        try await waitUntil { requests.value == 2 }
        XCTAssertEqual(container.layout.displayGroups.map(\.provider.id), [amp.cardID])
        XCTAssertNotNil(dataStore.snapshots[amp.cardID])
    }

    func testDisablingAnAccountCancelsItsRefreshAndDropsTheLateAnswer() async throws {
        let defaults = isolatedDefaults()
        let network = HeldResponse()
        let http = RoutingHTTPClient { _ in
            await network.hold()
            return .json(Self.ampUsage)
        }
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        let amp = try store.add(kind: .amp, label: "Amp", credential: .oauth(OAuthTokens(accessToken: "amp-access")))
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, http: http)
        let dataStore = container.dataStore

        let refresh = Task { await dataStore.refresh(providerID: amp.cardID, force: true) }
        await network.waitUntilHeld()
        XCTAssertEqual(dataStore.refreshingProviderIDs, [amp.cardID])

        store.setEnabled(false, for: amp.id)
        XCTAssertTrue(dataStore.refreshingProviderIDs.isEmpty, "disabling cancels the in-flight refresh before it returns")
        await network.release()
        let outcome = await refresh.value

        XCTAssertEqual(outcome, .skipped)
        XCTAssertNil(dataStore.snapshots[amp.cardID], "the disabled account keeps no late reading")
    }

    func testTheAccountPageEnabledSwitchDisablesAndReenablesTheAccount() async throws {
        useAccessibilityTree()
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        let account = try store.add(kind: .claude, label: "Personal", credential: .apiKey("key"))
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, http: RoutingHTTPClient { _ in .status(500) })
        try await waitUntil { container.layout.provider(id: account.cardID) != nil }
        let page = AccountDetailView(providerID: account.cardID, reorderLift: .constant(nil), frameStore: ReorderFrameStore())
            .frame(width: PanelMetrics.width - 2 * PanelMetrics.margin)
            .openUsageEnvironment(container, updater: UpdaterController())
        let (window, host) = show(page)
        defer { window.close() }

        let metrics = container.layout.orderedSupportedMetrics(for: account.cardID)
        try await waitUntil { Self.switches(in: host).count == metrics.count + 1 }
        let toggle = try XCTUnwrap(Self.switches(in: host).last, "the Enabled row follows the account's metric switches")
        XCTAssertTrue(toggle.state == .on)
        toggle.performClick(nil)

        try await waitUntil { store.account(cardID: account.cardID)?.isEnabled == false }
        XCTAssertFalse(container.layout.displayGroups.contains { $0.provider.id == account.cardID })
        XCTAssertEqual(Self.switches(in: host).last?.state, .off)
        try XCTUnwrap(Self.switches(in: host).last).performClick(nil)

        try await waitUntil { store.account(cardID: account.cardID)?.isEnabled == true }
        XCTAssertTrue(container.layout.displayGroups.contains { $0.provider.id == account.cardID })
    }

    func testTheAccountPageEnabledSwitchWaitsForAnActiveRefresh() async throws {
        useAccessibilityTree()
        let defaults = isolatedDefaults()
        let network = HeldResponse()
        let http = RoutingHTTPClient { _ in
            await network.hold()
            return .json(Self.ampUsage)
        }
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        let account = try store.add(kind: .amp, label: "Amp", credential: .oauth(OAuthTokens(accessToken: "amp-access")))
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, http: http)
        let page = AccountDetailView(providerID: account.cardID, reorderLift: .constant(nil), frameStore: ReorderFrameStore())
            .frame(width: PanelMetrics.width - 2 * PanelMetrics.margin)
            .openUsageEnvironment(container, updater: UpdaterController())
        let (window, host) = show(page)
        defer { window.close() }
        let metrics = container.layout.orderedSupportedMetrics(for: account.cardID)
        try await waitUntil { Self.switches(in: host).count == metrics.count + 1 }
        let toggle = try XCTUnwrap(Self.switches(in: host).last)
        XCTAssertTrue(toggle.isEnabled)

        let refresh = Task { await container.dataStore.refresh(providerID: account.cardID, force: true) }
        await network.waitUntilHeld()
        try await waitUntil { !toggle.isEnabled }
        await network.release()
        _ = await refresh.value
        try await waitUntil { toggle.isEnabled }
    }

    private func providers(in result: UsageReadResult) throws -> [String] {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: result.data) as? [String: Any])
        return Array(try XCTUnwrap(root["providers"] as? [String: Any]).keys)
    }

    private static func switches(in view: NSView) -> [NSSwitch] {
        if let control = view as? NSSwitch { return [control] }
        return view.subviews.flatMap(switches(in:))
    }
}
