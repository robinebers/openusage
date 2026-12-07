import Foundation
import XCTest
@testable import OpenUsage

@MainActor
final class OpenCodeProviderTests: XCTestCase {
    private static let signIn = AccountCredential.oauth(OAuthTokens(accessToken: "console", extras: [OpenCodeLogin.orgKey: "wrk_01"]))

    private func runtime(
        _ credential: AccountCredential,
        now: @escaping () -> Date = Date.init,
        handler: @escaping @Sendable (HTTPRequest) async throws -> HTTPResponse
    ) throws -> (AccountProviderRuntime, RoutingHTTPClient) {
        let http = RoutingHTTPClient(handler: handler)
        return (try AccountProviderRuntime.forTesting(.opencodeGo, label: "OpenCode", credential: credential, http: http, now: now), http)
    }

    func testAccountSavedUnderTheOldRawValueStillLoads() throws {
        let defaults = isolatedDefaults()
        let saved = #"[{"id":"8AD3B217-0000-4000-8000-000000000000","kind":"opencode","label":"Work","addedAt":0}]"#
        defaults.set(Data(saved.utf8), forKey: AccountStore.storageKey)

        let account = try XCTUnwrap(AccountStore(defaults: defaults, vault: InMemoryCredentialVault()).accounts.first)

        XCTAssertEqual(account.kind, .opencodeGo)
        XCTAssertEqual(account.label, "Work")
        XCTAssertEqual(account.cardID, "opencode@8ad3b217")
        XCTAssertEqual(account.kind.displayName, "OpenCode")
    }

    func testAnAPIKeyAccountShowsItsUsageAndNoPlan() async throws {
        let (runtime, http) = try runtime(.apiKey("key")) { _ in .json(ProviderFixtures.openCodeUsage) }

        let snapshot = try await runtime.refresh().get()

        XCTAssertEqual(snapshot.displayName, "OpenCode")
        XCTAssertNil(snapshot.plan)
        XCTAssertEqual(snapshot.lines.map(\.label), ["Session", "Weekly", "Monthly"])
        XCTAssertEqual(runtime.widgetDescriptors.map(\.id).first, "\(runtime.account.cardID).session")
        XCTAssertEqual(http.requests.map(\.url), [OpenCodeUsageClient.usageURL])
    }

    func testASignedInAccountShowsThePlanGoStatusNames() async throws {
        let (runtime, http) = try runtime(Self.signIn) { request in
            request.url == OpenCodeUsageClient.goStatusURL ? .json(#"{"product":"go-plus","access":{}}"#) : .json(ProviderFixtures.openCodeUsage)
        }

        let snapshot = try await runtime.refresh().get()

        XCTAssertEqual(snapshot.plan, "Go Plus")
        XCTAssertEqual(snapshot.lines.map(\.label), ["Session", "Weekly", "Monthly"])
        XCTAssertEqual(Set(http.requests.map(\.url)), [OpenCodeUsageClient.usageURL, OpenCodeUsageClient.goStatusURL])
        XCTAssertEqual(Set(http.requests.map { $0.headers["Authorization"] }), ["Bearer console"])
        XCTAssertEqual(http.requests.first { $0.url == OpenCodeUsageClient.usageURL }?.headers["x-opencode-org-id"], "wrk_01")
        XCTAssertEqual(http.requests.first { $0.url == OpenCodeUsageClient.goStatusURL }?.headers["x-org-id"], "wrk_01")
    }

    func testAFailedPlanReadKeepsTheUsageAndDropsThePlan() async throws {
        let clock = TestClock(Date(timeIntervalSince1970: 1_800_000_000))
        let planReads = TestSwitch(0)
        let (runtime, _) = try runtime(Self.signIn, now: { clock.now }) { request in
            guard request.url == OpenCodeUsageClient.goStatusURL else { return .json(ProviderFixtures.openCodeUsage) }
            return planReads.value == 0 ? .json(#"{"product":"go"}"#) : .json("{}", status: 500)
        }
        let first = try await runtime.refresh().get()
        XCTAssertEqual(first.plan, "Go")

        planReads.value = 1
        clock.set(clock.now.addingTimeInterval(RefreshSetting.secondaryReadInterval))
        let snapshot = try await runtime.refresh().get()

        XCTAssertNil(snapshot.plan)
        XCTAssertEqual(snapshot.lines.map(\.label), ["Session", "Weekly", "Monthly"])
    }

    func testAnAPIKeyAccountCanRotateItsKeyThenSignInAsTheSameAccount() async throws {
        let defaults = isolatedDefaults()
        let vault = InMemoryCredentialVault()
        let accounts = AccountStore(defaults: defaults, vault: vault)
        let account = try accounts.add(kind: .opencodeGo, label: "Work", credential: .apiKey("key"))
        _ = try accounts.add(kind: .opencodeGo, label: "Personal", credential: .apiKey("other-key"))
        let http = RoutingHTTPClient { request in
            if request.headers["Authorization"] == "Bearer invalid" { return .status(401) }
            return request.url == OpenCodeUsageClient.goStatusURL ? .json(#"{"product":"go"}"#) : .json(ProviderFixtures.openCodeUsage)
        }
        let container = AppContainer.forTesting(accounts: accounts, defaults: defaults, http: http)
        let session = "\(account.cardID).session"
        let cards = container.dataStore.accounts(in: container.layout.displayGroups)
        XCTAssertTrue(container.layout.setMenuBar([session], shown: true, in: cards))
        let order = accounts.accounts.map(\.id)
        let signedInWithKey = await container.signsInWithKey(account.cardID)
        XCTAssertTrue(signedInWithKey)
        do {
            try await container.replaceKey("invalid", for: account.cardID)
            XCTFail("A refused key was accepted")
        } catch {
            XCTAssertEqual(error.localizedDescription, "OpenCode rejected the API key.")
        }
        XCTAssertEqual(try vault.load(account.id), .apiKey("key"))
        try await container.replaceKey(" new-key ", for: account.cardID)
        XCTAssertEqual(try vault.load(account.id), .apiKey("new-key"))
        XCTAssertEqual(accounts.accounts.map(\.id), order)
        XCTAssertEqual(container.layout.state.menuBarSelections[account.cardID], [session])
        XCTAssertNil(container.dataStore.snapshots[account.cardID]?.plan)

        let signIn = AccountCredential.oauth(.init(accessToken: "console", extras: [OAuthTokens.identityKey: "opencode:usr_01:wrk_01", OpenCodeLogin.orgKey: "wrk_01"]))

        try await container.replaceCredential(signIn, for: account.cardID)

        XCTAssertEqual(try vault.load(account.id), signIn)
        XCTAssertEqual(accounts.accounts.map(\.id), order)
        XCTAssertEqual(accounts.account(cardID: account.cardID)?.label, "Work")
        XCTAssertEqual(container.layout.state.menuBarSelections[account.cardID], [session])
        let stillOnKey = await container.signsInWithKey(account.cardID)
        XCTAssertFalse(stillOnKey)
    }
}
