import Foundation
import XCTest
@testable import OpenUsage

@MainActor
final class ZAITeamAccountTests: XCTestCase {
    func testAddingTeamValidatesItsScopeAndKeyBeforeSaving() async throws {
        let vault = InMemoryCredentialVault()
        let store = makeAccountStore(vault: vault)
        let http = RoutingHTTPClient { request in
            guard request.url == ZAIUsageClient.teamQuotaURL,
                  request.headers["Authorization"] == "Bearer team-key" else { return .status(403) }
            return Self.teamQuota
        }
        let flow = AddAccountFlow(
            store: store,
            login: { kind, _, _, _ in
                XCTFail("The Personal login must not be used for Team")
                return APIKeyLogin(kind: kind, http: http)
            },
            zaiTeamLogin: { APIKeyLogin(kind: .zai, zaiTeam: $0, http: http) }
        )
        flow.choose(.zai)
        XCTAssertFalse(flow.isUsingZAITeam)
        flow.apiKey = "previous-key"
        flow.usesZAITeam = true
        XCTAssertTrue(flow.apiKey.isEmpty)
        flow.apiKey = "team-key"
        XCTAssertFalse(flow.canAddKey)

        flow.zaiOrganizationID = "Org\nother"
        flow.zaiProjectID = " _Project-1 "
        flow.addKey()
        XCTAssertNotNil(flow.errorMessage)
        XCTAssertTrue(http.requests.isEmpty)
        XCTAssertTrue(store.accounts.isEmpty)

        flow.zaiOrganizationID = " \tOrg-1 "
        flow.apiKey = "team-key\n"
        flow.addKey()
        try await waitUntil { flow.errorMessage != nil }
        XCTAssertTrue(http.requests.isEmpty)
        XCTAssertTrue(store.accounts.isEmpty)

        flow.apiKey = "rejected-key"
        flow.addKey()
        try await waitUntil { flow.errorMessage != nil }
        XCTAssertTrue(store.accounts.isEmpty)

        flow.apiKey = " team-key\t"
        flow.addKey()
        try await waitUntil { flow.isFinished }
        let account = try XCTUnwrap(store.accounts.first)
        XCTAssertEqual(account.label, "Z.ai Team Account")
        XCTAssertEqual(account.zaiTeam, try scope())
        XCTAssertEqual(try vault.load(account.id), .zaiTeamKey("team-key"))
        XCTAssertEqual(http.requests.map(\.url), [ZAIUsageClient.teamQuotaURL, ZAIUsageClient.teamQuotaURL])
        XCTAssertEqual(http.requests.map { $0.headers["Bigmodel-Organization"] }, ["Org-1", "Org-1"])
        XCTAssertEqual(http.requests.map { $0.headers["Bigmodel-Project"] }, ["_Project-1", "_Project-1"])
    }

    func testScopeRejectsInvalidHeaderValuesAndMalformedStoredMetadata() throws {
        for invalid in ["", " ", "two ids", "id,other", "id\r", "组织", "\u{7f}", String(repeating: "a", count: 257)] {
            XCTAssertNil(ZAITeamScope(organizationID: invalid, projectID: "Valid"))
            XCTAssertNil(ZAITeamScope(organizationID: "Valid", projectID: invalid))
        }

        let defaults = isolatedDefaults()
        let malformed = #"{"id":"00000000-0000-0000-0000-000000000001","kind":"zai","label":"Team","addedAt":0,"zaiTeam":{"organizationID":"Org-1"}}"#
        defaults.set(Data("[\(malformed)]".utf8), forKey: AccountStore.storageKey)
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        XCTAssertTrue(store.accounts.isEmpty)
        XCTAssertEqual(AccountStore.load(from: defaults).hiddenEntries.count, 1)

        try store.add(kind: .zai, label: "Personal", credential: .apiKey("personal-key"))
        XCTAssertEqual(AccountStore.load(from: defaults).hiddenEntries.count, 1)
    }

    func testTeamMetadataSurvivesRelaunchAndTheLegacyCredentialDecoderFailsClosed() throws {
        let defaults = isolatedDefaults()
        let vault = InMemoryCredentialVault()
        let store = AccountStore(defaults: defaults, vault: vault)
        let expected = try scope()
        let personal = try store.add(kind: .zai, label: "Personal", credential: .apiKey("personal-key"))
        let team = try store.add(kind: .zai, label: "Team", zaiTeam: expected, credential: .zaiTeamKey("team-key"))

        let metadata = try XCTUnwrap(defaults.data(forKey: AccountStore.storageKey))
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: metadata) as? [[String: Any]])
        XCTAssertNil(rows[0]["zaiTeam"])
        XCTAssertEqual(rows[1]["zaiTeam"] as? [String: String], ["organizationID": "Org-1", "projectID": "_Project-1"])
        XCTAssertFalse(String(decoding: metadata, as: UTF8.self).contains("team-key"))

        let reloaded = AccountStore(defaults: defaults, vault: vault)
        XCTAssertNil(reloaded.account(cardID: personal.cardID)?.zaiTeam)
        XCTAssertEqual(reloaded.account(cardID: team.cardID)?.zaiTeam, expected)
        let teamCredential = try XCTUnwrap(reloaded.credential(for: team.id))
        let teamData = try JSONEncoder().encode(teamCredential)
        XCTAssertEqual(try JSONDecoder().decode(AccountCredential.self, from: teamData), .zaiTeamKey("team-key"))
        XCTAssertThrowsError(try JSONDecoder().decode(LegacyCredential.self, from: teamData))

        let personalData = try JSONEncoder().encode(reloaded.credential(for: personal.id))
        XCTAssertEqual(try JSONDecoder().decode(LegacyCredential.self, from: personalData), .apiKey("personal-key"))
    }

    func testDuplicateTeamSignInRequiresTheSameOrganizationProjectAndKey() throws {
        let store = makeAccountStore()
        let scope = try scope()
        let project = try XCTUnwrap(ZAITeamScope(organizationID: scope.organizationID, projectID: "Other"))
        let organization = try XCTUnwrap(ZAITeamScope(organizationID: "Other", projectID: scope.projectID))
        let same = try XCTUnwrap(ZAITeamScope(organizationID: " Org-1 ", projectID: "_Project-1\t"))
        try store.add(kind: .zai, label: "Personal", credential: .apiKey("same-key"))
        try store.add(kind: .zai, label: "Team", zaiTeam: scope, credential: .zaiTeamKey("same-key"))
        XCTAssertThrowsError(try store.add(kind: .zai, label: "Duplicate", zaiTeam: same, credential: .zaiTeamKey("same-key")))
        try store.add(kind: .zai, label: "Other project", zaiTeam: project, credential: .zaiTeamKey("same-key"))
        try store.add(kind: .zai, label: "Other organization", zaiTeam: organization, credential: .zaiTeamKey("same-key"))
        let otherKey = try store.add(kind: .zai, label: "Other key", zaiTeam: scope, credential: .zaiTeamKey("other-key"))

        XCTAssertThrowsError(try store.replaceCredential(.zaiTeamKey("same-key"), for: otherKey.id))
        XCTAssertEqual(try store.credential(for: otherKey.id), .zaiTeamKey("other-key"))
        XCTAssertEqual(store.accounts.count, 5)
    }

    func testStoreRejectsCredentialsBoundToTheWrongScopeOrProvider() throws {
        let vault = InMemoryCredentialVault()
        let store = makeAccountStore(vault: vault)
        let scope = try scope()
        XCTAssertThrowsError(try store.add(kind: .zai, label: "Team", zaiTeam: scope, credential: .apiKey("personal")))
        XCTAssertThrowsError(try store.add(kind: .zai, label: "Personal", credential: .zaiTeamKey("team")))
        XCTAssertThrowsError(try store.add(kind: .openrouter, label: "Other provider", zaiTeam: scope, credential: .zaiTeamKey("team")))
        XCTAssertTrue(store.accounts.isEmpty)

        let team = try store.add(kind: .zai, label: "Team", zaiTeam: scope, credential: .zaiTeamKey("team"))
        XCTAssertThrowsError(try store.replaceCredential(.apiKey("personal"), for: team.id))
        XCTAssertEqual(try store.credential(for: team.id), .zaiTeamKey("team"))

        try vault.save(.apiKey("personal"), for: team.id)
        XCTAssertThrowsError(try store.credential(for: team.id))
    }

    func testReplaceKeyUsesTeamScopeEvenWhenTheSavedKeyIsMissing() async throws {
        let defaults = isolatedDefaults()
        let vault = InMemoryCredentialVault()
        let store = AccountStore(defaults: defaults, vault: vault)
        let scope = try scope()
        let account = try store.add(kind: .zai, label: "Work", zaiTeam: scope, credential: .zaiTeamKey("original"))
        let http = RoutingHTTPClient { request in
            guard request.url == ZAIUsageClient.teamQuotaURL,
                  request.headers["Authorization"] == "Bearer replacement" else { return .status(401) }
            return Self.teamQuota
        }
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, http: http)

        do {
            try await container.replaceCredential(.apiKey("personal"), for: account.cardID)
            XCTFail("A Personal credential was accepted for a Team account")
        } catch { }
        do {
            try await container.replaceKey("invalid\nkey", for: account.cardID)
            XCTFail("A multiline Team key was accepted")
        } catch { }
        XCTAssertTrue(http.requests.isEmpty)

        do {
            try await container.replaceKey("rejected", for: account.cardID)
            XCTFail("A rejected key was accepted")
        } catch { }
        XCTAssertEqual(try vault.load(account.id), .zaiTeamKey("original"))

        try vault.delete(account.id)
        try await container.replaceKey(" replacement ", for: account.cardID)
        XCTAssertEqual(try vault.load(account.id), .zaiTeamKey("replacement"))
        XCTAssertEqual(store.accounts, [account])
        XCTAssertEqual(http.requests.map(\.url), [ZAIUsageClient.teamQuotaURL, ZAIUsageClient.teamQuotaURL])
        XCTAssertEqual(http.requests.map { $0.headers["Bigmodel-Organization"] }, [scope.organizationID, scope.organizationID])
        XCTAssertEqual(http.requests.map { $0.headers["Bigmodel-Project"] }, [scope.projectID, scope.projectID])
    }

    private func scope() throws -> ZAITeamScope {
        try XCTUnwrap(ZAITeamScope(organizationID: "Org-1", projectID: "_Project-1"))
    }

    private nonisolated static var teamQuota: HTTPResponse {
        .json(#"{"success":true,"data":{"limits":[{"type":"CREDIT_LIMIT","unit":3,"number":5,"usage":15000,"remaining":11250}]}}"#)
    }
}

private enum LegacyCredential: Codable, Equatable {
    case oauth(OAuthTokens)
    case apiKey(String)
    case antigravity(AntigravityProfile)
}
