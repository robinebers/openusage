import Foundation
import os
import XCTest
@testable import OpenUsage

private struct OAuthProvider {
    let kind: ProviderKind
    let tokenURL: URL
    let usageURL: URL
    let usage: String
}

/// A usage read the provider answers with 401 renews the sign-in once through the account's own refresh
/// token and is retried with the new access token; a second 401 is the expired sign-in, and no other
/// answer renews.
@MainActor
final class UnauthorizedUsageReadTests: XCTestCase {
    private static let providers = [
        OAuthProvider(
            kind: .claude, tokenURL: ClaudeLogin.tokenURL, usageURL: ClaudeUsageClient.usageURL,
            usage: ProviderFixtures.claudeUsage
        ),
        OAuthProvider(kind: .codex, tokenURL: CodexLogin.tokenURL, usageURL: CodexUsageClient.usageURL, usage: #"{"rate_limit":{}}"#),
        OAuthProvider(
            kind: .grok, tokenURL: GrokLogin.tokenURL, usageURL: GrokUsageClient.creditsConfigURL,
            usage: #"{"config":{"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","start":"2026-06-30T21:36:52+00:00","end":"2026-07-07T21:36:52+00:00"},"creditUsagePercent":40}}"#
        ),
        OAuthProvider(
            kind: .amp, tokenURL: AmpLogin.authenticateURL, usageURL: AmpUsageClient.balanceURL,
            usage: #"{"ok":true,"result":{"displayText":"Signed in as amp@example.com (example)\nIndividual credits: $57.45 remaining - https://ampcode.com/settings"}}"#
        ),
        OAuthProvider(
            kind: .opencodeGo, tokenURL: OpenCodeLogin.tokenURL, usageURL: OpenCodeUsageClient.usageURL,
            usage: ProviderFixtures.openCodeUsage
        )
    ]

    func testA401RenewsTheSignInOnceAndRetriesTheReadWithTheNewToken() async throws {
        for provider in Self.providers {
            for expiresAt in [nil, Date().addingTimeInterval(3600)] {
                let name = "\(provider.kind) expiring \(expiresAt == nil ? "at an unknown time" : "in an hour")"
                let (result, http, saved) = try await Self.refresh(provider, expiresAt: expiresAt) { attempt in
                    attempt == 1 ? .status(401) : .json(provider.usage)
                }
                XCTAssertNil(result.failure?.message, name)
                XCTAssertEqual(http.requests.count { $0.url == provider.tokenURL }, 1, name)
                XCTAssertEqual(
                    http.requests.filter { $0.url == provider.usageURL }.map { $0.headers["Authorization"] },
                    ["Bearer old-access", "Bearer new-access"], name
                )
                XCTAssertEqual(saved?.accessToken, "new-access", name)
                XCTAssertEqual(saved?.refreshToken, "rotated-refresh", name)
            }
        }
    }

    func testASecondUnauthorizedAnswerIsTheExpiredSignIn() async throws {
        for provider in Self.providers {
            let (result, http, saved) = try await Self.refresh(provider, expiresAt: nil) { _ in
                .status(401)
            }
            XCTAssertEqual(result.failure?.message, ProviderError.signInExpired(provider.kind).localizedDescription, "\(provider.kind)")
            XCTAssertEqual(http.requests.count { $0.url == provider.tokenURL }, 1, "\(provider.kind): renewed once, never in a loop")
            XCTAssertEqual(http.requests.count { $0.url == provider.usageURL }, 2, "\(provider.kind)")
            XCTAssertEqual(saved?.accessToken, "new-access", "\(provider.kind): the grant the provider gave is kept")
        }
    }

    func testOnlyA401RenewsTheSignIn() async throws {
        for provider in Self.providers {
            for status in [403, 429, 500] {
                let name = "\(provider.kind) \(status)"
                let (result, http, saved) = try await Self.refresh(provider, expiresAt: nil) { _ in
                    .status(status)
                }
                XCTAssertNotNil(result.failure, name)
                XCTAssertEqual(http.requests.count { $0.url == provider.tokenURL }, 0, name)
                XCTAssertEqual(http.requests.count { $0.url == provider.usageURL }, 1, name)
                XCTAssertEqual(saved?.accessToken, "old-access", name)
            }
        }
    }

    private static func refresh(
        _ provider: OAuthProvider, expiresAt: Date?, usage: @escaping @Sendable (Int) -> HTTPResponse
    ) async throws -> (result: Result<ProviderSnapshot, RefreshFailure>, http: RoutingHTTPClient, saved: OAuthTokens?) {
        let attempts = OSAllocatedUnfairLock(initialState: 0)
        let http = RoutingHTTPClient { request in
            switch request.url {
            case provider.tokenURL: .json(#"{"access_token":"new-access","refresh_token":"rotated-refresh","expires_in":3600}"#)
            case provider.usageURL: usage(attempts.withLock { $0 += 1; return $0 })
            default: .status(404)
            }
        }
        let runtime = try AccountProviderRuntime.forTesting(
            provider.kind, label: "Personal",
            credential: .oauth(OAuthTokens(accessToken: "old-access", refreshToken: "old-refresh", expiresAt: expiresAt)), http: http
        )
        let result = await runtime.refresh()
        guard case .oauth(let saved)? = try runtime.vault.load(runtime.account.id) else { return (result, http, nil) }
        return (result, http, saved)
    }
}
