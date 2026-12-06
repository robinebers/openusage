import XCTest
@testable import OpenUsage

@MainActor
final class CodexResetClaimTests: XCTestCase {
    private nonisolated static let expiry = Date(timeIntervalSince1970: 1_800_000_000)

    private nonisolated static func listBody(expiry: Date = expiry, status: String = "available") -> Data {
        Data("""
        {"credits": [
            {"id": "RateLimitResetCredit_other", "status": "available",
             "expires_at": "\(OpenUsageISO8601.string(from: expiry.addingTimeInterval(999_999)))"},
            {"id": "RateLimitResetCredit_target", "status": "\(status)",
             "expires_at": "\(OpenUsageISO8601.string(from: expiry))"}
        ], "available_count": 2}
        """.utf8)
    }

    private nonisolated static func consumeBody(code: String) -> Data {
        Data(#"{"code": "\#(code)", "windows_reset": 2}"#.utf8)
    }

    func testConsumeOutcomeDecodesAllProtocolCodes() {
        func outcome(_ code: String, status: Int = 200) -> ResetClaimOutcome {
            CodexUsageMapper.resetClaimOutcome(from: HTTPResponse(statusCode: status, headers: [:], body: Self.consumeBody(code: code)))
        }
        XCTAssertEqual(outcome("reset"), .success)
        // The idempotency key already spent this credit on a lost-response retry, so it's still a success.
        XCTAssertEqual(outcome("already_redeemed"), .success)
        XCTAssertEqual(outcome("nothing_to_reset"), .nothingToReset)
        XCTAssertEqual(outcome("no_credit"), .noCredit)
        XCTAssertEqual(outcome("something_new"), .failed(.refused))
        XCTAssertEqual(outcome("reset", status: 500), .failed(.refused))
        XCTAssertEqual(outcome("reset", status: 401), .failed(.signInExpired))
        XCTAssertEqual(
            CodexUsageMapper.resetClaimOutcome(from: .json("not json")),
            .failed(.refused)
        )
    }

    func testCreditMatchingByExpiry() throws {
        let body = try XCTUnwrap(ProviderParse.jsonObject(Self.listBody()))
        XCTAssertEqual(CodexUsageMapper.resetCreditID(in: body, expiringAt: Self.expiry), "RateLimitResetCredit_target")
        XCTAssertEqual(
            CodexUsageMapper.resetCreditID(in: body, expiringAt: Self.expiry.addingTimeInterval(0.5)),
            "RateLimitResetCredit_target"
        )
        XCTAssertNil(CodexUsageMapper.resetCreditID(in: body, expiringAt: Self.expiry.addingTimeInterval(3600)))
    }

    func testCreditMatchingSkipsNonAvailableStatusButKeepsMissingStatus() throws {
        let redeemed = try XCTUnwrap(ProviderParse.jsonObject(Self.listBody(status: "redeemed")))
        XCTAssertNil(CodexUsageMapper.resetCreditID(in: redeemed, expiringAt: Self.expiry))

        let noStatus = try XCTUnwrap(ProviderParse.jsonObject(Data(
            #"{"credits": [{"id": "RateLimitResetCredit_bare", "expires_at": \#(Self.expiry.timeIntervalSince1970)}]}"#.utf8
        )))
        XCTAssertEqual(CodexUsageMapper.resetCreditID(in: noStatus, expiringAt: Self.expiry), "RateLimitResetCredit_bare")
    }

    func testClaimMatchesCreditAndConsumesItWithTheAccountsLogin() async throws {
        let http = makeHTTP()
        let runtime = try makeRuntime(http: http)

        let outcome = await runtime.claimReset(.codexCredit(Self.expiry), requestID: "redeem-1")

        XCTAssertEqual(outcome, .success)
        XCTAssertEqual(http.requests.map(\.url), [CodexUsageClient.resetCreditsURL, CodexUsageClient.consumeResetCreditURL])
        XCTAssertEqual(http.requests.map { $0.headers["Authorization"] }, ["Bearer token-123", "Bearer token-123"])
        XCTAssertEqual(http.requests.map { $0.headers["ChatGPT-Account-Id"] }, ["acct-456", "acct-456"])
        XCTAssertEqual(http.requests.last?.method, "POST")
        XCTAssertEqual(http.requests.last?.headers["Content-Type"], "application/json")
        let payload = try XCTUnwrap(http.requests.last?.jsonBody as? [String: String])
        XCTAssertEqual(payload["credit_id"], "RateLimitResetCredit_target", "the freshly matched id, by expiry")
        XCTAssertEqual(payload["redeem_request_id"], "redeem-1", "the caller's idempotency key, verbatim")
    }

    func testAClaimRefusedWithACutShortTokenRenewsTheSignInOnceAndRetries() async throws {
        let http = RoutingHTTPClient { request in
            switch request.url {
            case CodexLogin.tokenURL:
                return .json(#"{"access_token":"token-new","refresh_token":"refresh-new"}"#)
            case _ where request.headers["Authorization"] == "Bearer token-123":
                return .status(401)
            case CodexUsageClient.resetCreditsURL:
                return HTTPResponse(statusCode: 200, headers: [:], body: Self.listBody())
            default:
                return HTTPResponse(statusCode: 200, headers: [:], body: Self.consumeBody(code: "reset"))
            }
        }
        let runtime = try makeRuntime(http: http, credential: .oauth(OAuthTokens(
            accessToken: "token-123", refreshToken: "refresh-123", extras: ["chatgpt_account_id": "acct-456"]
        )))

        let outcome = await runtime.claimReset(.codexCredit(Self.expiry), requestID: "redeem-1")

        XCTAssertEqual(outcome, .success)
        XCTAssertEqual(http.requests.map(\.url), [
            CodexUsageClient.resetCreditsURL, CodexLogin.tokenURL, CodexUsageClient.resetCreditsURL, CodexUsageClient.consumeResetCreditURL
        ])
        XCTAssertEqual(http.requests.last?.headers["Authorization"], "Bearer token-new")
    }

    func testClaimFailuresCollapseToFriendlyOutcomes() async throws {
        let noRequests = RoutingHTTPClient { request in
            XCTFail("no request should be sent without a credential: \(request.url)")
            return .status(500)
        }
        let cases: [(name: String, runtime: AccountProviderRuntime, expected: ResetClaimOutcome)] = [
            ("list down", try makeRuntime(http: makeHTTP(listStatus: 503)), .failed(.refused)),
            ("list rejected", try makeRuntime(http: makeHTTP(listStatus: 401)), .failed(.signInExpired)),
            ("consume down", try makeRuntime(http: makeHTTP(consumeStatus: 500, consumeBody: Data("gateway error".utf8))),
             .failed(.refused)),
            ("signed out", try makeRuntime(http: noRequests, credential: nil), .failed(.signInExpired))
        ]

        for entry in cases {
            let outcome = await entry.runtime.claimReset(.codexCredit(Self.expiry), requestID: "redeem-1")
            XCTAssertEqual(outcome, entry.expected, entry.name)
        }
    }

    func testLostConsumeAnswerIsRetriedWithTheSameKeyAndCredit() async throws {
        let consumed = TestSwitch(false)
        let http = RoutingHTTPClient { request in
            switch request.url {
            case CodexUsageClient.resetCreditsURL:
                let body = consumed.value ? Data(#"{"credits": [], "available_count": 0}"#.utf8) : Self.listBody()
                return HTTPResponse(statusCode: 200, headers: [:], body: body)
            case CodexUsageClient.consumeResetCreditURL:
                guard consumed.value else {
                    consumed.value = true
                    throw URLError(.networkConnectionLost)
                }
                return HTTPResponse(statusCode: 200, headers: [:], body: Self.consumeBody(code: "already_redeemed"))
            default:
                XCTFail("unexpected request: \(request.url)")
                return .status(500)
            }
        }
        let runtime = try makeRuntime(http: http)

        let first = await runtime.claimReset(.codexCredit(Self.expiry), requestID: "redeem-1")
        let retry = await runtime.claimReset(.codexCredit(Self.expiry), requestID: "redeem-1")

        XCTAssertEqual(first, .failed(.connection))
        XCTAssertEqual(retry, .success, "already_redeemed proves the original claim landed")
        XCTAssertEqual(http.requests.filter { $0.url == CodexUsageClient.resetCreditsURL }.count, 1, "the replay skips matching")
        let replay = try XCTUnwrap(http.requests.last)
        let payload = try XCTUnwrap(replay.jsonBody as? [String: String])
        XCTAssertEqual(payload["credit_id"], "RateLimitResetCredit_target", "the originally matched credit id")
        XCTAssertEqual(payload["redeem_request_id"], "redeem-1")
    }

    func testRefreshReadsEachCreditsExpiryWithTheAccountsLogin() async throws {
        let http = RoutingHTTPClient { request in
            switch request.url {
            case CodexUsageClient.usageURL:
                return .json(#"{"rate_limit_reset_credits":{"available_count":2}}"#)
            case CodexUsageClient.resetCreditsURL:
                return HTTPResponse(statusCode: 200, headers: [:], body: Self.listBody())
            default:
                return .status(404)
            }
        }
        let runtime = try makeRuntime(http: http)

        let snapshot = try await runtime.refresh().get()

        XCTAssertEqual(snapshot.line(label: "Rate Limit Resets"), resetsRow(2, expiring: [Self.expiry, Self.expiry.addingTimeInterval(999_999)]))
        let creditsRequest = try XCTUnwrap(http.requests.first { $0.url == CodexUsageClient.resetCreditsURL })
        XCTAssertEqual(creditsRequest.headers["Authorization"], "Bearer token-123")
        XCTAssertEqual(creditsRequest.headers["ChatGPT-Account-Id"], "acct-456")
    }

    func testAClaimThatFindsNoCreditMakesItsRefreshReadTheListAgain() async throws {
        let spent = TestSwitch(false)
        let http = RoutingHTTPClient { request in
            switch request.url {
            case CodexUsageClient.usageURL:
                let count = spent.value ? 0 : 1
                return .json(#"{"rate_limit_reset_credits":{"available_count":\#(count)}}"#)
            case CodexUsageClient.resetCreditsURL:
                let body = spent.value ? Data(#"{"credits": [], "available_count": 0}"#.utf8) : Self.listBody()
                return HTTPResponse(statusCode: 200, headers: [:], body: body)
            default:
                return .status(404)
            }
        }
        let runtime = try makeRuntime(http: http)
        _ = try await runtime.refresh().get()
        spent.value = true

        let outcome = await runtime.claimReset(.codexCredit(Self.expiry), requestID: "redeem-1")
        let snapshot = try await runtime.refresh().get()

        XCTAssertEqual(outcome, .noCredit)
        XCTAssertFalse(http.requests.contains { $0.url == CodexUsageClient.consumeResetCreditURL }, "no consume POST is ever sent")
        XCTAssertEqual(http.requests.count { $0.url == CodexUsageClient.resetCreditsURL }, 3, "the pass, the claim, and the claim's refresh")
        XCTAssertEqual(snapshot.line(label: "Rate Limit Resets"), resetsRow(0, expiring: []))
    }

    func testRefreshFallsBackToTheUsageCountWhenTheCreditListFails() async throws {
        let http = RoutingHTTPClient { request in
            switch request.url {
            case CodexUsageClient.usageURL:
                return .json(#"{"rate_limit_reset_credits":{"available_count":1}}"#)
            case CodexUsageClient.resetCreditsURL:
                throw URLError(.timedOut)
            default:
                return .status(404)
            }
        }
        let runtime = try makeRuntime(http: http)

        let snapshot = try await runtime.refresh().get()

        XCTAssertEqual(snapshot.line(label: "Rate Limit Resets"), resetsRow(1, expiring: []))
    }

    func testCodexClaimRereadsTheUsageAndTheResetCountAtOnce() async throws {
        let http = Self.oneCreditHTTP()
        let runtime = try makeRuntime(http: http)
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults())
        let descriptor = try XCTUnwrap(runtime.widgetDescriptors.first { $0.sample.showsResetExpiries })
        await store.refreshAll()
        XCTAssertEqual(store.data(for: descriptor).unboundedDetail, "1 available")
        XCTAssertEqual(store.data(for: descriptor).expiriesAt, [Self.expiry])

        let refreshed = expectation(description: "the post-claim refresh")
        let service = try XCTUnwrap(runtime.resetClaimService {
            defer { refreshed.fulfill() }
            return await store.refresh(providerID: runtime.provider.id, force: true)
        })
        let sentBefore = http.requests.count
        let outcome = await service.claim(Self.credit, requestID: "redeem-1")
        await fulfillment(of: [refreshed], timeout: 1)

        XCTAssertEqual(outcome, .success)
        XCTAssertEqual(
            http.requests.dropFirst(sentBefore).map(\.url),
            [CodexUsageClient.resetCreditsURL, CodexUsageClient.consumeResetCreditURL, CodexUsageClient.usageURL, CodexUsageClient.resetCreditsURL]
        )
        XCTAssertEqual(store.data(for: descriptor).unboundedDetail, "0 available")
        XCTAssertEqual(store.data(for: descriptor).expiriesAt, [])
    }

    func testACodexClaimReturnsBeforeItsRefreshRuns() async throws {
        let runtime = try makeRuntime(http: Self.oneCreditHTTP())
        let refreshes = TestSwitch(0)
        let gate = HeldResponse()
        let refreshed = expectation(description: "the post-claim refresh")
        let service = try XCTUnwrap(runtime.resetClaimService {
            await gate.hold()
            refreshes.value += 1
            refreshed.fulfill()
            return .refreshed
        })

        let outcome = await service.claim(Self.credit, requestID: "redeem-1")

        XCTAssertEqual(outcome, .success)
        XCTAssertEqual(refreshes.value, 0, "the claim's result shows before the refresh drops the spent row")
        await gate.release()
        await fulfillment(of: [refreshed], timeout: 5)
        XCTAssertEqual(refreshes.value, 1)
    }

    private nonisolated static let credit = ResetItem(kind: .full, expiresAt: expiry, claim: .codexCredit(expiry))

    /// An account holding one credit, which a claim spends.
    private nonisolated static func oneCreditHTTP() -> RoutingHTTPClient {
        let claimed = TestSwitch(false)
        return RoutingHTTPClient { request in
            let available = claimed.value ? 0 : 1
            switch request.url {
            case CodexUsageClient.usageURL:
                return .json(#"{"rate_limit_reset_credits":{"available_count":\#(available)}}"#)
            case CodexUsageClient.resetCreditsURL:
                let credit = #"{"id":"RateLimitResetCredit_1","status":"available","expires_at":"\#(OpenUsageISO8601.string(from: expiry))"}"#
                return .json(#"{"available_count":\#(available),"credits":[\#(available == 1 ? credit : "")]}"#)
            case CodexUsageClient.consumeResetCreditURL:
                claimed.value = true
                return .json(#"{"code":"reset"}"#)
            default:
                return .status(404)
            }
        }
    }

    private func resetsRow(_ count: Double, expiring expiries: [Date]) -> MetricLine {
        .values(label: "Rate Limit Resets", values: [MetricValue(number: count, kind: .count, label: "available")], expiriesAt: expiries)
    }

    private func makeHTTP(
        listStatus: Int = 200,
        consumeStatus: Int = 200,
        consumeBody: Data = consumeBody(code: "reset")
    ) -> RoutingHTTPClient {
        RoutingHTTPClient { request in
            switch request.url {
            case CodexUsageClient.resetCreditsURL:
                return HTTPResponse(statusCode: listStatus, headers: [:], body: Self.listBody())
            case CodexUsageClient.consumeResetCreditURL:
                return HTTPResponse(statusCode: consumeStatus, headers: [:], body: consumeBody)
            default:
                XCTFail("unexpected request: \(request.url)")
                return .status(500)
            }
        }
    }

    private func makeRuntime(
        http: RoutingHTTPClient,
        credential: AccountCredential? = .oauth(OAuthTokens(accessToken: "token-123", extras: ["chatgpt_account_id": "acct-456"]))
    ) throws -> AccountProviderRuntime {
        let account = Account(kind: .codex, label: "Work")
        let vault = InMemoryCredentialVault()
        if let credential { try vault.save(credential, for: account.id) }
        return AccountProviderRuntime(account: account, vault: vault, http: http)
    }
}
