import Foundation

extension AccountProviderRuntime {
    /// Reads the banked resets at most once an hour. A failure here only costs the Limit Resets row,
    /// never the meters.
    func zaiResets(apiKey: String) async -> [ZAIReset]? {
        guard zaiResetsRead.isDue(at: now()) else { return unexpiredZAIResets }
        do {
            zaiResetsRead.record(try await readZAIResets(apiKey: apiKey), at: now())
        } catch {
            AppLog.warn(
                LogTag.plugin("zai"),
                "\(account.cardID) reset list fetch failed; retrying in an hour: \(error.logDescription)"
            )
            zaiResetsRead.record(nil, at: now())
        }
        return unexpiredZAIResets
    }

    /// The last list read, less the resets that have expired since.
    var unexpiredZAIResets: [ZAIReset]? {
        zaiResetsRead.value?.filter { $0.expiresAt > now() }
    }

    /// Spends exactly the record the user confirmed, and only while it is still its window's earliest.
    /// Anything else answers `noCredit`, and the refresh after it shows the list to confirm again. A
    /// request whose answer never arrives is not retried. The post-claim refresh rereads the list, and so
    /// does the next refresh when that one is turned away, since the claim marks the list as out of date.
    func claimZAIReset(_ reset: ZAIReset, requestID: String) async throws -> ResetClaimOutcome {
        guard account.kind == .zai, account.zaiTeam == nil else { return .noCredit }
        guard case .apiKey(let apiKey) = try await loadCredential() else { throw ProviderError.invalidResponse }
        guard try await readZAIResets(apiKey: apiKey).first(where: { $0.window == reset.window }) == reset else {
            AppLog.warn(LogTag.plugin("zai"), "\(account.cardID) reset claim: the confirmed reset is no longer its window's earliest")
            zaiResetsRead.forget()
            return .noCredit
        }
        let response = try await ZAIUsageClient(http: http).useReset(reset, requestID: requestID, apiKey: apiKey)
        let outcome = logged(ZAIResetsMapper.claimOutcome(from: response), answering: response)
        if outcome == .success { zaiResetsRead.forget() }
        return outcome
    }

    private func readZAIResets(apiKey: String) async throws -> [ZAIReset] {
        let response = try await ZAIUsageClient(http: http).fetchResets(apiKey: apiKey)
        try ProviderError.requireSuccess(response, kind: .zai)
        return try ZAIResetsMapper.resets(from: response.body, now: now())
    }
}
