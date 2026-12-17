import XCTest
@testable import OpenUsage

@MainActor
final class CLIRefreshTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testRefreshesOnlySelectedReadingsAtLeastAMinuteOldAndSavesEachResult() async throws {
        let recent = runtime("codex@11111111")
        let due = runtime("codex@22222222")
        let missing = runtime("codex@33333333")
        let other = runtime("claude@44444444", kind: .claude)
        let defaults = isolatedDefaults()
        let store = WidgetDataStore.forTesting([recent, due, missing, other], defaults: defaults, now: { self.now })
        store.snapshots[recent.provider.id] = snapshot(recent.provider, at: now - 59)
        store.snapshots[due.provider.id] = snapshot(due.provider, at: now - 60)

        let statuses = try await store.refreshForCLI(providerID: "CoDeX")

        XCTAssertEqual(statuses, [recent.provider.id: .cacheHit, due.provider.id: .refreshed, missing.provider.id: .refreshed])
        XCTAssertEqual([recent, due, missing, other].map(\.refreshCount), [0, 1, 1, 0])
        XCTAssertEqual(ProviderSnapshotCache(userDefaults: defaults).load()[due.provider.id]?.refreshedAt, now)
        XCTAssertNil(store.lastRefreshAt)
    }

    func testReportsFailuresAndRespectsBothRetryWaits() async throws {
        let refused = runtime("a")
        refused.answer = { _ in .failure(RefreshFailure("Refused", kind: .refused)) }
        let limited = runtime("b")
        limited.answer = { _ in .failure(RefreshFailure(error: ProviderError.rateLimited(retryAfter: 120))) }
        let store = WidgetDataStore.forTesting([refused, limited], defaults: isolatedDefaults(), now: { self.now })

        let first = try await store.refreshForCLI(providerID: nil)
        let second = try await store.refreshForCLI(providerID: nil)

        XCTAssertEqual(first, ["a": .failed, "b": .rateLimited])
        XCTAssertEqual(second, ["a": .backedOff, "b": .rateLimited])
        XCTAssertEqual([refused.refreshCount, limited.refreshCount], [1, 1])
    }

    func testReusesARecentReadingWithoutRetryingDuringARateLimit() async throws {
        let runtime = runtime("a")
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults(), now: { self.now })
        store.snapshots["a"] = snapshot(runtime.provider, at: now - 10)
        runtime.answer = { _ in .failure(RefreshFailure(error: ProviderError.rateLimited(retryAfter: 120))) }
        await store.refresh(providerID: "a", force: true)

        let statuses = try await store.refreshForCLI(providerID: nil)

        XCTAssertEqual(statuses, ["a": .cacheHit])
        XCTAssertEqual(runtime.refreshCount, 1)
    }

    func testJoinsAReadInProgressAndReturnsAfterPublication() async throws {
        let runtime = runtime("codex@12345678")
        let id = runtime.provider.id
        let held = HeldResponse()
        let latest = snapshot(runtime.provider, at: now)
        runtime.answer = { _ in
            await held.hold()
            return .success(latest)
        }
        let defaults = isolatedDefaults()
        let store = WidgetDataStore.forTesting([runtime], defaults: defaults, now: { self.now })
        store.snapshots[id] = snapshot(runtime.provider, at: now - 10)
        let manual = Task { await store.refresh(providerID: id, force: true) }
        await held.waitUntilHeld()
        let join = Task {
            let statuses = try await store.refreshForCLI(providerID: id.uppercased())
            XCTAssertEqual(statuses, [id: .refreshed])
            XCTAssertEqual(ProviderSnapshotCache(userDefaults: defaults).load()[id], latest)
        }
        for _ in 0..<20 { await Task.yield() }
        await held.release()
        try await join.value
        _ = await manual.value
        XCTAssertEqual(runtime.refreshCount, 1)
    }

    func testUnknownTokenDoesNotRefreshAnything() async throws {
        let runtime = runtime("a")
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults())
        do {
            _ = try await store.refreshForCLI(providerID: "unknown")
            XCTFail("Expected an unknown provider")
        } catch UsageReaderError.unknownProvider(let token) {
            XCTAssertEqual(token, "unknown")
        }
        XCTAssertEqual(runtime.refreshCount, 0)
    }

    func testListenerAcknowledgesBeforeWorkAndReportsManualAccountsWithoutFetchingThem() async throws {
        let automatic = runtime("a")
        let manual = runtime("b", kind: .antigravity)
        let store = WidgetDataStore.forTesting([automatic, manual], defaults: isolatedDefaults(), now: { self.now })
        let channel = RequestChannel()
        channel.listen(store: store)
        let id = UUID()
        channel.receive?(.accepted(UUID()))
        channel.receive?(.request(id, providerID: nil))
        XCTAssertEqual(channel.sent, [.accepted(id)])

        try await waitUntil { channel.sent.count == 2 }
        XCTAssertEqual(channel.sent, [.accepted(id), .done(id, ["a": .refreshed, "b": .manualOnly])])
        XCTAssertEqual([automatic.refreshCount, manual.refreshCount], [1, 0])
    }

    private func runtime(_ id: String, kind: ProviderKind = .codex) -> StubRuntime {
        let provider = Provider(id: id, kind: kind)
        return StubRuntime(provider: provider, descriptors: [], snapshot: snapshot(provider, at: now))
    }

    private func snapshot(_ provider: Provider, at date: Date) -> ProviderSnapshot {
        ProviderSnapshot(provider: provider, plan: nil, lines: [], refreshedAt: date)
    }
}

@MainActor
private final class RequestChannel: CLIRefreshTransport {
    var receive: (@MainActor (CLIRefreshMessage) -> Void)?
    var sent: [CLIRefreshMessage] = []

    func observe(_ receive: @escaping @MainActor (CLIRefreshMessage) -> Void) { self.receive = receive }
    func post(_ message: CLIRefreshMessage) { sent.append(message) }
}
