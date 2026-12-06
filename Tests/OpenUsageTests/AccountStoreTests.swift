import XCTest
@testable import OpenUsage

@MainActor
final class AccountStoreTests: XCTestCase {
    func testAnAddedOrRenamedAccountAlwaysHasANameTheDashboardShows() {
        let store = AccountStore(defaults: isolatedDefaults(), vault: InMemoryCredentialVault())
        let blank = store.add(kind: .openrouter, label: "  ", credential: .apiKey("first"))
        let bare = store.add(kind: .zai, label: "z.ai", credential: .apiKey("second"))

        XCTAssertEqual(store.accounts.map(\.label), ["OpenRouter Account", "Z.ai Account"])

        store.rename(blank.id, to: "Work")
        store.rename(bare.id, to: "")
        XCTAssertEqual(store.accounts.map(\.label), ["Work", "Z.ai Account"])
        store.rename(blank.id, to: "OpenRouter")
        XCTAssertEqual(store.accounts.map(\.label), ["OpenRouter Account", "Z.ai Account"])
        XCTAssertEqual(
            store.accounts.map { Provider(id: $0.cardID, kind: $0.kind, accountLabel: $0.label).labelBesideName },
            ["OpenRouter Account", "Z.ai Account"]
        )
    }

    func testTheDefaultNameIsStoredInEnglishAndTranslatedOnlyWhenShown() throws {
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let account = store.add(kind: .claude, label: "", credential: .apiKey("key"))
        let renaming = AccountRenameStore(accounts: store)
        renaming.begin(account.cardID)
        XCTAssertEqual(renaming.draft, "Claude Account")
        renaming.commit()

        let saved = try JSONDecoder().decode([Account].self, from: XCTUnwrap(defaults.data(forKey: AccountStore.storageKey)))
        XCTAssertEqual(saved.map(\.label), ["Claude Account"], "the stored name doesn't depend on the app's language")
        XCTAssertEqual(AccountProviderRuntime.provider(for: account).labelBesideName, "Claude Account")
        XCTAssertEqual(ProviderKind.claude.accountName("Work"), "Work", "a name the user chose is never translated")
        // LocalizationCatalogTests reads the same "%@ Account" entry in Simplified Chinese.
    }

    func testAStoredAccountWithoutANameTheDashboardShowsIsNamedOnLoad() throws {
        let defaults = isolatedDefaults()
        let stored = [
            Account(kind: .openrouter, label: "", addedAt: Date(timeIntervalSince1970: 1)),
            Account(kind: .openrouter, label: "OpenRouter", addedAt: Date(timeIntervalSince1970: 2)),
            Account(kind: .claude, label: "Work", addedAt: Date(timeIntervalSince1970: 3))
        ]
        defaults.set(try JSONEncoder().encode(stored), forKey: AccountStore.storageKey)

        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())

        XCTAssertEqual(store.accounts.map(\.id), stored.map(\.id))
        XCTAssertEqual(store.accounts.map(\.label), ["OpenRouter Account", "OpenRouter Account", "Work"])
        let saved = try JSONDecoder().decode([Account].self, from: XCTUnwrap(defaults.data(forKey: AccountStore.storageKey)))
        XCTAssertEqual(saved.map(\.label), ["OpenRouter Account", "OpenRouter Account", "Work"], "the names are saved")
    }

    /// Cursor is now Grok Build (#1757): a name 0.8.x saved shows under the new name, and nothing saved is rewritten.
    func testACursorAccountNamedBeforeTheRenameShowsGrokBuildAndKeepsItsSavedName() throws {
        let defaults = isolatedDefaults()
        let stored = [
            Account(kind: .cursor, label: "Cursor Account", addedAt: Date(timeIntervalSince1970: 1)),
            Account(kind: .cursor, label: "Grok Build", addedAt: Date(timeIntervalSince1970: 2)),
            Account(kind: .cursor, label: "Cursor", addedAt: Date(timeIntervalSince1970: 3)),
            Account(kind: .claude, label: "Claude Account", addedAt: Date(timeIntervalSince1970: 4))
        ]
        let saved = try JSONEncoder().encode(stored)
        defaults.set(saved, forKey: AccountStore.storageKey)

        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())

        XCTAssertEqual(store.accounts.map(\.label), ["Cursor Account", "Grok Build", "Cursor", "Claude Account"])
        XCTAssertEqual(defaults.data(forKey: AccountStore.storageKey), saved, "nothing saved is rewritten")
        XCTAssertEqual(store.accounts.map { AccountProviderRuntime.provider(for: $0).fullName },
                       ["Grok Build · Grok Build Account", "Grok Build", "Grok Build · Cursor", "Claude · Claude Account"])
        let renaming = AccountRenameStore(accounts: store)
        renaming.begin(store.accounts[0].cardID)
        XCTAssertEqual(renaming.draft, "Grok Build Account")
    }

    func testANewAccountNeverTakesTheCardIDOfOneAlreadyAdded() throws {
        var ids = [
            "1A2B3C4D-0000-4000-8000-000000000001", "1A2B3C4D-0000-4000-8000-000000000002",
            "5E6F7A8B-0000-4000-8000-000000000003", "1A2B3C4D-0000-4000-8000-000000000004",
            "9C0D1E2F-0000-4000-8000-000000000005"
        ].compactMap(UUID.init(uuidString:))
        let store = AccountStore(
            defaults: isolatedDefaults(), vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault(), makeID: { ids.removeFirst() }
        )
        let hub = CLIProxyHub(url: URL(string: "http://mini.local:8317")!)
        try store.addHub(hub, key: "mgmt-key")

        store.add(kind: .claude, label: "Work", credential: .apiKey("work"))
        store.add(kind: .claude, label: "Home", credential: .apiKey("home"))
        try store.mirror([
            HubLogin(id: "a", authIndex: "index-a", provider: "claude", label: "Hub", isOAuth: true, isDisabled: false, chatGPTAccountID: nil)
        ], from: hub.id)

        XCTAssertEqual(
            store.accounts.map(\.cardID), ["claude@1a2b3c4d", "claude@5e6f7a8b", "claude@9c0d1e2f"],
            "an id whose first 8 hex digits an added account of the kind already has is drawn again"
        )
    }

    func testAnEntryThisBuildCannotReadStaysStoredThroughAddRenameAndRemove() throws {
        let defaults = isolatedDefaults()
        defaults.set(StoredAccountList.data, forKey: AccountStore.storageKey)
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let futureEntry = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(StoredAccountList.futureEntry.utf8)) as? NSDictionary)
        func storedList() throws -> NSArray {
            try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(defaults.data(forKey: AccountStore.storageKey))) as? NSArray)
        }

        XCTAssertEqual(store.accounts, [StoredAccountList.claude])
        let added = store.add(kind: .codex, label: "Home", credential: .apiKey("key"))
        XCTAssertTrue(try storedList().contains(futureEntry), "kept through an add")
        store.rename(StoredAccountList.claude.id, to: "Renamed")
        XCTAssertTrue(try storedList().contains(futureEntry), "kept through a rename")
        store.remove(added.id)
        XCTAssertTrue(try storedList().contains(futureEntry), "kept through a remove")

        XCTAssertEqual(try storedList().count, 2, "the renamed account and the kept entry")
        XCTAssertEqual(AccountStore(defaults: defaults, vault: InMemoryCredentialVault()).accounts.map(\.label), ["Renamed"])
    }

    func testRemovingAHubRemovesItsHiddenAntigravityAccountsOnly() throws {
        let hub = CLIProxyHub(url: URL(string: "http://mini.local:8317")!)
        let onHubID = UUID(uuidString: "A6A6A6A6-0000-4000-8000-000000000001")!
        let directID = UUID(uuidString: "A6A6A6A6-0000-4000-8000-000000000002")!
        let link = #"{"hubID":"\#(hub.id.uuidString)","hubURL":"http://mini.local:8317","loginID":"g","authIndex":"i"}"#
        let defaults = isolatedDefaults()
        defaults.set(Data(("""
        [{"id":"8AD3B217-0000-4000-8000-000000000000","kind":"claude","label":"Work","addedAt":0},
        {"id":"\(onHubID.uuidString)","kind":"antigravity","label":"Hub","addedAt":1,"hub":\(link)},
        {"id":"\(directID.uuidString)","kind":"antigravity","label":"Google","addedAt":2}]
        """).utf8), forKey: AccountStore.storageKey)
        let vault = InMemoryCredentialVault()
        let signIn = AccountCredential.oauth(OAuthTokens(accessToken: "google-access", refreshToken: "google-refresh"))
        try vault.save(.oauth(OAuthTokens(accessToken: "$TOKEN$")), for: onHubID)
        try vault.save(signIn, for: directID)
        let store = AccountStore(defaults: defaults, vault: vault, hubKeys: InMemoryHubKeyVault())
        try store.addHub(hub, key: "mgmt-key")

        XCTAssertEqual(store.accounts.map(\.kind), [.claude, .antigravity])
        XCTAssertEqual(store.accounts.last?.id, directID)
        store.removeHub(hub.id)

        XCTAssertEqual(store.accounts.map(\.kind), [.claude, .antigravity])
        XCTAssertNil(try vault.load(onHubID))
        XCTAssertEqual(try vault.load(directID), signIn)
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(defaults.data(forKey: AccountStore.storageKey))) as? [[String: Any]])
        XCTAssertEqual(stored.map { $0["id"] as? String }, [StoredAccountList.claude.id.uuidString, directID.uuidString])
    }
}
