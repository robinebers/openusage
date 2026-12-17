import Foundation
import XCTest
@testable import OpenUsage

@MainActor
final class DisabledAccountEdgeCaseTests: XCTestCase {
    private func app(_ http: RoutingHTTPClient) throws -> AppContainer {
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        return .forTesting(accounts: store, defaults: defaults, http: http)
    }

    func testDisabledSiblingDoesNotLeaveTheMenuBarBadge() throws {
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let a = try store.add(kind: .claude, label: "Work", credential: .apiKey("1"))
        let b = try store.add(kind: .claude, label: "Home", credential: .apiKey("2"))
        let app = AppContainer.forTesting(accounts: store, defaults: defaults, http: RoutingHTTPClient { _ in .status(403) })
        app.dataStore.snapshots[a.cardID] = ProviderSnapshot(provider: a.provider, plan: nil, lines: [.percent("Session", 70)])
        store.setEnabled(false, for: b.id)

        let shown = try XCTUnwrap(app.dataStore.menuBarItems(using: app.layout).first)
        XCTAssertNil(shown.provider.badge, "the sole enabled account still carries a badge that only its disabled sibling needed")
    }

    func testDisablingKeepsTheBurningFastLatch() throws {
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let account = try store.add(kind: .claude, label: "Work", credential: .oauth(.init(accessToken: "fake")))
        let app = AppContainer.forTesting(accounts: store, defaults: defaults, http: RoutingHTTPClient { _ in .status(500) })
        let now = Date()
        let data = app.dataStore
        for used: Double in [60, 47.5] {
            data.snapshots[account.cardID] = ProviderSnapshot(
                provider: account.provider, plan: nil,
                lines: [.percent("Weekly", used, resetsAt: now.addingTimeInterval(302_400), periodMs: 604_800_000)]
            )
        }
        XCTAssertEqual(data.priorityBoard(in: app.layout.displayGroups, now: now).attention.count, 1)
        store.setEnabled(false, for: account.id)
        store.setEnabled(true, for: account.id)

        XCTAssertFalse(data.burningFastWindows.isEmpty)
        XCTAssertEqual(data.priorityBoard(in: app.layout.displayGroups, now: now).attention.count, 1)
    }

    func testAPendingNotificationIsNotDeliveredAfterItsAccountIsDisabled() async throws {
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        let a = try store.add(kind: .claude, label: "A", credential: .oauth(OAuthTokens(accessToken: "a")))
        let b = try store.add(kind: .claude, label: "B", credential: .oauth(OAuthTokens(accessToken: "b")))
        let app = AppContainer.forTesting(accounts: store, defaults: defaults, http: RoutingHTTPClient { _ in .status(500) })
        let hold = HeldResponse()
        var delivered: [String] = []
        let evaluator = QuotaNotificationEvaluator { id, _, _, _ in
            delivered.append(id)
            if delivered.count == 1 { await hold.hold() }
            return true
        }
        let now = Date()
        func evaluate(_ percent: Double) async {
            for account in [a, b] {
                app.dataStore.snapshots[account.cardID] = ProviderSnapshot(providerID: account.cardID, displayName: "Claude", lines: [
                    .percent("Session", percent, resetsAt: now.addingTimeInterval(3600), periodMs: MetricPeriod.sessionMs)
                ])
            }
            await evaluator.evaluate(
                app.layout.visibleDescriptors, data: app.dataStore.data(for:), isOn: { $0 == .warning },
                now: now, providerName: { id in app.layout.provider(id: id)?.fullName ?? id },
                isAccountEnabled: { id in app.accounts.account(cardID: id)?.isEnabled == true }
            )
        }
        await evaluate(40)
        let second = Task { await evaluate(75) }
        await hold.waitUntilHeld()
        store.setEnabled(false, for: b.id)
        XCTAssertFalse(app.layout.visibleDescriptors.contains { $0.providerID == b.cardID })
        await hold.release()
        await second.value

        XCTAssertEqual(delivered, ["\(a.cardID).healthyToClose"])
    }

    func testAntigravityCLIOfflineFailureUsesTheOfflineRetryPath() async throws {
        let defaults = isolatedDefaults()
        let root = FileManager.default.temporaryDirectory.appending(path: "openusage-agy-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try? fm.removeItem(at: root) }
        let exe = root.appending(path: "agy")
        try """
        #!/bin/sh
        [ "$*" = "usage --json" ] || exit 2
        echo 'dial tcp: connect: network is unreachable' >&2
        exit 1
        """.write(to: exe, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: exe.path)
        let cli = AntigravityCLI(root: root.appending(path: "Profiles"), executable: exe)
        let profile = AntigravityProfile(id: UUID(), email: nil)
        try cli.create(profile: profile.id)
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let account = try accounts.add(kind: .antigravity, label: "Work", credential: .antigravity(profile))
        let runtime = AccountProviderRuntime(account: account, vault: accounts.credentialVault)
        let reads = TestSwitch(0)
        runtime.antigravityUsage = { id in
            reads.value += 1
            return try await cli.usage(profile: id)
        }
        let store = WidgetDataStore.forTesting([runtime], defaults: defaults, offlineRetryDelays: [0, 0])
        await store.refreshAll()

        XCTAssertEqual(reads.value, 3, "the offline failure did not take the fast retry path")
        XCTAssertEqual(store.backoffs[account.cardID]?.failures, 0, "an offline failure increased the refusal backoff")
    }

    func testACancelledHourlyReadCannotUpdateTheSnapshotAfterReenable() async throws {
        let defaults = isolatedDefaults()
        let provider = Provider(id: "hourly-account", kind: .claude, accountLabel: "Work")
        let runtime = RefreshStubRuntime(provider: provider)
        let initial = ProviderSnapshot(providerID: provider.id, displayName: provider.displayName, lines: [.percent("Session", 10)])
        let updated = ProviderSnapshot(providerID: provider.id, displayName: provider.displayName, lines: [.percent("Session", 80)])
        let hold = HeldResponse()
        runtime.onHourly = { _ in
            await hold.hold()
            return updated
        }
        let store = WidgetDataStore.forTesting([runtime], defaults: defaults)
        store.snapshots[provider.id] = initial
        let hourly = Task { await store.refreshHourlyReads() }
        await hold.waitUntilHeld()
        XCTAssertTrue(store.isBusy(providerID: provider.id))

        runtime.provider.isEnabled = false
        store.apply(providers: [runtime], registry: WidgetRegistry.from([runtime]))
        XCTAssertFalse(store.isBusy(providerID: provider.id), "disabling stops treating the cancelled hourly read as busy")

        runtime.provider.isEnabled = true
        store.apply(providers: [runtime], registry: WidgetRegistry.from([runtime]))
        await hold.release()
        await hourly.value

        XCTAssertEqual(store.snapshots[provider.id]?.lines, initial.lines, "a cancelled hourly read cannot land after re-enable")
    }

    func testAForcedRereadWaitingOnAReplacedRuntimeStillRuns() async throws {
        let defaults = isolatedDefaults()
        let provider = Provider(id: "replace-account", kind: .openrouter)
        let hold = HeldResponse()
        let old = RefreshStubRuntime(provider: provider)
        old.onRefresh = {
            await hold.hold()
            return .success(ProviderSnapshot(providerID: provider.id, displayName: provider.displayName, lines: [.percent("Session", 10)]))
        }
        let store = WidgetDataStore.forTesting([old], defaults: defaults)
        let first = Task { await store.refresh(providerID: provider.id, force: true) }
        await hold.waitUntilHeld()
        let forced = Task { await store.refresh(providerID: provider.id, force: true, rereadHourly: true) }
        try await Task.sleep(for: .milliseconds(20))

        let replacement = RefreshStubRuntime(provider: provider)
        let fresh = ProviderSnapshot(providerID: provider.id, displayName: provider.displayName, lines: [.percent("Session", 50)])
        replacement.onRefresh = {
            .success(ProviderSnapshot(providerID: provider.id, displayName: provider.displayName, lines: [.percent("Session", 25)]))
        }
        store.replaceProvider(replacement, snapshot: fresh)
        await hold.release()
        let oldOutcome = await first.value
        let outcome = await forced.value

        XCTAssertEqual(oldOutcome, .skipped)
        XCTAssertEqual(outcome, .refreshed, "the waiting forced refresh continues with the replacement runtime")
        XCTAssertEqual(replacement.refreshes, 1)
        XCTAssertEqual(replacement.forgottenHourlyReads, 1, "the requested hourly reread is kept")
        XCTAssertEqual(store.snapshots[provider.id]?.lines, [.percent("Session", 25)])
    }
}

@MainActor
private final class RefreshStubRuntime: ProviderRuntime {
    var provider: Provider
    var onRefresh: () async -> Result<ProviderSnapshot, RefreshFailure> = {
        .failure(RefreshFailure(error: CancellationError()))
    }
    var onHourly: (ProviderSnapshot) async -> ProviderSnapshot? = { _ in nil }
    private(set) var refreshes = 0
    private(set) var forgottenHourlyReads = 0

    init(provider: Provider) {
        self.provider = provider
    }

    func refresh() async -> Result<ProviderSnapshot, RefreshFailure> {
        refreshes += 1
        return await onRefresh()
    }

    func forgetHourlyReads() {
        forgottenHourlyReads += 1
    }

    func refreshHourlyReads(of snapshot: ProviderSnapshot) async -> ProviderSnapshot? {
        await onHourly(snapshot)
    }
}
