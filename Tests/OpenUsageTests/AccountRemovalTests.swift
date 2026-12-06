import Foundation
import Security
import XCTest
@testable import OpenUsage

@MainActor
final class AccountRemovalTests: XCTestCase {
    func testRemovingAnAccountDiscardsItsInFlightTokenRefresh() async throws {
        let defaults = isolatedDefaults()
        let vault = InMemoryCredentialVault()
        let accounts = AccountStore(defaults: defaults, vault: vault)
        let account = try accounts.add(
            kind: .claude,
            label: "Personal",
            credential: .oauth(OAuthTokens(accessToken: "old-access", refreshToken: "old-refresh", expiresAt: .distantPast))
        )
        let network = HeldResponse()
        let http = RoutingHTTPClient { _ in
            await network.hold()
            return .json(#"{"access_token":"new-access","refresh_token":"rotated-refresh","expires_in":3600}"#)
        }
        let container = AppContainer.forTesting(accounts: accounts, defaults: defaults, http: http)
        let dataStore = container.dataStore

        let refresh = Task { await dataStore.refresh(providerID: account.cardID, force: true) }
        await network.waitUntilHeld()
        XCTAssertEqual(dataStore.refreshingProviderIDs, [account.cardID])
        XCTAssertEqual(http.requests.map(\.url.absoluteString), ["https://platform.claude.com/v1/oauth/token"])

        try accounts.remove(account.id)

        XCTAssertTrue(dataStore.refreshingProviderIDs.isEmpty, "removal cancels the refresh before remove returns")
        await network.release()
        let outcome = await refresh.value

        XCTAssertEqual(outcome, .skipped)
        XCTAssertNil(try vault.load(account.id), "the late token response must not recreate the credential")
        XCTAssertNil(dataStore.snapshots[account.cardID])
        XCTAssertNil(dataStore.errorMessage(for: account.cardID))
        XCTAssertTrue(dataStore.refreshingProviderIDs.isEmpty)
        XCTAssertNil(ProviderSnapshotCache(userDefaults: defaults).load()[account.cardID])
        XCTAssertTrue(accounts.accounts.isEmpty)
        XCTAssertTrue(container.layout.displayGroups.isEmpty)
    }

    func testAFailedRemovalKeepsTheAccountAndExplainsTheKeychainError() throws {
        let vault = HookedVault()
        vault.onDelete.value = { _ in throw KeychainVaultError.status(errSecInteractionNotAllowed) }
        let accounts = makeAccountStore(vault: vault)
        let account = try accounts.add(kind: .ollama, label: "Ollama", credential: .apiKey("key"))

        let keychainReason = try XCTUnwrap(SecCopyErrorMessageString(errSecInteractionNotAllowed, nil) as String?)

        XCTAssertThrowsError(try accounts.remove(account.id)) {
            XCTAssertEqual($0.localizedDescription, "OpenUsage couldn't use its Keychain item for this account (\(keychainReason)).")
        }
        XCTAssertEqual(accounts.accounts.map(\.id), [account.id])
    }
}
