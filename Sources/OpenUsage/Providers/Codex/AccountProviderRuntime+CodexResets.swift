import Foundation

extension AccountProviderRuntime {
    func codexResetCredits(after usage: HTTPResponse, accessToken: String, accountID: String?) async -> HTTPResponse? {
        guard (200..<300).contains(usage.statusCode) else { return nil }
        guard codexResetCreditsRead.isDue(at: now()) else { return codexResetCreditsRead.value }
        do {
            let response = try await CodexUsageClient(http: http).fetchResetCredits(accessToken: accessToken, accountID: accountID)
            codexResetCreditsRead.record((200..<300).contains(response.statusCode) ? response : nil, at: now())
        } catch {
            AppLog.warn(
                LogTag.plugin("codex"),
                "\(account.cardID) reset-credit fetch failed; retrying in an hour: \(error.logDescription)"
            )
            codexResetCreditsRead.record(nil, at: now())
        }
        return codexResetCreditsRead.value
    }

    func claimCodexResetCredit(expiringAt expiry: Date, redeemRequestID: String) async throws -> ResetClaimOutcome {
        var tokens = try await freshTokens(try await loadCredential(), grant: CodexLogin.refresh)
        let client = CodexUsageClient(http: http)
        let accountID = tokens.extras["chatgpt_account_id"]
        codexResetCreditsRead.forget()

        // A retry of a key that already matched replays the same (key, credit) pair instead of matching
        // again: after a consume whose answer was lost, the credit is gone from the list, and only the
        // replay lets the server's `already_redeemed` prove the claim landed.
        let creditID: String
        if let matched = codexMatchedCreditIDs[redeemRequestID] {
            creditID = matched
        } else {
            let list: HTTPResponse
            (tokens, list) = try await authorizedRead(.oauth(tokens), grant: CodexLogin.refresh) { tokens in
                try await client.fetchResetCredits(accessToken: tokens.accessToken, accountID: accountID)
            }
            let body = try ProviderError.requireSuccessJSON(list, kind: .codex)
            guard let matched = CodexUsageMapper.resetCreditID(in: body, expiringAt: expiry) else {
                AppLog.warn(LogTag.plugin("codex"), "\(account.cardID) reset claim: no available credit matches the picked expiry")
                return .noCredit
            }
            codexMatchedCreditIDs[redeemRequestID] = matched
            creditID = matched
        }

        let response = try await authorizedRead(.oauth(tokens), grant: CodexLogin.refresh) { tokens in
            try await client.consumeResetCredit(
                accessToken: tokens.accessToken, accountID: accountID,
                creditID: creditID, redeemRequestID: redeemRequestID
            )
        }.response
        return logged(CodexUsageMapper.resetClaimOutcome(from: response), answering: response)
    }
}
