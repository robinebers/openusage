import Foundation

extension GrokLogin {
    static func refresh(_ refreshToken: String, http: any HTTPClient, now: Date) async throws -> OAuthGrant {
        let body =
            "grant_type=refresh_token" +
            "&client_id=\(clientID.urlFormEncoded)" +
            "&refresh_token=\(refreshToken.urlFormEncoded)"

        let response = try await http.send(HTTPRequest(
            method: "POST",
            url: tokenURL,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            timeout: 15
        ))
        return try OAuthTokenResponse(renewal: response, kind: .grok).grant(now: now)
    }
}

struct GrokUsageClient: Sendable {
    static let settingsURL = URL(string: "https://cli-chat-proxy.grok.com/v1/settings")!
    static let tokenAuthHeader = "xai-grok-cli"

    static let creditsConfigURL = URL(string: "https://cli-chat-proxy.grok.com/v1/billing?format=credits")!

    var http: any HTTPClient

    func fetchCreditsConfig(accessToken: String) async throws -> HTTPResponse {
        try await get(Self.creditsConfigURL, accessToken: accessToken)
    }

    func fetchSettings(accessToken: String) async throws -> HTTPResponse {
        try await get(Self.settingsURL, accessToken: accessToken)
    }

    private func get(_ url: URL, accessToken: String) async throws -> HTTPResponse {
        try await http.send(HTTPRequest(
            method: "GET",
            url: url,
            headers: [
                "Authorization": "Bearer \(accessToken.trimmingCharacters(in: .whitespacesAndNewlines))",
                "X-XAI-Token-Auth": Self.tokenAuthHeader,
                "Accept": "application/json",
                "User-Agent": "OpenUsage"
            ],
            timeout: 10
        ))
    }
}
