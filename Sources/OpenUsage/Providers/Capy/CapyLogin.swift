import Foundation

/// Capy accounts sign in the way capy.ai does: Clerk, in a sign-in window of OpenUsage's own. The window's
/// Clerk client token renews the short-lived session token, the way Capy's web app renews it.
struct CapyLogin: ProviderLogin {
    static let clerkBase = URL(string: "https://clerk.capy.ai/v1/")!
    static let signInURL = URL(string: "https://accounts.capy.ai/sign-in?redirect_url=https%3A%2F%2Fcapy.ai%2F")!
    static let sessionKey = "clerk_session_id"
    static let organizationKey = "capy_organization_id"

    var http: any HTTPClient = URLSessionHTTPClient()
    /// Shows the sign-in window and answers with Clerk's client token once someone has signed in.
    var signIn: @Sendable (@escaping @Sendable (LoginPrompt) async -> Void) async throws -> String = { prompt in
        try await CapySignInWindow.signIn(at: CapyLogin.signInURL, prompt: prompt)
    }

    func login(prompt: @Sendable (LoginPrompt) async -> Void, pastedCode: AsyncStream<String>) async throws -> (label: String, credential: AccountCredential) {
        let client = try await withoutActuallyEscaping(prompt) { prompt in
            try await signIn { await prompt($0) }
        }
        let session = try await Self.activeSession(client: client, http: http)
        let grant = try await Self.token(session: session, client: client, http: http)
        let organizations = try await CapyUsageClient(http: http).organizations(token: grant.accessToken)
        guard let organization = organizations.first else {
            AppLog.error(LogTag.auth("capy"), "signed in, but the account belongs to no organization")
            throw LoginError.failed("Capy signed you in, but your account isn’t in an organization.")
        }
        return (organization.name ?? ProviderKind.capy.displayName, .oauth(OAuthTokens(
            accessToken: grant.accessToken,
            refreshToken: grant.refreshToken,
            expiresAt: grant.expiresAt,
            extras: [
                Self.sessionKey: session,
                Self.organizationKey: organization.id,
                OAuthTokens.identityKey: "capy:\(organization.id)"
            ]
        )))
    }

    /// A fresh session token for the saved session; the client token comes back renewed when Clerk rotates it.
    static func refresh(session: String) -> @Sendable (String, any HTTPClient, Date) async throws -> OAuthGrant {
        { client, http, _ in
            do {
                return try await token(session: session, client: client, http: http)
            } catch LoginError.requestFailed(let status) where status == 401 || status == 404 {
                throw ProviderError.signInExpired(.capy)
            }
        }
    }

    static func activeSession(client: String, http: any HTTPClient) async throws -> String {
        let response = try await http.get(clerkBase.appending(path: "client"), headers: headers(client: client))
        guard response.isSuccess else { throw LoginError.requestFailed(response.statusCode) }
        guard let body = ProviderParse.jsonObject(response.body)?["response"] as? [String: Any] else {
            throw LoginError.failed("Capy didn’t finish signing you in. Click Try Again to sign in again.")
        }
        let active = (body["sessions"] as? [[String: Any]] ?? []).filter { $0["status"] as? String == "active" }
            .compactMap { ProviderParse.text($0["id"]) }
        guard let session = ProviderParse.text(body["last_active_session_id"]).flatMap({ active.contains($0) ? $0 : nil }) ?? active.first else {
            throw LoginError.failed("Capy didn’t finish signing you in. Click Try Again to sign in again.")
        }
        return session
    }

    static func token(session: String, client: String, http: any HTTPClient) async throws -> OAuthGrant {
        let url = clerkBase.appending(path: "client/sessions/\(session)/tokens")
        let response = try await http.postForm(url, [:], headers: headers(client: client))
        guard response.isSuccess else {
            AppLog.error(LogTag.auth("capy"), "session token request failed with HTTP \(response.statusCode)")
            throw LoginError.requestFailed(response.statusCode)
        }
        guard let jwt = ProviderParse.text(ProviderParse.jsonObject(response.body)?["jwt"]) else { throw LoginError.invalidResponse }
        return OAuthGrant(accessToken: jwt, refreshToken: rotatedClient(response) ?? client, expiresAt: ProviderParse.jwtExpiry(jwt))
    }

    private static func headers(client: String) -> [String: String] {
        ["Cookie": "__client=\(client)", "Origin": "https://capy.ai", "Accept": "application/json"]
    }

    private static func rotatedClient(_ response: HTTPResponse) -> String? {
        guard let cookies = response.header("set-cookie"),
              let match = cookies.firstMatch(of: /(?:^|[,\s])__client=([^;,\s]+)/) else { return nil }
        return String(match.output.1)
    }
}
