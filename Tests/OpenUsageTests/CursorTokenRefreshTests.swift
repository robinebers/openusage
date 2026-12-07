import XCTest
@testable import OpenUsage

/// Cursor's access token is a 60-day JWT that is also its refresh token. The login poll returns the
/// same JWT for both. `/oauth/token` answers with a new `access_token` and no `refresh_token`.
/// These shapes come from the live API on 2026-10-23. The tokens here are fake.
@MainActor
final class CursorTokenRefreshTests: XCTestCase {
    nonisolated private static let expiry = Date(timeIntervalSince1970: 4_000_000_000)
    nonisolated private static let newExpiry = expiry.addingTimeInterval(60 * 86_400)
    nonisolated private static let oldToken = fakeJWT(exp: expiry, user: "old")
    nonisolated private static let newToken = fakeJWT(exp: newExpiry, user: "new")

    nonisolated private static func fakeJWT(exp: Date, user: String) -> String {
        unsignedJWT(#"{"sub":"auth0|user_\#(user)","exp":\#(Int(exp.timeIntervalSince1970)),"type":"session"}"#)
    }

    nonisolated private static let refreshed = HTTPResponse.json(#"{"access_token":"\#(newToken)","id_token":"fake","shouldLogout":false}"#)

    private struct Harness {
        let runtime: AccountProviderRuntime
        let http: RoutingHTTPClient

        @MainActor var stored: OAuthTokens? {
            guard case .oauth(let tokens)? = try? runtime.vault.load(runtime.account.id) else { return nil }
            return tokens
        }

        var refreshRequests: [HTTPRequest] { http.requests.filter { $0.url == CursorUsageClient.refreshURL } }

        var usageTokens: [String?] {
            http.requests.filter { $0.url == CursorUsageClient.usageURL }
                .map { $0.headers["Authorization"]?.replacingOccurrences(of: "Bearer ", with: "") }
        }
    }

    private func harness(stored: OAuthTokens, now: Date, refresh: HTTPResponse, acceptedTokens: Set<String>) throws -> Harness {
        let http = RoutingHTTPClient { request in
            switch request.url {
            case CursorUsageClient.refreshURL: return refresh
            case CursorUsageClient.usageURL:
                let token = request.headers["Authorization"]?.replacingOccurrences(of: "Bearer ", with: "") ?? ""
                return acceptedTokens.contains(token) ? .json(CursorFixtures.individualUsage) : .json("{}", status: 401)
            case CursorUsageClient.planURL: return .json(#"{"planInfo":{"planName":"Pro"}}"#)
            default: return .json("{}", status: 404)
            }
        }
        let runtime = try AccountProviderRuntime.forTesting(.cursor, label: "Cursor Account", credential: .oauth(stored), http: http, now: { now })
        return Harness(runtime: runtime, http: http)
    }

    private func assertRefreshedAndSaved(_ harness: Harness, file: StaticString = #filePath, line: UInt = #line) throws {
        let request = try XCTUnwrap(harness.refreshRequests.first, "no refresh request", file: file, line: line)
        let body = try XCTUnwrap(request.jsonBody as? [String: String])
        XCTAssertEqual(body["grant_type"], "refresh_token", file: file, line: line)
        XCTAssertEqual(body["client_id"], CursorUsageClient.clientID, file: file, line: line)
        XCTAssertEqual(body["refresh_token"], Self.oldToken, file: file, line: line)
        XCTAssertEqual(
            harness.stored,
            OAuthTokens(accessToken: Self.newToken, refreshToken: Self.newToken, expiresAt: Self.newExpiry),
            file: file, line: line
        )
    }

    func testLoginSavesTheAccessTokensExpiry() async throws {
        let http = RoutingHTTPClient { _ in
            .json(#"{"accessToken":"\#(Self.oldToken)","refreshToken":"\#(Self.oldToken)"}"#)
        }

        let result = try await CursorLogin(http: http).login(prompt: { _ in }, pastedCode: AsyncStream { $0.finish() })

        guard case .oauth(let tokens) = result.credential else { return XCTFail("Expected OAuth tokens") }
        XCTAssertEqual(tokens.expiresAt, Self.expiry)
    }

    func testTokenNearExpiryIsRefreshedFirstAndSaved() async throws {
        let harness = try harness(
            stored: OAuthTokens(accessToken: Self.oldToken, refreshToken: Self.oldToken, expiresAt: Self.expiry),
            now: Self.expiry.addingTimeInterval(-86_400),
            refresh: Self.refreshed,
            acceptedTokens: [Self.newToken]
        )

        _ = try await harness.runtime.refresh().get()

        XCTAssertEqual(harness.usageTokens, [Self.newToken])
        try assertRefreshedAndSaved(harness)
    }

    func testRejectedTokenIsRefreshedOnceAndRetried() async throws {
        let harness = try harness(
            stored: OAuthTokens(accessToken: Self.oldToken, refreshToken: Self.oldToken, expiresAt: Self.expiry),
            now: Self.expiry.addingTimeInterval(-30 * 86_400),
            refresh: Self.refreshed,
            acceptedTokens: [Self.newToken]
        )

        _ = try await harness.runtime.refresh().get()

        XCTAssertEqual(harness.usageTokens, [Self.oldToken, Self.newToken])
        try assertRefreshedAndSaved(harness)
        XCTAssertEqual(
            Set(harness.http.requests.compactMap { $0.headers["Cookie"] }), ["WorkosCursorSessionToken=user_new%3A%3A\(Self.newToken)"],
            "the reads that follow are signed for the renewed token's user"
        )
    }

    func testRejectedTokenReadsAsExpiredSignIn() async throws {
        let harness = try harness(
            stored: OAuthTokens(accessToken: Self.oldToken, refreshToken: Self.oldToken, expiresAt: Self.expiry),
            now: Self.expiry.addingTimeInterval(-30 * 86_400),
            refresh: Self.refreshed,
            acceptedTokens: []
        )

        let snapshot = await harness.runtime.refresh()

        guard let text = snapshot.failure?.message else { return XCTFail("Expected an error snapshot") }
        XCTAssertEqual(text, ProviderError.signInExpired(.cursor).localizedDescription)
        XCTAssertEqual(harness.usageTokens, [Self.oldToken, Self.newToken], "the renewed token is rejected too")
    }

    func testFailedRefreshOfExpiredTokenReadsAsExpiredSignIn() async throws {
        let harness = try harness(
            stored: OAuthTokens(accessToken: Self.oldToken, refreshToken: Self.oldToken, expiresAt: Self.expiry),
            now: Self.expiry.addingTimeInterval(3_600),
            refresh: .json(#"{"access_token":"","id_token":"","shouldLogout":true}"#),
            acceptedTokens: []
        )

        let snapshot = await harness.runtime.refresh()

        XCTAssertEqual(harness.refreshRequests.count, 1)
        guard let text = snapshot.failure?.message else { return XCTFail("Expected an error snapshot") }
        XCTAssertEqual(text, "Grok Build sign-in expired. Sign in again to keep reading usage.")
        XCTAssertEqual(harness.stored?.accessToken, Self.oldToken)
    }

    func testOverlappingRefreshesShareOneRenewal() async throws {
        let renewal = HeldResponse()
        let http = RoutingHTTPClient { request in
            switch request.url {
            case CursorUsageClient.refreshURL:
                await renewal.hold()
                return Self.refreshed
            case CursorUsageClient.usageURL: return .json(CursorFixtures.individualUsage)
            case CursorUsageClient.planURL: return .json(#"{"planInfo":{"planName":"Pro"}}"#)
            default: return .json("{}", status: 404)
            }
        }
        let stored = OAuthTokens(accessToken: Self.oldToken, refreshToken: Self.oldToken, expiresAt: Self.expiry)
        let now = Self.expiry.addingTimeInterval(-86_400)
        let runtime = try AccountProviderRuntime.forTesting(.cursor, label: "Cursor Account", credential: .oauth(stored), http: http, now: { now })
        let harness = Harness(runtime: runtime, http: http)

        let first = Task { await runtime.refresh() }
        await renewal.waitUntilHeld()
        let second = Task { await runtime.refresh() }
        try await Task.sleep(for: .milliseconds(50))
        await renewal.release()
        _ = try await (first.value.get(), second.value.get())

        XCTAssertEqual(harness.refreshRequests.count, 1, "the second refresh waits for the first one's renewal")
        XCTAssertEqual(harness.usageTokens, [Self.newToken, Self.newToken])
    }

    func testFailedEarlyRefreshKeepsTheStillValidToken() async throws {
        let harness = try harness(
            stored: OAuthTokens(accessToken: Self.oldToken, refreshToken: Self.oldToken, expiresAt: Self.expiry),
            now: Self.expiry.addingTimeInterval(-86_400),
            refresh: .json("{}", status: 503),
            acceptedTokens: [Self.oldToken]
        )

        _ = try await harness.runtime.refresh().get()

        XCTAssertEqual(harness.refreshRequests.count, 1)
        XCTAssertEqual(harness.usageTokens, [Self.oldToken])
        XCTAssertEqual(harness.stored?.accessToken, Self.oldToken)
    }
}
