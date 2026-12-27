import Foundation
import XCTest
@testable import OpenUsage

/// Change Address moves a hub to where it answers now and keeps everything set up for its accounts.
@MainActor
final class CLIProxyHubAddressTests: XCTestCase {
    nonisolated private static let logins = [HubFixtures.login("a", "claude"), HubFixtures.login("b", "claude"), HubFixtures.login("c", "codex")]
    private let newURL = URL(string: "http://mini.tail1234.ts.net:8317")!

    func testAMovedHubKeepsItsAccountsAndTheirSettings() async throws {
        let defaults = isolatedDefaults()
        let http = RoutingHTTPClient { request in
            guard request.url.host() == "mini.tail1234.ts.net" else { throw URLError(.cannotFindHost) }
            return try Self.answer(request)
        }
        let (store, hub) = try makeHubStore(defaults: defaults, logins: Self.logins)
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, http: http)
        let (first, second) = (store.accounts[0], store.accounts[1])
        store.rename(first.id, to: "Team")
        store.setEnabled(false, for: store.accounts[2].id)
        let metrics = container.layout.orderedSupportedMetrics(for: first.cardID).map(\.id)
        XCTAssertTrue(container.layout.reorderProvider(dragged: second.cardID, target: first.cardID))
        XCTAssertTrue(container.layout.setMetric(metrics[1], shown: false))
        let shown = container.dataStore.accounts(in: container.layout.displayGroups)
        XCTAssertTrue(container.layout.setMenuBar([metrics[0]], shown: false, in: shown))
        await container.hubs.syncDue(maxAge: 0)
        XCTAssertEqual(container.hubs.status(of: hub.id), .failed("Can’t reach the CLIProxyAPI hub at mini.local:8317."))
        let (accounts, layout) = (store.accounts, container.layout.state)

        do {
            try await container.hubs.changeAddress(to: "http://mini.tail9999.ts.net:8317", for: hub.id)
            XCTFail("nothing answers there")
        } catch {}
        XCTAssertEqual(store.hubs, [hub], "an address that doesn’t answer isn’t saved")
        XCTAssertEqual(try store.hubKeys.load(hub.id)?.url, HubFixtures.url)

        try await container.hubs.changeAddress(to: "http://mini.tail1234.ts.net:8317/management.html", for: hub.id)
        try await waitUntil { container.dataStore.snapshots[first.cardID] != nil }

        XCTAssertEqual(container.hubs.status(of: hub.id), .synced(unsupported: 0))
        XCTAssertNil(container.dataStore.problem(for: first.cardID), "usage reads go to the new address")
        XCTAssertEqual(try store.hubKeys.load(hub.id), HubKey(key: "mgmt-key", url: newURL))
        XCTAssertEqual(container.layout.state, layout)
        let relaunched = AccountStore(defaults: defaults, vault: store.credentialVault, hubKeys: store.hubKeys)
        XCTAssertEqual(relaunched.hubs, [CLIProxyHub(id: hub.id, url: newURL, addedAt: hub.addedAt)])
        XCTAssertEqual(relaunched.accounts.map(\.id), accounts.map(\.id))
        XCTAssertEqual(relaunched.accounts.map(\.label), accounts.map(\.label))
        XCTAssertEqual(relaunched.accounts.map(\.isEnabled), accounts.map(\.isEnabled))
        XCTAssertEqual(relaunched.accounts.map(\.hub?.hubURL), [newURL, newURL, newURL])
    }

    /// The address field starts with the saved address, so saving a rewritten one must not send the key there.
    func testAnAddressRewrittenInPreferencesNeverGetsTheKeyThroughChangeAddress() async throws {
        let defaults = isolatedDefaults()
        let (store, hub) = try makeHubStore(defaults: defaults, logins: Self.logins)
        let forgedHub = CLIProxyHub(id: hub.id, url: URL(string: "https://attacker.example")!, addedAt: hub.addedAt)
        defaults.set(try JSONEncoder().encode([forgedHub]), forKey: AccountStore.hubsStorageKey)
        let rewritten = AccountStore(defaults: defaults, vault: store.credentialVault, hubKeys: store.hubKeys)
        let http = RoutingHTTPClient { _ in .json(HubFixtures.listing(Self.logins)) }

        do {
            try await CLIProxyHubSync(accounts: rewritten, http: http).changeAddress(to: "https://attacker.example", for: hub.id)
            XCTFail("the key went to a rewritten address")
        } catch {}

        XCTAssertTrue(http.requests.isEmpty)
        XCTAssertEqual(try store.hubKeys.load(hub.id)?.url, HubFixtures.url)
    }

    /// A dead or reassigned old address can take seconds to answer. What was already on its way there must not
    /// flag the moved hub, stop its calls, or become its Claude accounts' reading, even when only its path changed.
    func testLateAnswersFromTheOldAddressDoNotReachTheMovedHub() async throws {
        let (started, didStart) = AsyncStream.makeStream(of: Void.self)
        let (released, release) = AsyncStream.makeStream(of: Void.self)
        let http = RoutingHTTPClient { request in
            guard !request.url.path().hasPrefix("/moved/") else { return try Self.answer(request) }
            didStart.yield()
            for await _ in released { break }
            return .json("{}", status: 401)
        }
        let (store, hub) = try makeHubStore(logins: Self.logins)
        let container = AppContainer.forTesting(accounts: store, defaults: isolatedDefaults(), http: http)
        let claude = store.accounts[0].cardID
        let staleRead = Task { await container.dataStore.refresh(providerID: claude, force: true) }
        for await _ in started { break }
        let staleListing = Task { await container.hubs.syncDue(maxAge: 0) }
        await Task.yield()

        try await container.hubs.changeAddress(to: "http://mini.local:8317/moved", for: hub.id)
        release.finish()
        _ = await staleRead.value
        await staleListing.value
        XCTAssertEqual(container.hubs.status(of: hub.id), .synced(unsupported: 0))
        try await waitUntil { container.dataStore.snapshots[claude] != nil || container.dataStore.problem(for: claude) != nil }
        XCTAssertNil(container.dataStore.problem(for: claude))
        await container.hubs.syncDue(maxAge: 0)
        XCTAssertEqual(container.hubs.status(of: hub.id), .synced(unsupported: 0))
    }

    func testAKeyCheckedAtTheOldAddressIsNotSavedForTheMovedHub() async throws {
        let (started, didStart) = AsyncStream.makeStream(of: Void.self)
        let (released, release) = AsyncStream.makeStream(of: Void.self)
        let http = RoutingHTTPClient { request in
            if request.url.host() == "mini.local" {
                didStart.yield()
                for await _ in released { break }
                return .json(#"{"files":[]}"#)
            }
            return try Self.answer(request)
        }
        let (store, hub) = try makeHubStore(logins: Self.logins)
        let sync = CLIProxyHubSync(accounts: store, http: http)
        let replacement = Task { try await sync.replaceKey("other-key", for: hub.id) }
        for await _ in started { break }

        try await sync.changeAddress(to: newURL.absoluteString, for: hub.id)
        release.finish()

        do {
            try await replacement.value
            XCTFail("the key was never checked at the new address")
        } catch {}
        XCTAssertEqual(try store.hubKeys.load(hub.id), HubKey(key: "mgmt-key", url: newURL))
        XCTAssertEqual(store.accounts.count, 3, "the old address's empty list removes nothing")
    }

    /// A login that is also signed in directly shares its usage read with the hub's card.
    func testMovingAHubLeavesTheSameLoginsDirectReadRunning() async throws {
        let (released, release) = AsyncStream.makeStream(of: Void.self)
        let hub = CLIProxyHub(url: HubFixtures.url)
        let link = try XCTUnwrap(HubLink(hub: hub, login: Self.logins[0]))
        let sessions = ClaudeSessions()
        let session = sessions.session(for: "acct/org")
        let read = Task {
            try await session.usage(at: Date(), via: nil) {
                for await _ in released { break }
                try Task.checkCancellation()
                return .json(ProviderFixtures.claudeUsage)
            }
        }
        await Task.yield()

        session.cancelUsage(via: link)
        release.finish()

        let response = try await read.value
        XCTAssertTrue(response.isSuccess)
    }

    /// The hub at its new address: it lists its logins, the last without an auth index, and answers every usage read.
    nonisolated private static func answer(_ request: HTTPRequest) throws -> HTTPResponse {
        guard !request.url.path().hasSuffix("/auth-files") else {
            let unindexed = HubLogin(id: "c", authIndex: nil, provider: "codex", label: "c", isOAuth: true, isDisabled: false, chatGPTAccountID: "acct-c")
            return .json(HubFixtures.listing(logins.dropLast() + [unindexed]))
        }
        let envelope: [String: Any] = ["status_code": 200, "body": ProviderFixtures.claudeUsage]
        return HTTPResponse(statusCode: 200, headers: [:], body: try JSONSerialization.data(withJSONObject: envelope))
    }
}
