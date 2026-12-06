import Foundation
import XCTest
@testable import OpenUsage

/// A CLIProxyAPI hub's login list mirrored as accounts: what is read from the listing, and how the
/// mirror follows the hub.
@MainActor
final class CLIProxyHubTests: XCTestCase {
    func testAntigravityAndCursorNeedDirectSignIn() throws {
        let providers = ["antigravity", "devin", "xai", "cursor", "gemini"]
        let body = #"{"files":["# + providers.map { #"{"id":"\#($0)","auth_index":"\#($0)-index","provider":"\#($0)","account_type":"oauth"}"# }
            .joined(separator: ",") + "]}"
        let logins = try HubLogin.listing(from: Data(body.utf8))
        XCTAssertEqual(logins.map(\.kind), [nil, .devin, .grok, nil, nil], "Antigravity requires a private CLI profile and Cursor requires a session")
    }

    func testAnAPIKeyEntryOrAnUncallableEntryIsNotMirrored() throws {
        let body = #"{"files":[{"id":"a","auth_index":"1","provider":"claude","account_type":"api_key"},{"id":"b","provider":"codex"},{"id":"c","auth_index":"3","provider":"codex"}]}"#
        let logins = try HubLogin.listing(from: Data(body.utf8))
        XCTAssertEqual(logins.map(\.kind), [nil, .codex, .codex])
        XCTAssertNil(logins[1].authIndex)
        let (store, _) = try makeHubStore(logins: logins)
        XCTAssertEqual(store.accounts.map(\.hub?.loginID), ["c"], "an entry without an auth index can't be called")
        XCTAssertThrowsError(try HubLogin.listing(from: Data("<html>".utf8)))
    }

    func testAddAccountOffersTheHubLast() {
        XCTAssertEqual(AddAccountChoice.all, ProviderKind.allCases.map(AddAccountChoice.provider) + [.cliproxyHub])
    }

    func testTheHubAddressIsCleanedFromWhatTheUserPastes() {
        let cases: [(String, String?)] = [
            ("127.0.0.1:8317", "https://127.0.0.1:8317"),
            ("hub.example.com", "https://hub.example.com"),
            (" http://mini.local:8317/ ", "http://mini.local:8317"),
            ("http://192.168.1.20:8317/management.html#/usage", "http://192.168.1.20:8317"),
            ("https://hub.example.com/v0/management?x=1", "https://hub.example.com"),
            ("https://hub.example.com/cpa/v1", "https://hub.example.com/cpa"),
            ("ftp://hub", nil),
            ("", nil)
        ]
        for (input, expected) in cases {
            XCTAssertEqual(CLIProxyHub.baseURL(from: input)?.absoluteString, expected, input)
        }
        XCTAssertEqual(CLIProxyHub.host(of: URL(string: "http://mini.local:8317")!), "mini.local:8317")
    }

    func testConnectingMirrorsEverySupportedLoginAsAnOrdinaryAccount() throws {
        let (store, hub) = try makeHubStore(logins: HubLogin.listing(from: Data(HubFixtures.recordedListing.utf8)))
        let vault = store.credentialVault

        XCTAssertEqual(store.accounts.map(\.kind), [.claude, .claude, .claude, .codex])
        XCTAssertEqual(
            store.accounts.map(\.label), ["alice@example.com", "Claude Account", "notoken@example.com", "codex-user@example.com"],
            "hub order is kept, a login disabled on the hub gets no account, and one without an email gets the default name"
        )
        XCTAssertEqual(store.accounts.first?.hub?.authIndex, "b799da203df01af5")
        XCTAssertTrue(store.accounts.allSatisfy { $0.hub?.hubID == hub.id && $0.hub?.hubURL == hub.url })
        let codex = try XCTUnwrap(store.accounts.first { $0.kind == .codex })
        XCTAssertEqual(
            try vault.load(codex.id),
            .oauth(OAuthTokens(accessToken: "$TOKEN$", extras: ["chatgpt_account_id": "acct-dummy-0001"])),
            "the hub's token never reaches the Mac, and nothing is there to refresh"
        )
        XCTAssertEqual(try store.hubKeys.load(hub.id), HubKey(key: "mgmt-key", url: hub.url))
        XCTAssertNil(try vault.load(hub.id), "the management key isn't kept with the accounts' sign-ins")
    }

    func testMirroringTheSameListingTwiceChangesNothing() throws {
        let logins = try HubLogin.listing(from: Data(HubFixtures.recordedListing.utf8))
        let (store, hub) = try makeHubStore(logins: logins)
        let vault = store.credentialVault
        let accounts = store.accounts
        let credentials = try accounts.map { try vault.load($0.id) }
        var changes = 0
        store.didChange = { changes += 1 }

        try store.mirror(logins, from: hub.id)
        try store.mirror(logins, from: hub.id)

        XCTAssertEqual(changes, 0)
        XCTAssertEqual(store.accounts, accounts)
        XCTAssertEqual(try store.accounts.map { try vault.load($0.id) }, credentials)
    }

    func testTheMirrorFollowsLoginsAddedRemovedRenamedAndDisabledOnTheHub() throws {
        let (store, hub) = try makeHubStore()
        let vault = store.credentialVault
        try store.add(kind: .claude, label: "Direct", credential: .oauth(OAuthTokens(accessToken: "direct")))
        try store.mirror([HubFixtures.login("a", "claude"), HubFixtures.login("b", "codex"), HubFixtures.login("c", "claude")], from: hub.id)
        let a = try XCTUnwrap(store.accounts.first { $0.hub?.loginID == "a" })
        let b = try XCTUnwrap(store.accounts.first { $0.hub?.loginID == "b" })
        let c = try XCTUnwrap(store.accounts.first { $0.hub?.loginID == "c" })
        store.rename(c.id, to: "Renamed Here")

        let next = [HubFixtures.login("b", "codex", index: "moved"), HubFixtures.login("c", "claude", disabled: true), HubFixtures.login("d", "claude")]
        try store.mirror(next, from: hub.id)
        XCTAssertEqual(store.accounts.map(\.label), ["Direct", "b", "d"], "gone and disabled logins disappear, and a new one is added last")
        XCTAssertEqual(store.accounts.first { $0.id == b.id }?.hub?.authIndex, "moved", "a renamed hub file is relinked, not re-added")
        XCTAssertEqual(try [a, c].map { try vault.load($0.id) }, [nil, nil], "the gone and disabled logins' credentials are deleted")

        try store.mirror([HubFixtures.login("b", "codex", index: "moved"), HubFixtures.login("c", "claude"), HubFixtures.login("d", "claude")], from: hub.id)
        XCTAssertEqual(store.accounts.map(\.label), ["Direct", "b", "d", "c"], "a login enabled again comes back as a new account, last")
        XCTAssertNotEqual(store.accounts.last?.id, c.id)
    }

    func testRemovingTheHubRemovesItsAccountsAndKeyOnly() throws {
        let defaults = isolatedDefaults()
        let (store, hub) = try makeHubStore(defaults: defaults)
        let vault = store.credentialVault
        let direct = try store.add(kind: .codex, label: "Direct", credential: .oauth(OAuthTokens(accessToken: "direct")))
        try store.mirror([HubFixtures.login("a", "claude"), HubFixtures.login("b", "codex")], from: hub.id)
        let mirrored = store.accounts(onHub: hub.id)
        XCTAssertEqual(mirrored.count, 2)

        try store.removeHub(hub.id)

        XCTAssertEqual(store.accounts.map(\.id), [direct.id])
        XCTAssertTrue(store.hubs.isEmpty)
        XCTAssertEqual(try (mirrored + [direct]).map { try vault.load($0.id) }, [nil, nil, .oauth(OAuthTokens(accessToken: "direct"))])
        XCTAssertNil(try store.hubKeys.load(hub.id))
        XCTAssertTrue(AccountStore(defaults: defaults, vault: vault).hubs.isEmpty, "the removal is saved")
    }

    func testAHubAndItsAccountsSurviveARelaunch() throws {
        let defaults = isolatedDefaults()
        let (store, hub) = try makeHubStore(defaults: defaults, logins: [HubFixtures.login("a", "claude")])

        let relaunched = AccountStore(defaults: defaults, vault: store.credentialVault)

        XCTAssertEqual(relaunched.hubs, [hub])
        XCTAssertEqual(relaunched.accounts.map(\.hub), store.accounts.map(\.hub))
    }

    func testALoginOnAHubIsNeverADuplicateOfADirectSignIn() throws {
        let (store, _) = try makeHubStore(logins: [HubFixtures.login("a", "claude")])
        let mirrored = try XCTUnwrap(store.accounts.first)
        try store.credentialVault.update(.oauth(OAuthTokens(accessToken: "$TOKEN$", extras: [OAuthTokens.identityKey: "acct/org"])), for: mirrored.id)

        let direct = AccountCredential.oauth(OAuthTokens(accessToken: "real", extras: [OAuthTokens.identityKey: "acct/org"]))
        XCTAssertNoThrow(try store.checkForDuplicate(direct, kind: .claude, organization: nil), "the same login signed in directly shows twice")
    }

    func testTwoHubsConnectSyncAndRemoveIndependently() async throws {
        let store = makeAccountStore()
        let listings = [
            "mac-mini.local": HubFixtures.listing([HubFixtures.login("mini-0", "claude"), HubFixtures.login("mini-1", "codex"), HubFixtures.login("mini-2", "cursor")]),
            "hub.example.com": HubFixtures.listing([HubFixtures.login("office-0", "claude"), HubFixtures.login("office-1", "devin")])
        ]
        let http = RoutingHTTPClient { request in .json(listings[request.url.host() ?? ""] ?? #"{"files":[]}"#) }
        let sync = CLIProxyHubSync(accounts: store, http: http)

        try await sync.connect(url: "http://mac-mini.local:8317", key: "key-a")
        try await sync.connect(url: "https://hub.example.com", key: "key-b")

        XCTAssertEqual(store.hubs.count, 2)
        let (mini, office) = (store.hubs[0], store.hubs[1])
        XCTAssertEqual(store.accounts(onHub: mini.id).map(\.kind), [.claude, .codex])
        XCTAssertEqual(store.accounts(onHub: office.id).map(\.kind), [.claude, .devin])
        XCTAssertEqual(sync.status(of: mini.id), .synced(unsupported: 1))
        XCTAssertEqual(sync.status(of: office.id), .synced(unsupported: 0))
        XCTAssertEqual(try store.hubKeys.load(mini.id)?.key, "key-a")
        XCTAssertEqual(try store.hubKeys.load(office.id)?.key, "key-b")

        await sync.syncDue(maxAge: 0)
        XCTAssertEqual(store.accounts.count, 4, "reading both hubs again changes nothing")

        try sync.remove(mini.id)
        XCTAssertEqual(store.hubs.map(\.id), [office.id])
        XCTAssertEqual(store.accounts.map(\.kind), [.claude, .devin], "only the removed hub's accounts go")
        XCTAssertNil(try store.hubKeys.load(mini.id))
        XCTAssertEqual(try store.hubKeys.load(office.id)?.key, "key-b")
    }
}
