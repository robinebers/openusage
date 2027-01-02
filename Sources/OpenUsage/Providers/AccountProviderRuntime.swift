import Foundation

@MainActor
final class AccountProviderRuntime: ProviderRuntime {
    var account: Account
    private(set) var vault: any CredentialVault
    let http: any HTTPClient
    var antigravityUsage: @Sendable (UUID) async throws -> Data = { try await AntigravityCLI().usage(profile: $0) }
    let now: () -> Date
    var planRead = SecondaryRead<String>()
    var planBodyRead = SecondaryRead<Data>()
    var codexResetCreditsRead = SecondaryRead<HTTPResponse>()
    var zaiResetsRead = SecondaryRead<[ZAIReset]>()
    var cursorMembershipRead = SecondaryRead<String>()
    /// Whether the last read of the visible grants found Model Credits.
    var cursorModelCreditsRead = SecondaryRead<Bool>()
    var nexusUserRead = SecondaryRead<NexusUser>()
    /// Whether the account's Cursor, X and Grok plans are merged, as of the last plan read Cursor answered.
    var cursorPlansMerged = false
    let usageLedger = UsageLedger()
    let cursorUnifiedLedger = UsageLedger()
    let codexCreditsLedger = UsageLedger()
    var claude: ClaudeAccountState
    var codexMatchedCreditIDs: [String: String] = [:]
    var museLastKnown: [MetricLine] = []
    /// One renewal at a time: a provider that rotates refresh tokens refuses a second renewal sent with
    /// the same one, so a caller that needs a renewal while one is in flight waits for its tokens, and a
    /// caller whose tokens another renewal already replaced takes the stored ones.
    private var renewal: Task<OAuthTokens, Error>?
    /// Tokens a renewal granted that the Keychain refused to save. The provider may already have spent
    /// the refresh token they replace, so they stand in for the stored credential until they are saved.
    private var unsavedRenewal: OAuthTokens?
    private var renewalsStopped = false
    /// Set while a new sign-in is proving itself, so nothing else's answer can stand in for its own.
    var isCheckingNewSignIn = false
    private var credentialWrite: Task<Void, Error>?
    /// A token endpoint that rate-limited an early renewal is not asked again for an early one before this.
    private var earlyRenewalNotBefore = Date.distantPast
    /// One Keychain read at a time: a read that blocks, on a prompt nobody answers, holds a thread until
    /// it returns, so a later caller waits for that read instead of blocking another thread. A caller
    /// after a write waits for a read started before it to end, then reads again.
    private var credentialLoad: (task: Task<AccountCredential?, Error>, writes: Int)?
    private var credentialWrites = 0

    init(
        account: Account,
        vault: any CredentialVault,
        http: any HTTPClient = URLSessionHTTPClient(),
        now: @escaping () -> Date = Date.init,
        claudeSessions: ClaudeSessions = ClaudeSessions()
    ) {
        self.account = account
        claude = ClaudeAccountState(sessions: claudeSessions)
        self.vault = vault
        self.http = http
        self.now = now
    }

    var provider: Provider { account.provider }

    func forgetHourlyReads() {
        planRead.forget()
        planBodyRead.forget()
        codexResetCreditsRead.forget()
        zaiResetsRead.forget()
        cursorMembershipRead.forget()
        cursorModelCreditsRead.forget()
        nexusUserRead.forget()
        usageLedger.forgetLastRead()
        codexCreditsLedger.forgetLastRead()
        claude.forcedReadsPending = true
    }

    /// The account's resets, one item each, and the claim that spends the chosen one. `expiries` are the
    /// resets row's own, which list ChatGPT's credits.
    func resetClaimService(
        expiries: [Date] = [],
        refreshAccount: @escaping @MainActor () async -> WidgetDataStore.RefreshOutcome
    ) -> ResetClaimService? {
        let items: [ResetItem]
        switch account.kind {
        case .claude:
            items = claudeResetGrants(claude.session)?.items(now: now()) ?? []
        case .codex:
            items = expiries.map { ResetItem(kind: .full, expiresAt: $0, claim: .codexCredit($0)) }
        case .zai:
            items = ZAIResetsMapper.items(unexpiredZAIResets ?? [])
        default:
            return nil
        }
        return ResetClaimService(accountID: account.cardID, items: items, claimReset: claimReset, refreshAccount: refreshAccount)
    }

    /// Spends one reset. Whatever stops a claim by throwing is logged here and returned as the failure it means.
    func claimReset(_ claim: ResetClaimRef, requestID: String) async -> ResetClaimOutcome {
        do {
            return switch claim {
            case .claudeGrant(let id): try await claimClaudeResetGrant(id, redeemRequestID: requestID)
            case .codexCredit(let expiry): try await claimCodexResetCredit(expiringAt: expiry, redeemRequestID: requestID)
            case .zai(let reset): try await claimZAIReset(reset, requestID: requestID)
            }
        } catch {
            AppLog.error(LogTag.plugin(account.kind.rawValue), "\(account.cardID) reset claim failed: \(error.logDescription)")
            return .failed(ResetClaimFailure(error))
        }
    }

    /// Logs what the provider answered a claim with.
    func logged(_ outcome: ResetClaimOutcome, answering response: HTTPResponse) -> ResetClaimOutcome {
        let tag = LogTag.plugin(account.kind.rawValue)
        if outcome == .success {
            AppLog.info(tag, "\(account.cardID) reset claim: claimed (HTTP \(response.statusCode))")
        } else {
            AppLog.warn(tag, "\(account.cardID) reset claim: \(outcome) (HTTP \(response.statusCode))")
        }
        return outcome
    }

    func restore(_ snapshot: ProviderSnapshot) {
        switch account.kind {
        case .claude: claude.restored = snapshot
        case .muse: museLastKnown = snapshot.lines
        default: break
        }
    }

    func refresh() async -> Result<ProviderSnapshot, RefreshFailure> {
        do {
            return .success(try await readSnapshot(using: loadCredential()))
        } catch {
            return .failure(RefreshFailure(error: error))
        }
    }

    /// The account's sign-in. A hub account's is only ever the hub's placeholder: a hub link comes from
    /// preferences, so a link put on a direct account must not send that account's own sign-in through a hub.
    func loadCredential() async throws -> AccountCredential {
        let credential = try await storedCredential()
        guard let hub = account.hub else { return credential }
        guard case .oauth(let tokens) = credential, tokens.accessToken == CLIProxyHubClient.tokenPlaceholder else {
            AppLog.error(LogTag.auth("cliproxy"), "\(account.cardID) is linked to \(hub.host) but its sign-in is not a hub login; not sending it")
            throw ProviderError.unavailable("This account isn’t a login from the CLIProxyAPI hub at \(hub.host). Remove the hub and connect it again.")
        }
        return credential
    }

    private func storedCredential() async throws -> AccountCredential {
        if account.kind == .antigravity {
            guard let profile = account.antigravityProfile else { throw refusedCredential }
            return .antigravity(profile)
        }
        if let unsavedRenewal {
            await saveRenewal(unsavedRenewal)
            return .oauth(unsavedRenewal)
        }
        while let stale = credentialLoad?.task, credentialLoad?.writes != credentialWrites {
            _ = try? await stale.value
            if credentialLoad?.task == stale { credentialLoad = nil }
        }
        let load = credentialLoad?.task ?? Task { try await loadOffMainActor { [vault, account] in try vault.load(account.id) } }
        credentialLoad = (load, credentialWrites)
        defer { if credentialLoad?.task == load { credentialLoad = nil } }
        guard let credential = try await load.value else { throw refusedCredential }
        return credential
    }

    /// A refused sign-in has to be added again; a refused key or token can be replaced on the page; a
    /// hub's login is fixed on the hub.
    private var refusedCredential: ProviderError {
        if let hub = account.hub {
            return HubRefusal.noToken.error(host: hub.host, upstream: nil)
        }
        // Each message is returned on its own: some compilers list only the first literal of a switch expression.
        switch account.authMethod {
        case .oauth: return .signInExpired(account.kind)
        case .apiKey: return rejectedAPIKey
        case .organizationToken: return .keyRejected("GitHub rejected the token.")
        }
    }

    private var rejectedAPIKey: ProviderError {
        .keyRejected("\(account.kind.displayName) rejected the API key.")
    }

    private func refresh(_ credential: AccountCredential) async throws -> ProviderUsage {
        do {
            return switch account.kind {
            case .claude: try await refreshClaude(credential)
            case .codex: try await refreshCodex(credential)
            case .cursor: try await refreshCursor(credential)
            case .amp: try await refreshAmp(credential)
            case .antigravity: try await refreshAntigravity(credential)
            case .capy: try await refreshCapy(credential)
            case .copilot: try await refreshCopilot(credential)
            case .devin: try await refreshDevin(credential)
            case .nexus: try await refreshNexus(credential)
            case .grok: try await refreshGrok(credential)
            case .muse: try await refreshMuse(credential)
            case .ollama: try await refreshOllama(credential)
            case .opencodeGo: try await refreshOpenCode(credential)
            case .openrouter: try await refreshOpenRouter(credential)
            case .vercel: try await refreshVercel(credential)
            case .zai: try await refreshZAI(credential)
            }
        } catch ProviderError.signInExpired {
            throw refusedCredential
        }
    }

    /// The sign-in's tokens, renewed first when they lapse within `renewWithin`. An early renewal that fails
    /// keeps the current token.
    func freshTokens(
        _ credential: AccountCredential,
        grant: @escaping @Sendable (String, any HTTPClient, Date) async throws -> OAuthGrant,
        renewWithin: TimeInterval = OAuthTokens.refreshMargin
    ) async throws -> OAuthTokens {
        guard case .oauth(let tokens) = credential else { throw ProviderError.invalidResponse }
        guard tokens.needsRefresh(at: now(), within: renewWithin), let expiresAt = tokens.expiresAt else { return tokens }
        guard !earlyRenewalIsHeld(expiresAt: expiresAt) else { return tokens }
        do {
            return try await renewedTokens(tokens, grant: grant)
        } catch let error where expiresAt > now() {
            holdEarlyRenewal(after: error)
            AppLog.warn(.auth, "\(account.cardID) early token renewal failed; keeping the current token: \(error.logDescription)")
            return tokens
        }
    }

    /// The usage read with the sign-in renewed once when the provider refuses the access token (`renewsOn`,
    /// a 401 unless the provider says otherwise): a token whose expiry the login never reported, or one the
    /// provider cut short, is renewed through the account's own refresh token and the read retried; a second
    /// refusal is the expired sign-in. No other answer renews.
    func authorizedRead(
        _ credential: AccountCredential,
        grant: @escaping @Sendable (String, any HTTPClient, Date) async throws -> OAuthGrant,
        renewWithin: TimeInterval = OAuthTokens.refreshMargin,
        renewsOn: (HTTPResponse) -> Bool = { $0.statusCode == 401 },
        read: (OAuthTokens) async throws -> HTTPResponse
    ) async throws -> (tokens: OAuthTokens, response: HTTPResponse) {
        var tokens = try await freshTokens(credential, grant: grant, renewWithin: renewWithin)
        var response = try await read(tokens)
        guard renewsOn(response), tokens.refreshToken != nil else { return (tokens, response) }
        AppLog.debug(.auth, "\(account.cardID) usage read unauthorized; renewing the sign-in once")
        tokens = try await renewedTokens(tokens, grant: grant)
        response = try await read(tokens)
        return (tokens, response)
    }

    private func renewedTokens(
        _ tokens: OAuthTokens,
        grant: @escaping @Sendable (String, any HTTPClient, Date) async throws -> OAuthGrant
    ) async throws -> OAuthTokens {
        if let renewal { return try await renewal.value }
        guard let refreshToken = tokens.refreshToken else { return tokens }
        let renewal = Task {
            defer { self.renewal = nil }
            if case .oauth(let stored)? = try? await loadCredential(), stored.accessToken != tokens.accessToken { return stored }
            var tokens = tokens
            let granted = try await grant(refreshToken, http, now())
            tokens.accessToken = granted.accessToken
            if let refresh = granted.refreshToken { tokens.refreshToken = refresh }
            tokens.expiresAt = granted.expiresAt
            await saveRenewal(tokens)
            return tokens
        }
        self.renewal = renewal
        return try await renewal.value
    }

    private func refreshCodex(_ credential: AccountCredential) async throws -> ProviderUsage {
        let (tokens, response) = try await authorizedRead(credential, grant: CodexLogin.refresh) { tokens in
            try await CodexUsageClient(http: http).fetchUsage(accessToken: tokens.accessToken, accountID: tokens.extras["chatgpt_account_id"])
        }
        let accountID = tokens.extras["chatgpt_account_id"]
        let resetCredits = await codexResetCredits(after: response, accessToken: tokens.accessToken, accountID: accountID)
        let mapped = try CodexUsageMapper.mapUsageResponse(response, resetCredits: resetCredits, now: now())
        var usage = mapped.usage
        let countsSource = CodexHistorySource(
            client: CodexUsageClient(http: http), accessToken: tokens.accessToken, chatGPTAccountID: accountID,
            cardID: account.cardID, report: .counts
        )
        if let report = CodexHistorySource.Report.workspaceCredits(for: mapped.planType) {
            var creditsSource = countsSource
            creditsSource.report = report
            async let counted = refreshHistory(using: countsSource)
            let credits = await refreshHistory(using: creditsSource, ledger: codexCreditsLedger)
            usage.history = await counted.map { CodexUsageReports.combining($0, with: credits) }
        } else {
            usage.history = await refreshHistory(using: countsSource)
        }
        return usage
    }

    private func refreshCopilot(_ credential: AccountCredential) async throws -> ProviderUsage {
        if let organization = account.organization {
            guard case .apiKey(let token) = credential else { throw ProviderError.invalidResponse }
            return ProviderUsage(plan: nil, lines: try await CopilotUsageClient(http: http).organizationUsage(organization, token: token))
        }
        guard case .oauth(let tokens) = credential else { throw ProviderError.invalidResponse }
        guard let domain = GitHubDomain(saved: account.domain) else {
            AppLog.error(LogTag.auth("copilot"), "\(account.cardID) has a saved domain that is not a GHE.com address; not sending its sign-in")
            throw ProviderError.unavailable(GitHubDomain.invalidSavedMessage)
        }
        let response = try await CopilotUsageClient(http: http).fetchUsage(token: tokens.accessToken, domain: domain)
        try ProviderError.requireSuccess(response, kind: .copilot)
        return try CopilotUsageMapper.map(response)
    }

    private func refreshDevin(_ credential: AccountCredential) async throws -> ProviderUsage {
        guard case .oauth(let tokens) = credential else { throw ProviderError.invalidResponse }
        let response = try await DevinUsageClient(http: http).fetchUserStatus(tokens)
        try ProviderError.requireSuccess(response, kind: .devin)
        return try DevinUsageMapper.map(response.body)
    }

    private func refreshGrok(_ credential: AccountCredential) async throws -> ProviderUsage {
        let client = GrokUsageClient(http: http)
        let (tokens, usage) = try await authorizedRead(credential, grant: GrokLogin.refresh) { tokens in
            try await client.fetchCreditsConfig(accessToken: tokens.accessToken)
        }
        let mapped = try GrokUsageMapper.mapCreditsConfig(usage)
        if planRead.isDue(at: now()) {
            let settings = try? await client.fetchSettings(accessToken: tokens.accessToken)
            planRead.record(settings.flatMap(GrokUsageMapper.planName(from:)), at: now())
        }
        return ProviderUsage(plan: planRead.value, lines: mapped.lines, notice: mapped.notice)
    }

    /// Amp's access token lasts five minutes, so nearly every read renews it first.
    private func refreshAmp(_ credential: AccountCredential) async throws -> ProviderUsage {
        let (_, response) = try await authorizedRead(credential, grant: AmpLogin.refresh) { tokens in
            try await AmpUsageClient(http: http).fetchBalance(accessToken: tokens.accessToken)
        }
        try ProviderError.requireSuccess(response, kind: .amp)
        return try AmpUsageMapper.map(response.body)
    }

    private func refreshAntigravity(_ credential: AccountCredential) async throws -> ProviderUsage {
        guard case .antigravity(let profile) = credential else { throw refusedCredential }
        try Task.checkCancellation()
        return try await AntigravityUsageMapper.map(antigravityUsage(profile.id))
    }

    private func refreshMuse(_ credential: AccountCredential) async throws -> ProviderUsage {
        guard case .oauth(let tokens) = credential else { throw ProviderError.invalidResponse }
        let account = try await MuseUsageClient(http: http).account(token: tokens.accessToken)
        let usage = try MuseUsageMapper.map(account, lastKnown: museLastKnown, now: now())
        museLastKnown = usage.lines
        return usage
    }

    private func refreshCursor(_ credential: AccountCredential) async throws -> ProviderUsage {
        let (tokens, response) = try await authorizedRead(
            credential, grant: CursorLogin.refresh, renewWithin: CursorLogin.renewalLead, renewsOn: ProviderError.isAuthFailure
        ) { tokens in
            try await CursorUsageClient(http: http, accessToken: tokens.accessToken).connectPost(CursorUsageClient.usageURL)
        }
        let usage = try ProviderError.requireSuccessJSON(response, kind: .cursor)
        return try await cursorUsage(usage, client: CursorUsageClient(http: http, accessToken: tokens.accessToken))
    }

    private func refreshOllama(_ credential: AccountCredential) async throws -> ProviderUsage {
        guard case .apiKey(let key) = credential else { throw ProviderError.invalidResponse }
        let client = OllamaUsageClient(http: http)
        let balance = try await client.fetchBalance(apiKey: key)
        try ProviderError.requireSuccess(balance, kind: .ollama)
        if planBodyRead.isDue(at: now()) {
            planBodyRead.record(successBody(try? await client.fetchAccount(apiKey: key)), at: now())
        }
        var usage = try OllamaUsageMapper.map(balanceBody: balance.body, accountBody: planBodyRead.value)
        usage.history = await refreshHistory(using: OllamaHistorySource(client: client, apiKey: key, accountID: account.cardID))
        return usage
    }

    /// An account added with an API key reads usage alone; the API key can't read the plan.
    private func refreshOpenCode(_ credential: AccountCredential) async throws -> ProviderUsage {
        let client = OpenCodeUsageClient(http: http)
        var signIn: OAuthTokens?
        let response: HTTPResponse
        if case .apiKey(let key) = credential {
            response = try await client.fetchUsage(token: key, orgID: nil)
        } else {
            let read = try await authorizedRead(credential, grant: OpenCodeLogin.refresh) { tokens in
                try await client.fetchUsage(token: tokens.accessToken, orgID: tokens.extras[OpenCodeLogin.orgKey])
            }
            signIn = read.tokens
            response = read.response
        }
        if response.statusCode == 403, OpenCodeUsageMapper.errorType(in: response) == "EntitlementError" {
            throw ProviderError.unavailable("No OpenCode Go subscription on this account.")
        }
        if signIn == nil, ProviderError.isAuthFailure(response) { throw rejectedAPIKey }
        try ProviderError.requireSuccess(response, kind: .opencodeGo)
        let lines = try OpenCodeUsageMapper.meterLines(response)
        if let signIn, planRead.isDue(at: now()) {
            var plan: String?
            do {
                let status = try await client.fetchGoStatus(accessToken: signIn.accessToken, orgID: signIn.extras[OpenCodeLogin.orgKey])
                try ProviderError.requireSuccess(status, kind: .opencodeGo)
                plan = try OpenCodeUsageMapper.plan(goStatus: status.body)
            } catch {
                AppLog.warn(LogTag.plugin("opencode"), "plan lookup failed; retrying in an hour: \(error.logDescription)")
            }
            planRead = SecondaryRead()
            planRead.record(plan, at: now())
        }
        return ProviderUsage(plan: planRead.value, lines: lines)
    }

    private func refreshZAI(_ credential: AccountCredential) async throws -> ProviderUsage {
        guard case .apiKey(let key) = credential else { throw ProviderError.invalidResponse }
        let client = ZAIUsageClient(http: http)
        let quota = try await client.fetchQuota(apiKey: key)
        try ProviderError.requireSuccess(quota, kind: .zai)
        if planBodyRead.isDue(at: now()) {
            planBodyRead.record(successBody(try? await client.fetchSubscription(apiKey: key)), at: now())
        }
        var usage = try ZAIUsageMapper.map(quotaBody: quota.body, subscriptionBody: planBodyRead.value)
        if let resets = await zaiResets(apiKey: key) {
            usage.lines.append(.resets(count: resets.count, expiriesAt: resets.map(\.expiresAt)))
        }
        return usage
    }

    private func successBody(_ response: HTTPResponse?) -> Data? {
        guard let response, response.isSuccess else { return nil }
        return response.body
    }

    /// Writes run one at a time, so `stopRenewals` can wait out whichever is underway.
    func replaceCredential(_ credential: AccountCredential) async throws {
        guard !renewalsStopped else { return }
        let previous = credentialWrite
        let write = Task { [vault, account] in
            _ = await previous?.result
            try await loadOffMainActor { try vault.update(credential, for: account.id) }
        }
        credentialWrite = write
        try await write.value
        credentialWrites += 1
        if case .oauth(let saved) = credential, saved.accessToken == unsavedRenewal?.accessToken { unsavedRenewal = nil }
    }

    private func earlyRenewalIsHeld(expiresAt: Date) -> Bool {
        expiresAt > now() && now() < earlyRenewalNotBefore
    }

    private func holdEarlyRenewal(after error: Error) {
        guard case ProviderError.rateLimited(let retryAfter?) = error else { return }
        earlyRenewalNotBefore = now().addingTimeInterval(retryAfter)
    }

    /// Lets a renewal or write that's underway finish, and saves nothing after it, so neither can overwrite
    /// the sign-in replacing this runtime. `resumeRenewals` undoes it if the replacement doesn't go through.
    func stopRenewals() async {
        renewalsStopped = true
        renewal?.cancel()
        _ = try? await renewal?.value
        _ = await credentialWrite?.result
    }

    /// Moves a runtime that proved a new sign-in onto the store that now holds it.
    func adopt(_ vault: any CredentialVault) {
        self.vault = vault
        isCheckingNewSignIn = false
    }

    func resumeRenewals() {
        renewalsStopped = false
    }

    func saveRenewal(_ tokens: OAuthTokens) async {
        unsavedRenewal = tokens
        do {
            try await replaceCredential(.oauth(tokens))
        } catch {
            AppLog.error(.auth, "\(account.cardID) couldn't save the renewed sign-in; keeping it and retrying: \(error.logDescription)")
        }
    }

    @discardableResult
    func readSnapshot(using credential: AccountCredential) async throws -> ProviderSnapshot {
        let usage = try await refresh(credential)
        var snapshot = ProviderSnapshot(provider: provider, plan: usage.plan, lines: usage.lines, notice: usage.notice)
        if case .antigravity(let profile) = credential { snapshot.antigravityProfileID = profile.id }
        snapshot.lineTitles = usage.lineTitles.isEmpty ? nil : usage.lineTitles
        if account.kind == .claude { snapshot.resetGrants = claudeResetGrants(claude.session) }
        HistoryRow.append(to: &snapshot, for: widgetDescriptors, in: usage.history)
        return snapshot
    }
}
