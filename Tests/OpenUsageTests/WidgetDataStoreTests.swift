import XCTest
import os
@testable import OpenUsage

@MainActor
final class WidgetDataStoreTests: XCTestCase {
    func testForcedRefreshesWaitingOnOneReadTakeTurns() async throws {
        let firstRead = HeldResponse()
        let active = OSAllocatedUnfairLock(initialState: (now: 0, most: 0))
        let http = RoutingHTTPClient { _ in
            active.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
            await firstRead.hold()
            try await Task.sleep(for: .milliseconds(20))
            active.withLock { $0.now -= 1 }
            return .status(401)
        }
        let runtime = try AccountProviderRuntime.forTesting(.openrouter, credential: .apiKey("key"), http: http)
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults())
        let id = runtime.provider.id

        let first = Task { await store.refresh(providerID: id) }
        await firstRead.waitUntilHeld()
        let forced = (0..<2).map { _ in Task { await store.refresh(providerID: id, force: true) } }
        try await Task.sleep(for: .milliseconds(50))
        await firstRead.release()
        var untracked = false
        for _ in 0..<2000 where http.requests.count < 3 || active.withLock({ $0.now }) > 0 {
            if active.withLock({ $0.now }) > 0, !store.refreshingProviderIDs.contains(id) { untracked = true }
            try await Task.sleep(for: .milliseconds(1))
        }
        _ = await first.value
        for task in forced { _ = await task.value }

        XCTAssertEqual(http.requests.count, 3, "three reads of one request each")
        XCTAssertEqual(active.withLock { $0.most }, 1, "two reads of one account ran at once")
        XCTAssertFalse(untracked, "a read ran while the account was not marked refreshing")
    }

    func testAForcedRefreshWaitingOnARead429HoldsUntilRetryAfter() async throws {
        let firstRead = HeldResponse()
        let http = RoutingHTTPClient { _ in
            await firstRead.hold()
            return .status(429, headers: ["retry-after": "600"])
        }
        let runtime = try AccountProviderRuntime.forTesting(.openrouter, credential: .apiKey("key"), http: http)
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults())
        let id = runtime.provider.id

        let first = Task { await store.refresh(providerID: id) }
        await firstRead.waitUntilHeld()
        let forced = Task { await store.refresh(providerID: id, force: true) }
        try await Task.sleep(for: .milliseconds(50))
        await firstRead.release()
        _ = await first.value

        let outcome = await forced.value
        XCTAssertEqual(outcome, .backedOff)
        XCTAssertEqual(http.requests.count, 1, "the waiting refresh asked again inside the provider's wait")
    }

    func testAFinishedAccountShowsAndPersistsWithoutWaitingForThePass() async {
        let fast = makeRuntime("fast")
        let slowProvider = Provider(id: "slow", kind: .codex)
        let slowSnapshot = ProviderSnapshot(providerID: slowProvider.id, displayName: slowProvider.displayName, lines: [])
        let slow = SuspendedProviderRuntime(provider: slowProvider, snapshot: slowSnapshot)
        let defaults = isolatedDefaults()
        let store = WidgetDataStore.forTesting(
            [fast.1, slow],
            defaults: defaults
        )
        let refreshTask = Task { await store.refreshAll() }

        for _ in 0..<1_000 where !slow.didStart { await Task.yield() }
        for _ in 0..<1_000 where store.snapshots[fast.0.id] == nil { await Task.yield() }
        XCTAssertTrue(slow.didStart)
        XCTAssertNotNil(store.snapshots[fast.0.id], "a finished account shows without waiting for the pass")
        XCTAssertNotNil(ProviderSnapshotCache(userDefaults: defaults).load()[fast.0.id], "and its snapshot is on disk")

        slow.complete()
        await refreshTask.value
    }

    func testRefreshingSeveralAccountsStartsThemAllBeforeAnyFinishes() async {
        let providers = ["first", "second"].map { Provider(id: $0, kind: .codex) }
        let runtimes = providers.map {
            SuspendedProviderRuntime(provider: $0, snapshot: ProviderSnapshot(providerID: $0.id, displayName: $0.displayName, lines: []))
        }
        let defaults = isolatedDefaults()
        let store = WidgetDataStore.forTesting(
            runtimes,
            defaults: defaults
        )

        let refreshTask = Task { await store.refresh(providerIDs: providers.map(\.id), force: true) }
        for _ in 0..<1_000 where runtimes.contains(where: { !$0.didStart }) { await Task.yield() }

        XCTAssertTrue(runtimes.allSatisfy(\.didStart), "both accounts are in flight before either completes")
        XCTAssertEqual(store.refreshingProviderIDs, ["first", "second"])

        for runtime in runtimes { runtime.complete() }
        let outcomes = await refreshTask.value
        XCTAssertEqual(outcomes, [.refreshed, .refreshed])
        XCTAssertTrue(store.refreshingProviderIDs.isEmpty)
    }

    func testCreditsRenderTheProviderReportedBalanceInEitherMeterStyle() async {
        let codex = Provider(id: "codex", kind: .codex)
        let cursor = Provider(id: "cursor", kind: .cursor)
        let cases: [(provider: Provider, descriptor: WidgetDescriptor, values: [MetricValue], detail: String)] = [
            (codex, .values(key: "credits", provider: codex, title: "Extra Usage", metricLabel: "Credits"),
             CodexUsageMapper.creditValues(remaining: 1000), "$40"),
            (cursor, .values(key: "credits", provider: cursor, title: "Credits", valueWord: "left"),
             [MetricValue(number: 7_909.64, kind: .dollars)], "$7.9K left")
        ]
        for (provider, descriptor, values, detail) in cases {
            let store = await refreshedStore(provider, [descriptor], lines: [.values(label: "Credits", values: values)])

            store.meterStyle = .remaining
            let remaining = store.data(for: descriptor)
            XCTAssertFalse(remaining.isBounded, detail)
            XCTAssertEqual(remaining.unboundedDetail, detail)
            XCTAssertEqual(remaining.dashboardRow().mark, .value(detail))

            store.meterStyle = .used
            let used = store.data(for: descriptor)
            XCTAssertEqual(used.unboundedDetail, remaining.unboundedDetail, detail)
            XCTAssertEqual(used.dashboardRow(), remaining.dashboardRow(), detail)
        }
    }

    func testRateLimitResetsShowTheAvailableCountAndAtZeroStillFlagTheResetPopover() async {
        let provider = Provider(id: "codex", kind: .codex)
        for (available, showsResetExpiries) in [(1.0, false), (0, true)] {
            let descriptor = WidgetDescriptor.values(
                key: "rateLimitResets", provider: provider, title: "Rate Limit Resets", metricLabel: "Rate Limit Resets",
                showsResetExpiries: showsResetExpiries
            )
            let store = await refreshedStore(provider, [descriptor], lines: [
                .values(label: "Rate Limit Resets", values: [MetricValue(number: available, kind: .count, label: "available")])
            ])

            let data = store.data(for: descriptor)
            let detail = "\(Int(available)) available"
            XCTAssertEqual(data.showsResetExpiries, showsResetExpiries, detail)
            XCTAssertTrue(data.hasData, detail)
            XCTAssertFalse(data.isBounded, detail)
            XCTAssertTrue(data.expiriesAt.isEmpty, detail)
            XCTAssertEqual(data.resetCreditCount, Int(available))
            XCTAssertEqual(data.unboundedDetail, detail)
            XCTAssertEqual(data.dashboardRow().mark, .value(detail))
        }
    }

    func testBoundedDollarAndCountTrayValuesHonorMeterStyleWithoutPercentConversion() async {
        let provider = Provider(id: "example", kind: .cursor)
        let budget = WidgetDescriptor.boundedDollars(key: "budget", provider: provider, title: "Budget", limit: 100)
        let requests = WidgetDescriptor.boundedCount(
            key: "requests",
            provider: provider,
            title: "Requests",
            limit: 500,
            periodDurationMs: CursorUsageMapper.billingPeriodMs
        )
        let store = await refreshedStore(provider, [budget, requests], lines: [
            .progress(label: "Budget", used: 12.48, limit: 20, format: .dollars),
            .progress(label: "Requests", used: 412, limit: 500, format: .count(suffix: "requests"))
        ])

        store.meterStyle = .used
        XCTAssertEqual(store.data(for: budget).menuBarValue, "$12")
        XCTAssertEqual(store.data(for: requests).menuBarValue, "412")

        store.meterStyle = .remaining
        XCTAssertEqual(store.data(for: budget).menuBarValue, "$8")
        XCTAssertEqual(store.data(for: requests).menuBarValue, "88")
    }

    func testClaudesUncappedExtraUsageReadsCompactDollarsSpent() async throws {
        let account = Account(kind: .claude, label: "Max")
        let descriptor = try XCTUnwrap(AccountProviderRuntime.widgetDescriptors(for: account).first { $0.key == "extra" })
        let lines = try ClaudeUsageMapper.mapUsageResponse(.json(#"{"extra_usage":{"is_enabled":true,"used_credits":123456,"monthly_limit":null}}"#))
        let store = await refreshedStore(AccountProviderRuntime.provider(for: account), [descriptor], lines: lines)

        XCTAssertEqual(store.data(for: descriptor).dashboardRow(), DashboardRowModel(label: "Extra Usage", mark: .value("$1.2K spent")))
    }

    func testClaudesExtraUsageReadsInTheBillingCurrency() async throws {
        let account = Account(kind: .claude, label: "Team")
        let descriptor = try XCTUnwrap(AccountProviderRuntime.widgetDescriptors(for: account).first { $0.key == "extra" })
        let provider = AccountProviderRuntime.provider(for: account)
        func data(_ extra: String) async throws -> WidgetData {
            let lines = try ClaudeUsageMapper.mapUsageResponse(.json(#"{"extra_usage":\#(extra)}"#))
            let store = await refreshedStore(provider, [descriptor], lines: lines)
            store.meterStyle = .used
            return store.data(for: descriptor)
        }

        let capped = try await data(#"{"is_enabled":true,"used_credits":1234,"monthly_limit":5000,"currency":"EUR","decimal_places":2}"#)
        XCTAssertEqual(capped.amountText, "€12.34 used")
        XCTAssertEqual(capped.meterStyleTooltip, "€37.66 left")
        XCTAssertEqual(capped.menuBarValue, "€12")

        let uncapped = try await data(#"{"is_enabled":true,"used_credits":1500,"monthly_limit":null,"currency":"JPY","decimal_places":0}"#)
        XCTAssertEqual(uncapped.dashboardRow(), DashboardRowModel(label: "Extra Usage", mark: .value("¥1.5K spent")))
    }

    func testAClaudeAccountWithNoFiveHourWindowHasNoSessionRow() async throws {
        let account = Account(kind: .claude, label: "Ultra")
        let descriptors = AccountProviderRuntime.widgetDescriptors(for: account)
        let session = try XCTUnwrap(descriptors.first { $0.key == "session" })
        let weekly = try XCTUnwrap(descriptors.first { $0.key == "weekly" })
        let provider = AccountProviderRuntime.provider(for: account)
        for body in [#"{"five_hour":null,"seven_day":{"utilization":40,"resets_at":"2099-01-01T00:00:00.000Z"}}"#,
                     #"{"seven_day":{"utilization":40,"resets_at":"2099-01-01T00:00:00.000Z"}}"#] {
            let lines = try ClaudeUsageMapper.mapUsageResponse(.json(body))
            let runtime = StubRuntime(provider: provider, descriptors: [session, weekly],
                                      snapshot: ProviderSnapshot(provider: provider, plan: "Ultra", lines: lines))
            let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults())
            await store.refreshAll()

            XCTAssertFalse(store.data(for: session).hasData, body)
            XCTAssertTrue(store.data(for: weekly).hasData, body)
        }
    }

    private func makeRuntime(_ id: String) -> (Provider, StubRuntime) {
        let provider = Provider(id: id, kind: .codex)
        return (
            provider,
            StubRuntime(
                provider: provider, descriptors: [],
                lines: [.progress(label: "Session", used: 1, limit: 100, format: .percent)]
            )
        )
    }
}

@MainActor
private final class SuspendedProviderRuntime: ProviderRuntime {
    let provider: Provider
    let widgetDescriptors: [WidgetDescriptor] = []
    private let snapshot: ProviderSnapshot
    private(set) var didStart = false
    private var continuation: CheckedContinuation<Result<ProviderSnapshot, RefreshFailure>, Never>?

    init(provider: Provider, snapshot: ProviderSnapshot) {
        self.provider = provider
        self.snapshot = snapshot
    }

    func refresh() async -> Result<ProviderSnapshot, RefreshFailure> {
        didStart = true
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func complete() {
        continuation?.resume(returning: .success(snapshot))
        continuation = nil
    }
}
