import Foundation
import Observation

@MainActor
@Observable
final class AppContainer {
    typealias RuntimeFactory = @MainActor ([Account], [ProviderRuntime]) -> [ProviderRuntime]

    let accounts: AccountStore
    let layout: LayoutStore
    let dataStore: WidgetDataStore
    let renaming: AccountRenameStore
    let popover = PopoverState()
    let hideFromScreenShare: HideFromScreenShareSetting
    let telemetry: TelemetryRecorder
    let hubs: CLIProxyHubSync
    private(set) var isRefreshingNow = false
    @ObservationIgnored private let makeRuntimes: RuntimeFactory
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let claudeSessions: ClaudeSessions
    @ObservationIgnored private let quotaNotifications = QuotaNotificationEvaluator()
    #if OPENUSAGE_DEVELOPMENT
    @ObservationIgnored var demo: DemoSession?
    #endif

    init(
        accounts: AccountStore = AccountStore(),
        defaults: UserDefaults = .standard,
        http: any HTTPClient = URLSessionHTTPClient(),
        telemetry sink: any TelemetrySink,
        telemetryDefaults: UserDefaults,
        runtimeFactory: RuntimeFactory? = nil
    ) {
        self.accounts = accounts
        self.defaults = defaults
        self.hideFromScreenShare = HideFromScreenShareSetting(defaults: defaults)
        let claudeSessions = ClaudeSessions(defaults: defaults)
        self.claudeSessions = claudeSessions
        let hubGate = CLIProxyHubGate()
        let hubs = CLIProxyHubSync(accounts: accounts, client: CLIProxyHubClient(http: http, gate: hubGate))
        self.hubs = hubs
        let makeRuntimes: RuntimeFactory = runtimeFactory ?? { currentAccounts, existing in
            ProviderCatalog.make(
                accounts: currentAccounts, vault: accounts.credentialVault, hubKeys: accounts.hubKeys, http: http, hubGate: hubGate,
                hubLoginMissing: { await hubs.relist($0) },
                claudeSessions: claudeSessions, reusing: existing.compactMap { $0 as? AccountProviderRuntime }
            )
        }
        self.makeRuntimes = makeRuntimes
        let providers = makeRuntimes(accounts.accounts, [])
        let registry = WidgetRegistry.from(providers)
        let layout = LayoutStore(registry: registry, defaults: defaults)
        let dataStore = WidgetDataStore(registry: registry, providers: providers, defaults: defaults)
        self.layout = layout
        self.dataStore = dataStore
        self.renaming = AccountRenameStore(accounts: accounts)
        let telemetry = TelemetryRecorder(
            sink: sink,
            defaults: telemetryDefaults,
            snapshot: { [accounts, layout] in
                TelemetryConfigSnapshot(
                    accounts: accounts.accounts,
                    enabledMetricIDs: layout.visibleDescriptors.map(\.kindScopedKey)
                )
            }
        )
        self.telemetry = telemetry
        accounts.didChange = { [weak self] in self?.syncAccounts() }
    }

    deinit {
        refreshTask?.cancel()
    }

    func resetClaim(for providerID: String) -> ResetClaimService? {
        guard let runtime = dataStore.providersByID[providerID] else { return nil }
        var expiries: [Date] = []
        if case .values(_, _, let dates)? = dataStore.snapshots[providerID]?.line(label: MetricLine.resetsLabel) {
            expiries = dates
        }
        let rereadsResets = runtime.provider.kind == .zai
        return runtime.resetClaimService(expiries: expiries) { [dataStore] in
            await dataStore.refresh(providerID: providerID, force: true, rereadHourly: rereadsResets)
        }
    }

    /// OpenCode and Vercel support both sign-in methods. Only a saved API key can be replaced in place.
    func signsInWithKey(_ providerID: String) async -> Bool {
        guard let runtime = dataStore.providersByID[providerID] as? AccountProviderRuntime,
              [.opencodeGo, .vercel].contains(runtime.account.kind), runtime.account.hub == nil,
              case .apiKey? = try? await runtime.loadCredential() else { return false }
        return true
    }

    /// Saves a pasted key only once the account's usage read accepts it and the account is still added,
    /// so a refused key never replaces one that works and a removed account's key never comes back.
    func replaceKey(_ key: String, for providerID: String) async throws {
        try await replaceCredential(.apiKey(key.trimmed), for: providerID)
    }

    /// Keeps the account, its name and its place: only the sign-in changes, once its usage read works.
    func replaceCredential(_ credential: AccountCredential, for providerID: String) async throws {
        guard let runtime = dataStore.providersByID[providerID] as? AccountProviderRuntime else { return }
        let account = runtime.account
        if account.kind == .vercel, case .oauth = credential {
            let saved = try VercelLogin.savedTeam(in: accounts.credential(for: account.id))
            guard try VercelLogin.savedTeam(in: credential) == saved else {
                throw ProviderError.unavailable("That's a different account. Sign in to this one, or use Add New Account.")
            }
        }
        if let signedIn = credential.signInIdentity,
           let savedIdentity = try? accounts.credential(for: account.id)?.signInIdentity, savedIdentity != signedIn {
            throw ProviderError.unavailable("That's a different account. Sign in to this one, or use Add New Account.")
        }
        try accounts.checkForDuplicate(credential, kind: account.kind, organization: account.organization, excluding: account.id)
        // The new sign-in reads into its own runtime and vault: the previous sign-in's history and plan
        // can't be reused, and a refused token can't fall back on the stored one.
        let provisional = InMemoryCredentialVault()
        try provisional.save(credential, for: account.id)
        let replacement = AccountProviderRuntime(account: account, vault: provisional, http: runtime.http, claudeSessions: claudeSessions)
        replacement.antigravityUsage = runtime.antigravityUsage
        replacement.isCheckingNewSignIn = true
        let snapshot: ProviderSnapshot
        do {
            snapshot = try await replacement.readSnapshot(using: credential)
        } catch ProviderError.keyRejected(let message) {
            throw ProviderError.unavailable(message)
        }
        try Task.checkCancellation()
        await runtime.stopRenewals()
        do {
            try Task.checkCancellation()
            guard let current = dataStore.providersByID[providerID] else { return }
            guard current === runtime else {
                throw ProviderError.unavailable("This account’s sign-in changed while OpenUsage was checking it. Try again.")
            }
            // A read can renew the sign-in, so what's saved is what the read ended on.
            try accounts.replaceCredential(provisional.load(account.id) ?? credential, for: account.id)
            replacement.adopt(accounts.credentialVault)
            replacement.account = runtime.account // The account may have been renamed during the read.
            dataStore.replaceProvider(replacement, snapshot: snapshot)
        } catch {
            runtime.resumeRenewals()
            throw error
        }
    }

    /// Once the new sign-in reads usage, the sign-in sheet closes and the panel shows the Default Tab.
    func signInAgain(_ credential: AccountCredential, for providerID: String) async throws {
        try await replaceCredential(credential, for: providerID)
        popover.showDashboard(on: .preferred(in: defaults))
    }

    /// Saves a hub's new management key once the hub accepts it, then refreshes the hub's accounts.
    func replaceHubKey(_ key: String, for hubID: UUID) async throws {
        try await hubs.replaceKey(key, for: hubID)
        await dataStore.refresh(providerIDs: accounts.accounts(onHub: hubID).map(\.cardID), force: true)
    }

    /// The Refresh button: every hub's login list is read first, so a login turned off on its hub is gone
    /// before the usage read instead of failing in it. A press while one runs does nothing.
    func refreshNow() async {
        guard !isRefreshingNow else { return }
        isRefreshingNow = true
        defer { isRefreshingNow = false }
        await hubs.syncDue(maxAge: 0)
        await dataStore.refreshAll(force: true)
    }

    func startRefreshing() {
        guard refreshTask == nil else { return }
        // The loop holds what it reads, never the container, so releasing the container ends it.
        refreshTask = Task { [hubs, dataStore, quotaNotifications, layout, defaults, telemetry] in
            while !Task.isCancelled {
                await hubs.syncDue()
                await dataStore.refreshAll()
                await quotaNotifications.evaluate(
                    layout.visibleDescriptors,
                    data: dataStore.data(for:),
                    isOn: { defaults.bool(forKey: $0.settingKey) },
                    now: Date(),
                    providerName: { id in layout.provider(id: id)?.fullName ?? id }
                )
                telemetry.tick()
                let next = ContinuousClock.now + .seconds(RefreshSetting.interval)
                try? await Task.sleep(until: next - .seconds(RefreshSetting.interval / 2), clock: .continuous)
                guard !Task.isCancelled else { return }
                await dataStore.refreshHourlyReads()
                try? await Task.sleep(until: next, clock: .continuous)
            }
        }
    }

    private func syncAccounts() {
        let previous = dataStore.providersByID
        let wasEnabled = Set(previous.filter(\.value.provider.isEnabled).keys)
        let providers = makeRuntimes(accounts.accounts, Array(previous.values))
        let registry = WidgetRegistry.from(providers)
        layout.apply(registry: registry)
        if let id = popover.customizeProviderID, registry.provider(id: id) == nil {
            popover.customizeProviderID = nil
        }
        dataStore.apply(providers: providers, registry: registry)
        for runtime in providers where previous[runtime.provider.id] !== runtime || !wasEnabled.contains(runtime.provider.id) {
            Task { await dataStore.refresh(providerID: runtime.provider.id, force: true) }
        }
    }
}
