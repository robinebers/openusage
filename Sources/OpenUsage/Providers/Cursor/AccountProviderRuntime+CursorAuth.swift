import Foundation

extension AccountProviderRuntime {
    /// Cursor's access token is a 60-day JWT that is also its refresh token, so the sign-in dies at that
    /// JWT's `exp`. Refreshing a week early keeps the account alive when the Mac is off around expiry.
    static let cursorRefreshLead: TimeInterval = 7 * 86_400

    func cursorTokens(_ credential: AccountCredential) async throws -> OAuthTokens {
        guard case .oauth(let tokens) = credential else { throw ProviderError.invalidResponse }
        guard let expiresAt = tokens.expiresAt else { return tokens }
        if expiresAt.addingTimeInterval(-Self.cursorRefreshLead) <= now(), !earlyRenewalIsHeld(expiresAt: expiresAt) {
            do {
                return try await refreshCursorTokens(tokens)
            } catch let error where expiresAt > now() {
                holdEarlyRenewal(after: error)
                AppLog.warn(
                    LogTag.plugin("cursor"),
                    "\(account.cardID) early token refresh failed; keeping the current token: \(error.logDescription)"
                )
            }
        }
        return tokens
    }

    /// Trades the refresh token at `/oauth/token` for a new 60-day access token and saves it. Cursor
    /// answers with `access_token` and no `refresh_token`. The new JWT then works as the next refresh
    /// token, the same way the login poll pairs them. `shouldLogout` means Cursor ended the session.
    func refreshCursorTokens(_ tokens: OAuthTokens) async throws -> OAuthTokens {
        guard let refreshToken = tokens.refreshToken else { throw ProviderError.signInExpired(.cursor) }
        let response = try await LoginHTTP.postJSON(CursorUsageClient.refreshURL, fields: [
            "grant_type": "refresh_token",
            "client_id": CursorUsageClient.clientID,
            "refresh_token": refreshToken
        ], using: http)
        if ProviderParse.jsonObject(response.body)?["shouldLogout"] as? Bool == true { throw ProviderError.signInExpired(.cursor) }
        let token = try OAuthTokenResponse(renewal: response, kind: .cursor)
        var refreshed = tokens
        refreshed.accessToken = token.accessToken
        refreshed.refreshToken = token.refreshToken ?? token.accessToken
        refreshed.expiresAt = ProviderParse.jwtExpiry(token.accessToken)
        await saveRenewal(refreshed)
        return refreshed
    }
}
