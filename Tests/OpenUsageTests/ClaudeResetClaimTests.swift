import XCTest
@testable import OpenUsage

@MainActor
final class ClaudeResetClaimTests: XCTestCase {
    private nonisolated static let requestID = "11111111-2222-3333-4444-555555555555"
    private nonisolated static let grantID = "opus55-launch-promax-20260921"
    private nonisolated static let grantsBlock = """
        {"eligible":true,"at_limit":false,"grants":[{"id":"opus55-launch-promax-20260921","resets_left":1,
        "ends_at":"2099-10-22T16:00:00+00:00","clears":["five_hour","seven_day"],"paused":false,"usable_now":true,
        "use_requires_limit":false}],"next_grant_id":"opus55-launch-promax-20260921"}
        """

    func testOutcomeTable() {
        func outcome(_ json: String, status: Int = 200) -> ResetClaimOutcome {
            ClaudeUsageMapper.resetClaimOutcome(from: .json(json, status: status))
        }
        let cooldown = OpenUsageISO8601.date(from: "2026-10-18T13:00:00Z")!
        XCTAssertEqual(outcome(#"{"result":"reset","resets_left":0,"cleared":["five_hour","seven_day"]}"#), .success)
        XCTAssertEqual(outcome(#"{"result":"already_used"}"#), .success)
        XCTAssertEqual(outcome(#"{"result":"not_limited"}"#), .nothingToReset)
        XCTAssertEqual(outcome(#"{"result":"ineligible","reason":"tier"}"#), .noCredit)
        for reason in ["no_grant", "unknown_grant"] {
            XCTAssertEqual(outcome(#"{"result":"unavailable","reason":"\#(reason)"}"#), .noCredit, reason)
        }
        XCTAssertEqual(outcome(#"{"result":"unavailable","reason":"not_next_grant"}"#), .notNextReset(next: nil))
        XCTAssertEqual(outcome(#"{"result":"reset_unconfirmed"}"#), .unconfirmed)
        XCTAssertEqual(outcome(#"{"result":"unavailable","reason":"stamp_indeterminate"}"#), .unconfirmed)
        XCTAssertEqual(outcome(#"{"result":"cooldown","cooldown_until":"2026-10-18T13:00:00Z"}"#), .unavailableNow(until: cooldown))
        XCTAssertEqual(outcome(#"{"result":"unavailable","reason":"paused"}"#), .unavailableNow(until: nil))
        XCTAssertEqual(outcome(#"{"result":"unavailable","reason":"low_priority_active"}"#), .unavailableNow(until: nil))
        XCTAssertEqual(outcome(#"{"result":"unavailable","reason":"not_authorized"}"#), .failed(.refused))
        XCTAssertEqual(outcome(#"{"result":"something_new"}"#), .failed(.refused))
        XCTAssertEqual(outcome("not json"), .failed(.refused))
        XCTAssertEqual(outcome(#"{"result":"reset"}"#, status: 429), .failed(.refused))
        XCTAssertEqual(outcome(#"{"result":"reset"}"#, status: 500), .failed(.refused))
        XCTAssertEqual(outcome("", status: 401), .failed(.signInExpired))
        XCTAssertEqual(outcome("", status: 403), .failed(.signInExpired))
        let scopeRefusal = #"{"type":"error","error":{"type":"permission_error","message":"OAuth token does not meet scope requirement user:inference"}}"#
        XCTAssertEqual(outcome(scopeRefusal, status: 403), .failed(.notPermitted))
    }

    func testClaimSpendsTheChosenGrantWithTheAccountsLoginAndUpdatesTheRowFromItsAnswer() async throws {
        let http = makeHTTP(claim: { _ in .json(#"{"result":"reset","resets_left":0,"cleared":["five_hour","seven_day"]}"#) })
        let runtime = try makeRuntime(http: http)
        await prime(runtime)
        let service = try XCTUnwrap(runtime.resetClaimService { .refreshed })
        XCTAssertEqual(service.items.map(\.claim), [.claudeGrant(Self.grantID)])
        XCTAssertEqual(service.items.first?.confirmDetail, "Refills your session and weekly limits now. This can't be undone.")
        let readsBefore = http.requests.count

        let outcome = await runtime.claimReset(.claudeGrant(Self.grantID), requestID: Self.requestID)

        XCTAssertEqual(outcome, .success)
        let sent = http.requests.dropFirst(readsBefore)
        XCTAssertEqual(
            sent.map(\.url.absoluteString), ["https://api.anthropic.com/api/organizations/\(ClaudeFixtures.orgUUID)/reset_rate_limits"],
            "no grants or profile read"
        )
        let request = try XCTUnwrap(sent.first)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.timeout, 25)
        XCTAssertEqual(request.headers["Authorization"], "Bearer token-a")
        XCTAssertEqual(request.headers["anthropic-beta"], "oauth-2025-04-20")
        XCTAssertEqual(request.headers["Content-Type"], "application/json")
        XCTAssertEqual(request.headers["User-Agent"], "claude-cli/2.1.294 (external, cli)")
        XCTAssertEqual(request.jsonBody as? [String: String], [
            "program": "cedar_ember", "grant_id": Self.grantID, "request_id": Self.requestID
        ])
        XCTAssertEqual(runtime.resetClaimService { .refreshed }?.items, [])
        let row = try XCTUnwrap(runtime.claude.session?.resetGrants.check?.status?.line(now: Date()))
        guard case .values(_, let values, _) = row else { return XCTFail("expected the resets row") }
        XCTAssertEqual(values.first?.number, 0)
    }

    func testAClaimAnswerWithACountTooLargeForAnIntSpendsOneReset() async throws {
        let http = makeHTTP(claim: { _ in .json(#"{"result":"reset","resets_left":1e300}"#) })
        let runtime = try makeRuntime(http: http)
        await prime(runtime)

        let outcome = await runtime.claimReset(.claudeGrant(Self.grantID), requestID: Self.requestID)

        XCTAssertEqual(outcome, .success)
        let row = try XCTUnwrap(runtime.claude.session?.resetGrants.check?.status?.line(now: Date()))
        guard case .values(_, let values, _) = row else { return XCTFail("expected the resets row") }
        XCTAssertEqual(values.first?.number, 0)
    }

    func testAClaimWithoutACachedOrganizationReadsTheProfileOnce() async throws {
        let http = makeHTTP(claim: { _ in .json(#"{"result":"reset","resets_left":0}"#) })
        let runtime = try makeRuntime(http: http)
        await prime(runtime)
        runtime.claude.session?.organizationUUID = nil

        _ = await runtime.claimReset(.claudeGrant(Self.grantID), requestID: Self.requestID)
        _ = await runtime.claimReset(.claudeGrant(Self.grantID), requestID: "second-confirm")

        XCTAssertEqual(http.requests.filter { $0.url.path == "/api/oauth/profile" }.count, 2, "the slot's read and one at claim time")
    }

    func testAClaimRefusedWithACutShortTokenRenewsTheSignInOnceAndRetries() async throws {
        let http = makeHTTP(claim: { request in
            request.headers["Authorization"] == "Bearer token-a"
                ? .status(401)
                : .json(#"{"result":"reset","resets_left":0}"#)
        })
        let runtime = try makeRuntime(http: http)
        await prime(runtime)

        let outcome = await runtime.claimReset(.claudeGrant(Self.grantID), requestID: Self.requestID)

        XCTAssertEqual(outcome, .success)
        let claims = http.requests.filter { $0.url.path.hasSuffix("/reset_rate_limits") }
        XCTAssertEqual(claims.map { $0.headers["Authorization"] }, ["Bearer token-a", "Bearer token-b"])
        XCTAssertEqual(try claims.map(requestID), [Self.requestID, Self.requestID])
        XCTAssertEqual(http.requests.filter { $0.url.path == "/v1/oauth/token" }.count, 1)
        guard case .oauth(let saved)? = try runtime.vault.load(runtime.account.id) else { return XCTFail("expected saved tokens") }
        XCTAssertEqual(saved.accessToken, "token-b")
    }

    func testAClaimStillRefusedAfterRenewingTheSignInSaysItCantUseResetsNotThatItExpired() async throws {
        let http = makeHTTP(claim: { _ in .status(401) })
        let runtime = try makeRuntime(http: http)
        await prime(runtime)

        let outcome = await runtime.claimReset(.claudeGrant(Self.grantID), requestID: Self.requestID)

        XCTAssertEqual(outcome, .failed(.notPermitted))
        XCTAssertEqual(outcome.message(), "This sign-in can't use resets. Remove the account and add it again.")
        let claims = http.requests.filter { $0.url.path.hasSuffix("/reset_rate_limits") }
        XCTAssertEqual(claims.map { $0.headers["Authorization"] }, ["Bearer token-a", "Bearer token-b"])
        XCTAssertEqual(try claims.map(requestID), [Self.requestID, Self.requestID])
        XCTAssertEqual(http.requests.filter { $0.url.path == "/v1/oauth/token" }.count, 1)
        XCTAssertEqual(runtime.claude.session?.resetGrants.unsettledClaims, [:])
    }

    func testRemovedCredentialFailsWithoutSendingAClaim() async throws {
        let http = makeHTTP(claim: { _ in
            XCTFail("must not claim")
            return .status(500)
        })
        let runtime = try makeRuntime(http: http)
        await prime(runtime)
        try runtime.vault.delete(runtime.account.id)

        let outcome = await runtime.claimReset(.claudeGrant(Self.grantID), requestID: Self.requestID)

        XCTAssertEqual(outcome, .failed(.signInExpired))
    }

    func testRetryAfterAnUnsettledClaimReusesItsRequestID() async throws {
        let answer = TestSwitch("server down")
        let http = makeHTTP(claim: { _ in
            switch answer.value {
            case "server down": .status(502)
            case "throttled": .status(429)
            default: .json(#"{"result":"already_used"}"#)
            }
        })
        let runtime = try makeRuntime(http: http)
        await prime(runtime)

        let first = await runtime.claimReset(.claudeGrant(Self.grantID), requestID: "first-confirm")
        answer.value = "throttled"
        let refused = await runtime.claimReset(.claudeGrant(Self.grantID), requestID: "second-confirm")
        answer.value = "landed"
        let retry = await runtime.claimReset(.claudeGrant(Self.grantID), requestID: "reopened-popover")

        XCTAssertEqual(first, .failed(.refused))
        XCTAssertEqual(refused, .failed(.refused))
        XCTAssertEqual(retry, .success)
        let claims = http.requests.filter { $0.url.path.hasSuffix("/reset_rate_limits") }
        XCTAssertEqual(try claims.map(requestID), ["first-confirm", "first-confirm", "first-confirm"])
        XCTAssertEqual(runtime.claude.session?.resetGrants.unsettledClaims, [:])
    }

    func testAnotherGrantsAnswerKeepsAnUnsettledClaimsRequestID() async throws {
        let lost = TestSwitch(true)
        let http = makeHTTP(grants: ClaudeFixtures.maxLoginGrants, claim: { request in
            let body = try XCTUnwrap(request.jsonBody as? [String: String])
            if body["grant_id"] == "launch-2610-fable" {
                if lost.value { throw URLError(.networkConnectionLost) }
                return .json(#"{"result":"already_used"}"#)
            }
            return .json(#"{"result":"not_limited"}"#)
        })
        let runtime = try makeRuntime(http: http)
        await prime(runtime)

        let first = await runtime.claimReset(.claudeGrant("launch-2610-fable"), requestID: "fable-first")
        _ = await runtime.claimReset(.claudeGrant("free_reset_oct_2026"), requestID: "weekly-request")
        lost.value = false
        let retry = await runtime.claimReset(.claudeGrant("launch-2610-fable"), requestID: "reopened-popover")

        XCTAssertEqual(first, .failed(.connection))
        XCTAssertEqual(retry, .success)
        let claims = http.requests.filter { $0.url.path.hasSuffix("/reset_rate_limits") }
        XCTAssertEqual(try claims.map(requestID), ["fable-first", "weekly-request", "fable-first"])
    }

    func testNoClaimWithoutAResetLeftOnTheChosenGrant() async throws {
        for grants in [
            #"{"eligible":false,"ineligible_reason":"tier","grants":[{"id":"g","resets_left":1}],"next_grant_id":"g"}"#,
            #"{"eligible":true,"grants":[{"id":"g","resets_left":0}],"next_grant_id":"g"}"#,
            #"{"eligible":true,"grants":[{"id":"other","resets_left":1}],"next_grant_id":"other"}"#
        ] {
            let http = makeHTTP(grants: grants, claim: { _ in
                XCTFail("must not claim")
                return .status(500)
            })
            let runtime = try makeRuntime(http: http)
            await prime(runtime)

            let outcome = await runtime.claimReset(.claudeGrant("g"), requestID: Self.requestID)
            XCTAssertEqual(outcome, .noCredit, grants)
        }
    }

    func testUseOnAFableRowClaimsThatRowsGrantNotTheNextOne() async throws {
        let http = makeHTTP(grants: ClaudeFixtures.maxLoginGrants, claim: { _ in .json(#"{"result":"reset","resets_left":0}"#) })
        let runtime = try makeRuntime(http: http)
        await prime(runtime)
        let service = try XCTUnwrap(runtime.resetClaimService { .refreshed })
        let row2 = try XCTUnwrap(RateLimitResetsDetail.content(count: 4, expiries: [], items: service.items).entries.dropFirst().first?.item)
        XCTAssertEqual(row2.kind, .fable)

        let outcome = await service.claim(row2, requestID: Self.requestID)

        XCTAssertEqual(outcome, .success)
        let claims = http.requests.filter { $0.url.path.hasSuffix("/reset_rate_limits") }
        let payload = try XCTUnwrap(claims.first?.jsonBody as? [String: String])
        XCTAssertEqual(payload["grant_id"], "launch-2610-fable")
        XCTAssertEqual(runtime.resetClaimService { .refreshed }?.items.map(\.claim),
                       [.claudeGrant("free_reset_oct_2026"), .claudeGrant("launch-2610-fable-12mo"), .claudeGrant("launch-2610-fable-6mo")])
    }

    func testAClaimThatSpendsNothingSaysWhyAndLeavesNothingUnsettled() async throws {
        let scopeRefusal = #"{"type":"error","error":{"type":"permission_error","message":"OAuth token does not meet scope requirement user:inference"}}"#
        let cases: [(name: String, grants: String, grant: String, requestID: String, answer: HTTPResponse,
                     outcome: ResetClaimOutcome, message: String, claimsSent: Int, resetsLeft: Int)] = [
            ("a scope refusal", Self.grantsBlock, Self.grantID, Self.requestID, .json(scopeRefusal, status: 403),
             .failed(.notPermitted), "This sign-in can't use resets. Remove the account and add it again.", 1, 1),
            ("a reset that isn't the next one", ClaudeFixtures.maxLoginGrants, "launch-2610-fable", Self.requestID,
             .json(#"{"result":"unavailable","reason":"not_next_grant"}"#),
             .notNextReset(next: .weekly), "Claude wants your Weekly Reset used first. Nothing was used.", 1, 4),
            ("a malformed request id", Self.grantsBlock, Self.grantID, "not a valid id!", .status(500),
             .failed(.refused), "Couldn't reset usage. Please try again.", 0, 1)
        ]
        for entry in cases {
            let http = makeHTTP(grants: entry.grants, claim: { _ in entry.answer })
            let runtime = try makeRuntime(http: http)
            await prime(runtime)

            let outcome = await runtime.claimReset(.claudeGrant(entry.grant), requestID: entry.requestID)

            XCTAssertEqual(outcome, entry.outcome, entry.name)
            XCTAssertEqual(outcome.message(), entry.message, entry.name)
            XCTAssertEqual(http.requests.filter { $0.url.path.hasSuffix("/reset_rate_limits") }.count, entry.claimsSent, entry.name)
            XCTAssertEqual(runtime.resetClaimService { .refreshed }?.items.count, entry.resetsLeft, "\(entry.name): nothing was spent")
            XCTAssertEqual(runtime.claude.session?.resetGrants.unsettledClaims, [:], entry.name)
        }
    }

    private func makeHTTP(
        grants: String = grantsBlock,
        claim: @escaping @Sendable (HTTPRequest) throws -> HTTPResponse
    ) -> RoutingHTTPClient {
        ClaudeFixtures.anthropic(grants: { .json(#"{"cedar_ember":\#(grants)}"#) }, claim: claim)
    }

    private func prime(_ runtime: AccountProviderRuntime) async {
        guard case .success(let snapshot) = await runtime.refresh() else { return XCTFail("the priming refresh failed") }
        _ = await runtime.refreshHourlyReads(of: snapshot)
    }

    private func makeRuntime(http: RoutingHTTPClient) throws -> AccountProviderRuntime {
        try .forTesting(.claude, credential: .oauth(OAuthTokens(accessToken: "token-a", refreshToken: "refresh-a")), http: http)
    }

    private func requestID(_ request: HTTPRequest) throws -> String? {
        try XCTUnwrap(request.jsonBody)["request_id"] as? String
    }
}
