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

    func testDisablingAnAccountDropsTheLateAnswerOfARefreshInFlightAndStartsNoOther() async throws {
        let defaults = isolatedDefaults()
        let network = HeldResponse()
        let requests = TestSwitch(0)
        let http = RoutingHTTPClient { _ in
            requests.value += 1
            await network.hold()
            XCTAssertTrue(Task.isCancelled)
            return .json(Self.ampUsage)
        }
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        let amp = try store.add(kind: .amp, label: "Amp", credential: .oauth(OAuthTokens(accessToken: "amp-access")))
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, http: http)
        let dataStore = container.dataStore

        let refresh = Task { await dataStore.refresh(providerID: amp.cardID, force: true) }
        await network.waitUntilHeld()
        XCTAssertEqual(dataStore.refreshingProviderIDs, [amp.cardID])
        let waiter = Task { await dataStore.refresh(providerID: amp.cardID, force: true) }
        var reader = try UsageReader(defaults, providerID: amp.cardID)
        let cli = Task { try await dataStore.refreshForCLI(providerID: amp.cardID) }
        for _ in 0..<5 { await Task.yield() }

        store.setEnabled(false, for: amp.id)
        await network.release()
        let outcome = await refresh.value
        let waited = await waiter.value
        let statuses = try await cli.value
        reader.synchronizeAfterRefresh()

        XCTAssertEqual(outcome, .skipped)
        XCTAssertEqual(waited, .skipped, "a forced refresh waiting on the read doesn't start another once disabled")
        XCTAssertTrue(statuses.isEmpty)
        XCTAssertTrue(reader.providerIDs.isEmpty)
        XCTAssertEqual(requests.value, 1)
        XCTAssertNil(dataStore.snapshots[amp.cardID], "the disabled account keeps no late reading")
    }

    func testReenablingDuringCLIRefreshHonorsTheTokenRenewalsRetryAfter() async throws {
        let defaults = isolatedDefaults()
        let renewal = HeldResponse()
        let http = RoutingHTTPClient { _ in
            await renewal.hold()
            return .status(429, headers: ["retry-after": "600"])
        }
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        let expired = OAuthTokens(accessToken: "old-access", refreshToken: "refresh", expiresAt: .distantPast)
        let amp = try store.add(kind: .amp, label: "Amp", credential: .oauth(expired))
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, http: http)
        let dataStore = container.dataStore

        let cli = Task { try await dataStore.refreshForCLI(providerID: amp.cardID) }
        await renewal.waitUntilHeld()
        store.setEnabled(false, for: amp.id)
        store.setEnabled(true, for: amp.id)
        let releasedAt = Date()
        await renewal.release()
        let statuses = try await cli.value
        let forced = await dataStore.refresh(providerID: amp.cardID, force: true)

        XCTAssertEqual(statuses, [amp.cardID: .rateLimited])
        XCTAssertEqual(forced, .backedOff)
        XCTAssertEqual(http.requests.map(\.url), [AmpLogin.authenticateURL])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(dataStore.backoffs[amp.cardID]).retryAt, releasedAt + 600)
        XCTAssertNil(dataStore.snapshots[amp.cardID])
    }

    func testCLIReportsARateLimitReceivedWhileDisabledIfReenabledBeforeAnotherAccountFinishes() async throws {
        let defaults = isolatedDefaults()
        let renewal = HeldResponse()
        let otherRead = HeldResponse()
        let http = RoutingHTTPClient { request in
            if request.url == AmpLogin.authenticateURL {
                await renewal.hold()
                return .status(429, headers: ["retry-after": "600"])
            }
            await otherRead.hold()
            return .json(Self.ampUsage)
        }
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        let expired = OAuthTokens(accessToken: "old-access", refreshToken: "refresh", expiresAt: .distantPast)
        let amp = try store.add(kind: .amp, label: "Amp", credential: .oauth(expired))
        let other = try store.add(kind: .amp, label: "Other", credential: .oauth(OAuthTokens(accessToken: "other")))
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, http: http)
        let dataStore = container.dataStore

        let cli = Task { try await dataStore.refreshForCLI(providerID: "amp") }
        await renewal.waitUntilHeld()
        await otherRead.waitUntilHeld()
        store.setEnabled(false, for: amp.id)
        let releasedAt = Date()
        await renewal.release()
        try await waitUntil { !dataStore.refreshingProviderIDs.contains(amp.cardID) }
        store.setEnabled(true, for: amp.id)
        await otherRead.release()
        let statuses = try await cli.value
        let forced = await dataStore.refresh(providerID: amp.cardID, force: true)

        XCTAssertEqual(statuses[amp.cardID], .rateLimited)
        XCTAssertEqual(statuses[other.cardID], .refreshed)
        XCTAssertEqual(forced, .backedOff)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(dataStore.backoffs[amp.cardID]).retryAt, releasedAt + 600)
        XCTAssertEqual(http.requests.filter { $0.url == AmpLogin.authenticateURL }.count, 1)
        XCTAssertNil(dataStore.snapshots[amp.cardID])
    }

    func testCLIRefreshLeavesOutDisabledAccountsButRecognizesTheirIDs() async throws {
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        let paused = try store.add(kind: .amp, label: "Work", credential: .oauth(OAuthTokens(accessToken: "work")))
        let active = try store.add(kind: .amp, label: "Home", credential: .oauth(OAuthTokens(accessToken: "home")))
        store.setEnabled(false, for: paused.id)
        ProviderSnapshotCache(userDefaults: defaults).save([paused.cardID: snapshot(paused)])
        let requests = TestSwitch(0)
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, http: RoutingHTTPClient { _ in
            requests.value += 1
            return .json(Self.ampUsage)
        })

        let reader = try UsageReader(defaults, providerID: "amp")
        let statuses = try await container.dataStore.refreshForCLI(providerID: "amp")
        XCTAssertEqual(reader.providerIDs, [active.cardID])
        XCTAssertEqual(statuses, [active.cardID: .refreshed])
        XCTAssertEqual(try providers(in: reader.read()), [active.cardID])
        XCTAssertEqual(requests.value, 1)

        let disabled = try UsageReader(defaults, providerID: paused.cardID)
        XCTAssertTrue(disabled.providerIDs.isEmpty)
        let result = disabled.read()
        XCTAssertFalse(result.hasSnapshots)
        XCTAssertTrue(try providers(in: result).isEmpty)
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

    private func providers(in result: UsageReadResult) throws -> [String] {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: result.data) as? [String: Any])
        return Array(try XCTUnwrap(root["providers"] as? [String: Any]).keys)
    }

    private static func switches(in view: NSView) -> [NSSwitch] {
        if let control = view as? NSSwitch { return [control] }
        return view.subviews.flatMap(switches(in:))
    }
}
