import Security
import XCTest
@testable import OpenUsage

@MainActor
final class APIKeyV1FilesTests: XCTestCase {
    func testImportsEachSavedKeyAsAnAccountAndLeavesTheFilesAsTheyWere() async throws {
        let home = try makeHome(openRouter: #"{"apiKey":"sk-or-saved"}"#, zai: #"{"apiKey":"zai-saved"}"#)
        let store = makeAccountStore()
        let defaults = isolatedDefaults()
        let http = acceptingHTTP()

        await APIKeyV1Files.importOnce(into: store, defaults: defaults, home: home, http: http)

        XCTAssertEqual(store.accounts.map(\.kind), [.openrouter, .zai])
        XCTAssertEqual(store.accounts.map(\.label), ["OpenRouter Account", "Z.ai Account"])
        XCTAssertEqual(try store.accounts.map { try store.credentialVault.load($0.id) }, [.apiKey("sk-or-saved"), .apiKey("zai-saved")])
        XCTAssertEqual(try String(contentsOf: home.appending(path: ".config/openusage/openrouter.json"), encoding: .utf8), #"{"apiKey":"sk-or-saved"}"#)
        XCTAssertEqual(try String(contentsOf: home.appending(path: ".config/openusage/zai.json"), encoding: .utf8), #"{"apiKey":"zai-saved"}"#)
    }

    func testSkipsAProviderThatAlreadyHasAnAccount() async throws {
        let home = try makeHome(openRouter: #"{"apiKey":"sk-or-saved"}"#)
        let store = makeAccountStore()
        let existing = try store.add(kind: .openrouter, label: "Work", credential: .apiKey("sk-or-work"))
        let http = acceptingHTTP()

        await APIKeyV1Files.importOnce(into: store, defaults: isolatedDefaults(), home: home, http: http)

        XCTAssertEqual(store.accounts.map(\.id), [existing.id])
        XCTAssertEqual(try store.credentialVault.load(existing.id), .apiKey("sk-or-work"))
        XCTAssertTrue(http.requests.isEmpty, "a provider with an account sends no key check")
    }

    func testAKeyTheProviderRefusesIsCheckedOnceAndNotImported() async throws {
        let cases: [(name: String, home: URL, key: String, answer: HTTPResponse, isKeyCheck: @Sendable (HTTPRequest) -> Bool)] = [
            ("OpenRouter rejects the key", try makeHome(openRouter: #"{"apiKey":"sk-or-revoked"}"#), "sk-or-revoked",
             .status(401), { _ in true }),
            ("Z.ai refuses the key inside an OK response", try makeHome(zai: #"{"apiKey":"zai-expired"}"#), "zai-expired",
             .json(#"{"code":401,"msg":"token expired or incorrect","success":false}"#), { $0.url == ZAIUsageClient.quotaURL })
        ]
        for entry in cases {
            let store = makeAccountStore()
            let defaults = isolatedDefaults()
            let http = RoutingHTTPClient { _ in entry.answer }

            await APIKeyV1Files.importOnce(into: store, defaults: defaults, home: entry.home, http: http)
            await APIKeyV1Files.importOnce(into: store, defaults: defaults, home: entry.home, http: http)

            XCTAssertTrue(store.accounts.isEmpty, entry.name)
            XCTAssertEqual(
                http.requests.filter(entry.isKeyCheck).map { $0.headers["Authorization"] }, ["Bearer \(entry.key)"],
                "\(entry.name): a refused key is checked once"
            )
        }
    }

    func testLeavesAProviderTheUserTurnedOffIn0716Off() async throws {
        let openRouterFile = #"{"apiKey":"sk-or-saved"}"#
        let home = try makeHome(openRouter: openRouterFile, zai: #"{"apiKey":"zai-saved"}"#)
        let store = makeAccountStore()
        let defaults = isolatedDefaults()
        defaults.set(["claude@aaaa1111", "zai"], forKey: "openusage.enabledProviders.v1")
        let http = acceptingHTTP()

        await APIKeyV1Files.importOnce(into: store, defaults: defaults, home: home, http: http)
        await APIKeyV1Files.importOnce(into: store, defaults: defaults, home: home, http: http)

        XCTAssertEqual(store.accounts.map(\.kind), [.zai], "the enabled provider still imports")
        XCTAssertEqual(try store.accounts.map { try store.credentialVault.load($0.id) }, [.apiKey("zai-saved")])
        XCTAssertFalse(http.requests.contains { $0.url.host == "openrouter.ai" }, "a provider the user turned off sends no key check")
        XCTAssertEqual(try String(contentsOf: home.appending(path: ".config/openusage/openrouter.json"), encoding: .utf8), openRouterFile)
    }

    func testLeavesAProviderOnAnOlderDisabledListOff() async throws {
        let home = try makeHome(openRouter: #"{"apiKey":"sk-or-saved"}"#)
        let store = makeAccountStore()
        let defaults = isolatedDefaults()
        defaults.set(["openrouter"], forKey: "openusage.disabledProviders.v1")
        let http = acceptingHTTP()

        await APIKeyV1Files.importOnce(into: store, defaults: defaults, home: home, http: http)

        XCTAssertTrue(store.accounts.isEmpty)
        XCTAssertTrue(http.requests.isEmpty, "a provider the user turned off sends no key check")
    }

    func testARemovedImportedAccountDoesNotComeBack() async throws {
        let home = try makeHome(openRouter: #"{"apiKey":"sk-or-saved"}"#)
        let store = makeAccountStore()
        let defaults = isolatedDefaults()
        let http = acceptingHTTP()
        await APIKeyV1Files.importOnce(into: store, defaults: defaults, home: home, http: http)
        let imported = try XCTUnwrap(store.accounts.first)
        try store.remove(imported.id)
        let checks = http.requests.count

        await APIKeyV1Files.importOnce(into: store, defaults: defaults, home: home, http: http)

        XCTAssertTrue(store.accounts.isEmpty)
        XCTAssertEqual(http.requests.count, checks, "a later launch reads no key and sends no check")
    }

    func testAKeyThatCouldNotBeImportedIsAddedOnTheNextLaunch() async throws {
        let cases: [(name: String, kind: ProviderKind, key: String, keychainRefuses: Bool, answer: @Sendable (_ blocked: Bool) -> HTTPResponse)] = [
            ("the key check could not reach the provider", .openrouter, "sk-or-saved", false,
             { .json(OpenRouterFixtures.standardKey, status: $0 ? 503 : 200) }),
            ("the Keychain refused the key", .openrouter, "sk-or-saved", true, { _ in .json(OpenRouterFixtures.standardKey) }),
            ("the Z.ai key had no active plan", .zai, "zai-saved", false, { .json($0 ? Self.zaiNoPlan : Self.zaiQuota) })
        ]
        for entry in cases {
            let file = #"{"apiKey":"\#(entry.key)"}"#
            let home = try makeHome(openRouter: entry.kind == .openrouter ? file : nil, zai: entry.kind == .zai ? file : nil)
            let blocked = TestSwitch(true)
            let vault = HookedVault()
            vault.onSave.value = { _ in
                if entry.keychainRefuses, blocked.value { throw KeychainVaultError.status(errSecInteractionNotAllowed) }
            }
            let store = makeAccountStore(vault: vault)
            let defaults = isolatedDefaults()
            let http = RoutingHTTPClient { _ in entry.answer(blocked.value) }

            await APIKeyV1Files.importOnce(into: store, defaults: defaults, home: home, http: http)
            XCTAssertTrue(store.accounts.isEmpty, entry.name)

            blocked.value = false
            await APIKeyV1Files.importOnce(into: store, defaults: defaults, home: home, http: http)

            XCTAssertEqual(store.accounts.map(\.kind), [entry.kind], entry.name)
            XCTAssertEqual(try store.accounts.map { try vault.load($0.id) }, [.apiKey(entry.key)], entry.name)
        }
    }

    func testTheDevelopmentBuildLeavesTheSavedKeysAlone() async throws {
        let home = try makeHome(openRouter: #"{"apiKey":"sk-or-saved"}"#, zai: #"{"apiKey":"zai-saved"}"#)
        let store = makeAccountStore()
        let http = acceptingHTTP()

        await APIKeyV1Files.importOnce(
            into: store, defaults: isolatedDefaults(), home: home, http: http, bundleIdentifier: "com.robinebers.openusage.dev"
        )

        XCTAssertTrue(store.accounts.isEmpty)
        XCTAssertTrue(http.requests.isEmpty, "the development build sends no key check")
    }

    private func makeHome(openRouter: String? = nil, zai: String? = nil) throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let folder = home.appending(path: ".config/openusage")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        try openRouter?.write(to: folder.appending(path: "openrouter.json"), atomically: true, encoding: .utf8)
        try zai?.write(to: folder.appending(path: "zai.json"), atomically: true, encoding: .utf8)
        return home
    }

    private func acceptingHTTP() -> RoutingHTTPClient {
        RoutingHTTPClient { request in
            let body = request.url.host == "api.z.ai" ? Self.zaiQuota : OpenRouterFixtures.standardKey
            return .json(body)
        }
    }

    private nonisolated static let zaiNoPlan = #"{"code":500,"msg":"当前用户不存在coding plan","success":false}"#

    private nonisolated static let zaiQuota = #"{"code":200,"data":{"limits":[{"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":17}]},"success":true}"#
}
