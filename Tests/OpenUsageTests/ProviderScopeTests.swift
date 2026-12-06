import Foundation
import XCTest
@testable import OpenUsage

/// A refresh never asks for more than the sign-in did: Claude's refresh sends the sign-in's own scope
/// string, and the others send no `scope`, which OAuth reads as the granted set. `ProviderLoginTests`
/// pins the scope string each sign-in sends.
final class ProviderScopeTests: XCTestCase {
    func testClaudeRefreshAsksForTheSignInScopes() async throws {
        let http = Self.tokenEndpoint()

        _ = try await ClaudeLogin.refresh("refresh", http: http, now: Date())

        let request = try XCTUnwrap(http.requests.first)
        let body = try XCTUnwrap(request.jsonBody)
        XCTAssertEqual(body["scope"] as? String, "user:profile user:inference")
        XCTAssertEqual(body["client_id"] as? String, ClaudeLogin.clientID)
    }

    func testClaudeRefreshOfAProfileOnlySignInFallsBackToItsOwnScopes() async throws {
        let http = RoutingHTTPClient { request in
            let body = try XCTUnwrap(request.jsonBody)
            return body["scope"] as? String == "user:profile"
                ? .json(#"{"access_token":"new","expires_in":3600}"#)
                : .json(#"{"error":"invalid_scope"}"#, status: 400)
        }

        let grant = try await ClaudeLogin.refresh("refresh", http: http, now: Date())

        XCTAssertEqual(grant.accessToken, "new")
        let scopes = try http.requests.map { request in
            try XCTUnwrap(request.jsonBody)["scope"] as? String
        }
        XCTAssertEqual(scopes, ["user:profile user:inference", "user:profile"])
    }

    func testGrokRefreshSendsNoScope() async throws {
        let http = Self.tokenEndpoint()

        _ = try await GrokLogin.refresh("refresh", http: http, now: Date())

        XCTAssertNil(try XCTUnwrap(http.requests.first).formFields["scope"])
    }

    private static func tokenEndpoint() -> RoutingHTTPClient {
        RoutingHTTPClient { _ in
            .json(#"{"access_token":"new","expires_in":3600}"#)
        }
    }
}
