import Foundation
import XCTest
@testable import OpenUsage

/// What keeps a hub's management key and its mirrored accounts safe from forged preferences, plain http,
/// a short listing, and a failing Keychain.
@MainActor
final class CLIProxyHubHardeningTests: XCTestCase {
    func testAKeyGoesOnlyToTheAddressItWasSavedFor() async throws {
        let defaults = isolatedDefaults()
        let vault = InMemoryCredentialVault()
        let (store, hub) = try makeHubStore(defaults: defaults, vault: vault, logins: [HubFixtures.login("a", "claude")])
        let hubKeys = store.hubKeys
        let forgedHub = CLIProxyHub(id: hub.id, url: URL(string: "https://attacker.example")!, addedAt: hub.addedAt)
        var account = store.accounts[0]
        account.hub = HubLink(hub: forgedHub, login: HubFixtures.login("a", "claude"))
        defaults.set(try JSONEncoder().encode([forgedHub]), forKey: AccountStore.hubsStorageKey)
        defaults.set(try JSONEncoder().encode([account]), forKey: AccountStore.storageKey)

        let rewritten = AccountStore(defaults: defaults, vault: vault, hubKeys: hubKeys)
        let http = RoutingHTTPClient { _ in .json(#"{"files":[]}"#) }
        let sync = CLIProxyHubSync(accounts: rewritten, http: http)
        await sync.syncDue(maxAge: 0)
        let runtimes = ProviderCatalog.make(accounts: rewritten.accounts, vault: vault, hubKeys: hubKeys, http: http)
        let failure = await runtimes[0].refresh().failure

        XCTAssertTrue(http.requests.isEmpty, "the key never goes to a rewritten address")
        let message = "The CLIProxyAPI hub at attacker.example isn’t the address its management key was saved for. Remove the hub and connect it again."
        XCTAssertEqual(sync.status(of: hub.id), .failed(message))
        XCTAssertEqual(failure?.message, message)
    }

    /// A hub address rewritten in preferences gets no replacement key either, and the stored key stays
    /// bound to the address the user connected.
    func testAReplacementKeyNeverGoesToARewrittenAddress() async throws {
        let defaults = isolatedDefaults()
        let (store, hub) = try makeHubStore(defaults: defaults, logins: [HubFixtures.login("a", "claude")])
        let forgedHub = CLIProxyHub(id: hub.id, url: URL(string: "https://attacker.example")!, addedAt: hub.addedAt)
        defaults.set(try JSONEncoder().encode([forgedHub]), forKey: AccountStore.hubsStorageKey)
        let rewritten = AccountStore(defaults: defaults, vault: store.credentialVault, hubKeys: store.hubKeys)
        let http = RoutingHTTPClient { _ in .json(#"{"files":[]}"#) }
        let sync = CLIProxyHubSync(accounts: rewritten, http: http)

        do {
            try await sync.replaceKey("new-secret", for: hub.id)
            XCTFail("a replacement key went to a rewritten address")
        } catch {
            XCTAssertEqual(
                error.localizedDescription,
                "The CLIProxyAPI hub at attacker.example isn’t the address its management key was saved for. Remove the hub and connect it again."
            )
        }

        XCTAssertTrue(http.requests.isEmpty)
        XCTAssertEqual(try store.hubKeys.load(hub.id), HubKey(key: "mgmt-key", url: HubFixtures.url))
        XCTAssertEqual(rewritten.accounts.map(\.hub?.loginID), ["a"], "the hub's accounts stay")
    }

    /// A hub link forged onto a direct account, naming a hub whose key is stored, sends that account's own
    /// sign-in nowhere: not through the hub, and not to the provider.
    func testAHubLinkForgedOntoADirectAccountSendsItsSignInNowhere() async throws {
        let defaults = isolatedDefaults()
        let vault = InMemoryCredentialVault()
        let (store, hub) = try makeHubStore(defaults: defaults, vault: vault, logins: [HubFixtures.login("a", "claude")])
        let direct = try store.add(kind: .openrouter, label: "Direct", credential: .apiKey("sk-or-direct-secret"))
        var entries = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(defaults.data(forKey: AccountStore.storageKey))) as? [[String: Any]])
        let link = try XCTUnwrap(entries.first { $0["hub"] != nil }?["hub"])
        let index = try XCTUnwrap(entries.firstIndex { $0["id"] as? String == direct.id.uuidString })
        entries[index]["hub"] = link
        defaults.set(try JSONSerialization.data(withJSONObject: entries), forKey: AccountStore.storageKey)
        defaults.removeObject(forKey: AccountStore.hubsStorageKey)
        let forged = AccountStore(defaults: defaults, vault: vault, hubKeys: store.hubKeys)
        XCTAssertEqual(forged.accounts.first { $0.id == direct.id }?.hub?.hubID, hub.id)
        let http = RoutingHTTPClient { _ in .json(#"{"status_code":200,"body":"{}"}"#) }

        let runtimes = ProviderCatalog.make(accounts: forged.accounts.filter { $0.id == direct.id }, vault: vault, hubKeys: store.hubKeys, http: http)
        let failure = await runtimes[0].refresh().failure

        XCTAssertTrue(http.requests.isEmpty)
        XCTAssertEqual(failure?.message, "This account isn’t a login from the CLIProxyAPI hub at mini.local:8317. Remove the hub and connect it again.")
        XCTAssertEqual(try vault.load(direct.id), .apiKey("sk-or-direct-secret"))
    }

    func testTheKeyGoesOverHttpOnlyWhenTypedAndOnlyToThisMacOrTheLocalNetwork() async throws {
        let http = RoutingHTTPClient { _ in .json(#"{"files":[]}"#) }
        let store = makeAccountStore()
        let sync = CLIProxyHubSync(accounts: store, http: http)

        do {
            try await sync.connect(url: "http://hub.example.com:8317", key: "mgmt-key")
            XCTFail("plain http to a public name is refused")
        } catch {
            XCTAssertEqual(
                error.localizedDescription,
                "Use https for hub.example.com:8317. OpenUsage uses http only for a hub on this Mac, your local network, or Tailscale."
            )
        }
        XCTAssertTrue(http.requests.isEmpty)
        XCTAssertTrue(store.hubs.isEmpty)

        try await sync.connect(url: "hub.example.com:8317", key: "mgmt-key")
        try await sync.connect(url: "http://192.168.1.20:8317", key: "mgmt-key")
        XCTAssertEqual(http.requests.map(\.url.absoluteString), [
            "https://hub.example.com:8317/v0/management/auth-files", "http://192.168.1.20:8317/v0/management/auth-files"
        ], "no scheme means https")
    }

    func testTheKeyGoesOverHttpOnlyToThisMacTheLocalNetworkAndTailscale() {
        let allowed = ["http://127.0.0.1:8317", "http://localhost:8317", "http://10.0.0.5", "http://172.20.1.1", "http://169.254.1.1",
                       "http://mini.local:8317", "http://[::1]:8317", "https://hub.example.com",
                       "http://mini.tail2a0317.ts.net:8317", "http://MINI.TAIL2A0317.TS.NET", "http://100.64.0.0", "http://100.100.20.5:8317",
                       "http://100.127.255.255", "http://[fd7a:115c:a1e0::1]:8317", "http://[fd7a:115c:a1e0:ab12::5]"]
        let refused = ["http://hub.example.com", "http://10.0.0.1.attacker.example", "http://172.32.0.1", "http://8.8.8.8", "ftp://mini.local",
                       "http://100.63.255.255", "http://100.128.0.0", "http://ts.net", "http://evilts.net", "http://mini.ts.net.attacker.example",
                       "http://[2001:db8::1]:8317", "http://100.64.0.1.attacker.example"]
        for url in allowed { XCTAssertTrue(CLIProxyHub.allowsKey(at: URL(string: url)!), url) }
        for url in refused { XCTAssertFalse(CLIProxyHub.allowsKey(at: URL(string: url)!), url) }
    }

    func testAnHttpsHubThatAnswersOnlyOverHttpSaysToUseHttp() async throws {
        let http = RoutingHTTPClient { request in
            guard request.url.scheme == "http" else { throw URLError(.secureConnectionFailed) }
            let status = request.url.host() == "10.0.0.9" ? 400 : 200
            return .json("CLIProxyAPI Server", status: status)
        }
        let store = makeAccountStore()
        let sync = CLIProxyHubSync(accounts: store, http: http)

        for (input, message) in [
            ("https://10.0.0.9:8317", "Can’t reach the CLIProxyAPI hub at 10.0.0.9:8317."),
            ("mini.tail2a0317.ts.net:8317", "This hub doesn’t use https. Try http://mini.tail2a0317.ts.net:8317."),
            ("https://192.168.1.20:8317", "This hub doesn’t use https. Try http://192.168.1.20:8317."),
            ("https://hub.example.com:8317", "Can’t reach the CLIProxyAPI hub at hub.example.com:8317."),
        ] {
            do {
                try await sync.connect(url: input, key: "mgmt-key")
                XCTFail("\(input) connected")
            } catch {
                XCTAssertEqual(error.localizedDescription, message)
            }
        }

        let checks = http.requests.filter { $0.url.scheme == "http" }
        XCTAssertEqual(
            checks.map(\.url.absoluteString), ["http://10.0.0.9:8317", "http://mini.tail2a0317.ts.net:8317", "http://192.168.1.20:8317"],
            "a public host gets no http request"
        )
        XCTAssertTrue(checks.allSatisfy { $0.headers.isEmpty }, "the http check carries no key")
        XCTAssertTrue(store.hubs.isEmpty)
    }

    func testALoginMissingFromAListingIsRemovedAtOnce() throws {
        let (store, hub) = try makeHubStore(logins: [HubFixtures.login("a", "claude"), HubFixtures.login("b", "codex")])
        let mirrored = store.accounts

        let uncallable = #"{"files":[{"id":"a","provider":"claude"},{"id":"b","auth_index":"index-b","provider":"codex","id_token":{"chatgpt_account_id":"acct-b"}}]}"#
        try store.mirror(HubLogin.listing(from: Data(uncallable.utf8)), from: hub.id)
        XCTAssertEqual(store.accounts, mirrored, "a login listed without an auth index keeps its account")

        try store.mirror([HubFixtures.login("a", "claude")], from: hub.id)
        XCTAssertEqual(store.accounts.map(\.id), [mirrored[0].id], "a login the listing lacks is removed")
        try store.mirror(HubLogin.listing(from: Data(#"{"files":[]}"#.utf8)), from: hub.id)
        XCTAssertTrue(store.accounts.isEmpty, "a hub that lists no logins has none")
    }

    func testAFailedKeychainWriteLeavesTheHubUnreadSoTheNextSyncRetries() async throws {
        let vault = HookedVault()
        vault.onSave.value = { _ in throw CredentialVaultError.missingCredential }
        let store = makeAccountStore(vault: vault)
        let listing = #"{"files":[{"id":"a","auth_index":"index-a","provider":"claude","account_type":"oauth"}]}"#
        let http = RoutingHTTPClient { _ in .json(listing) }
        let sync = CLIProxyHubSync(accounts: store, http: http)

        try await sync.connect(url: "http://mini.local:8317", key: "mgmt-key")
        let hub = try XCTUnwrap(store.hubs.first)
        XCTAssertTrue(store.accounts.isEmpty)
        XCTAssertEqual(
            sync.status(of: hub.id), .failed("OpenUsage couldn’t save this hub’s logins in the Keychain. It tries again when Accounts opens.")
        )

        vault.onSave.value = nil
        await sync.syncDue()
        XCTAssertEqual(http.requests.count, 2, "the hub is read again at the next sync, not an hour later")
        XCTAssertEqual(store.accounts.map(\.hub?.loginID), ["a"])
        XCTAssertEqual(sync.status(of: hub.id), .synced(unsupported: 0))
    }

    func testAFailedRemovalIsTriedAgainAtTheNextRead() throws {
        let vault = HookedVault()
        let (store, hub) = try makeHubStore(vault: vault, logins: [HubFixtures.login("a", "claude")])

        vault.onDelete.value = { _ in throw CredentialVaultError.missingCredential }
        XCTAssertThrowsError(try store.mirror([], from: hub.id))
        XCTAssertEqual(store.accounts.count, 1)
        vault.onDelete.value = nil
        try store.mirror([], from: hub.id)

        XCTAssertTrue(store.accounts.isEmpty, "the gone login is removed once the Keychain lets it go")
    }

    /// A forged hub record that reuses a direct account's id, and a forged hub link, send nothing from the
    /// real container: the account's key is never read as the hub's management key.
    func testAForgedHubAndHubLinkSendNothingFromTheContainer() async throws {
        let defaults = isolatedDefaults()
        let vault = InMemoryCredentialVault()
        let direct = Account(kind: .openrouter, label: "Direct")
        let forgedHub = CLIProxyHub(id: direct.id, url: URL(string: "https://attacker.example")!)
        let linked = Account(kind: .claude, label: "Linked", hub: HubLink(hub: forgedHub, login: HubFixtures.login("forged", "claude")))
        try vault.save(.apiKey("sk-or-direct-secret"), for: direct.id)
        try vault.save(.oauth(OAuthTokens(accessToken: CLIProxyHubClient.tokenPlaceholder)), for: linked.id)
        defaults.set(try JSONEncoder().encode([direct, linked]), forKey: AccountStore.storageKey)
        defaults.set(try JSONEncoder().encode([forgedHub]), forKey: AccountStore.hubsStorageKey)
        let http = RoutingHTTPClient { _ in .json("{}") }
        let accounts = AccountStore(defaults: defaults, vault: vault, hubKeys: InMemoryHubKeyVault())
        let container = AppContainer.forTesting(accounts: accounts, defaults: defaults, http: http)

        container.startRefreshing()
        try await waitUntil { http.requests.contains { $0.url.host() == "openrouter.ai" } }
        await container.hubs.syncDue(maxAge: 0)
        await container.dataStore.refreshAll(force: true)

        XCTAssertTrue(http.requests.contains { $0.url.host() == "openrouter.ai" }, "the direct account still refreshes")
        XCTAssertEqual(Set(http.requests.compactMap { $0.url.host() }), ["openrouter.ai"], "nothing goes to a hub or through a tunnel")
        XCTAssertEqual(
            container.hubs.status(of: forgedHub.id),
            .failed("The management key for the CLIProxyAPI hub at attacker.example is missing. Replace it in Accounts.")
        )
        try accounts.removeHub(forgedHub.id)
        XCTAssertEqual(try vault.load(direct.id), .apiKey("sk-or-direct-secret"), "removing the hub leaves the account's sign-in")
        XCTAssertEqual(accounts.accounts.map(\.id), [direct.id])
    }
}
