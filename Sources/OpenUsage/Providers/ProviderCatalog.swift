import Foundation

@MainActor
enum ProviderCatalog {
    /// One runtime per account, reusing each account's runtime when it still fits. An account mirrored
    /// from a hub gets a runtime whose HTTP client tunnels through that hub, rebuilt when its link
    /// changes. A Claude read still on its way through the old link is cancelled, so the new runtime never joins it.
    static func make(
        accounts: [Account],
        vault: any CredentialVault,
        hubKeys: any HubKeyVault,
        http: any HTTPClient = URLSessionHTTPClient(),
        hubGate: CLIProxyHubGate = CLIProxyHubGate(),
        hubLoginMissing: @escaping @Sendable (UUID) async -> Void = { _ in },
        claudeSessions: ClaudeSessions = ClaudeSessions(),
        reusing existing: [AccountProviderRuntime] = []
    ) -> [AccountProviderRuntime] {
        let existingByID = Dictionary(existing.map { ($0.account.id, $0) }, uniquingKeysWith: { first, _ in first })
        return accounts.map { account in
            guard let runtime = existingByID[account.id], runtime.account.hub == account.hub else {
                if let old = existingByID[account.id], let link = old.account.hub { old.claude.session?.cancelUsage(via: link) }
                let client: any HTTPClient = switch account.hub {
                case nil: http
                case let link?:
                    HubTunnel(
                        link: link, kind: account.kind, keys: hubKeys,
                        client: CLIProxyHubClient(http: http, gate: hubGate, loginMissing: hubLoginMissing)
                    )
                }
                return AccountProviderRuntime(account: account, vault: vault, http: client, claudeSessions: claudeSessions)
            }
            runtime.account = account
            return runtime
        }
    }
}
