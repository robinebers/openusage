import XCTest
@testable import OpenUsage

@MainActor
final class ZAITeamRuntimeTests: XCTestCase {
    func testTeamRefreshReadsOnlyQuotaForTheSelectedTeam() async throws {
        let http = RoutingHTTPClient { _ in
            .json(#"""
            {"success":true,"data":{"limits":[
              {"type":"CREDIT_LIMIT","unit":3,"number":5,"usage":15000,"remaining":11250},
              {"type":"CREDIT_LIMIT","unit":6,"number":1,"usage":66000,"remaining":52800}
            ]}}
            """#)
        }
        let runtime = try makeRuntime(team: true, credential: .zaiTeamKey("fixture-key"), http: http)

        let snapshot = try await runtime.refresh().get()

        XCTAssertEqual(snapshot.lines.map(\.label), ["Session", "Weekly"])
        XCTAssertEqual(runtime.widgetDescriptors.map(\.key), ["session", "weekly"])
        XCTAssertEqual(http.requests.count, 1)
        let request = try XCTUnwrap(http.requests.first)
        XCTAssertEqual(request.method, "GET")
        XCTAssertFalse(request.allowsRedirects)
        XCTAssertEqual(request.url.absoluteString, "https://api.z.ai/api/monitor/usage/quota/limit?type=2")
        XCTAssertEqual(request.headers["Authorization"], "Bearer fixture-key")
        XCTAssertEqual(request.headers["Bigmodel-Organization"], "org-example1")
        XCTAssertEqual(request.headers["Bigmodel-Project"], "proj_example1")
        XCTAssertNil(runtime.resetClaimService { .refreshed })

        let reset = ZAIReset(window: .fiveHour, recordID: 1, expiresAt: .distantFuture, grantType: "GLOBAL")
        let outcome = await runtime.claimReset(.zai(reset), requestID: "test-request")

        XCTAssertEqual(outcome, .noCredit)
        XCTAssertEqual(http.requests.count, 1)
    }

    func testCredentialInTheWrongScopeIsRejectedBeforeHTTP() async throws {
        for (team, credential) in [
            (true, AccountCredential.apiKey("personal")),
            (false, .zaiTeamKey("team")),
            (true, .zaiTeamKey("invalid\nkey"))
        ] {
            let http = RoutingHTTPClient { _ in .status(403) }
            let runtime = try makeRuntime(team: team, credential: credential, http: http)

            guard case .failure(let failure) = await runtime.refresh() else {
                return XCTFail("Accepted credentials for the wrong quota scope")
            }

            XCTAssertEqual(failure.kind, .refused)
            XCTAssertTrue(http.requests.isEmpty)
        }
    }

    func testTeamFailureDoesNotFallBackToPersonalQuota() async throws {
        for response in [
            HTTPResponse.json(#"{"success":false,"code":500,"msg":"current user has no coding plan"}"#),
            .status(403)
        ] {
            let http = RoutingHTTPClient { _ in response }
            let runtime = try makeRuntime(team: true, credential: .zaiTeamKey("fixture-key"), http: http)

            guard case .failure(let failure) = await runtime.refresh() else {
                return XCTFail("Accepted a failed Team quota response")
            }

            XCTAssertTrue(failure.logMessage.contains("No Z.ai Team quota is available"))
            XCTAssertEqual(http.requests.map(\.url), [ZAIUsageClient.teamQuotaURL])
        }
    }

    private func makeRuntime(team: Bool, credential: AccountCredential, http: RoutingHTTPClient) throws -> AccountProviderRuntime {
        let metadata = team ? #","zaiTeam":{"organizationID":"org-example1","projectID":"proj_example1"}"# : ""
        let json = #"{"id":"00000000-0000-0000-0000-000000000001","kind":"zai","label":"Z.ai","addedAt":0\#(metadata)}"#
        let account = try JSONDecoder().decode(Account.self, from: Data(json.utf8))
        let vault = InMemoryCredentialVault()
        try vault.save(credential, for: account.id)
        return AccountProviderRuntime(account: account, vault: vault, http: http)
    }
}
