struct ProviderMetrics: Identifiable {
    let provider: Provider
    let metrics: [WidgetDescriptor]
    /// Unify Multiple Accounts is on for the account's provider.
    var unifiesAccounts = false
    var unifiedOrder: [String] = []
    var id: String { provider.id }
}

struct LayoutState: Codable, Equatable {
    var hiddenMetricIDs: Set<String> = []
    /// An absent account follows its defaults. An empty set is a deliberate choice.
    var menuBarSelections: [String: Set<String>] = [:]
    /// Accounts that followed all limits in 0.8.1 keep doing so until their first checkbox edit.
    var menuBarAllLimitsByDefault: Set<String> = []
    var menuBarPriorityOnly = false
    var menuBarLimit: MenuBarLimit = .upToThree
    var providerOrder: [String] = []
    var metricOrderByProvider: [String: [String]] = [:]
    /// Accounts that already had their chance at a 0.7.x layout, so the user's later order is never replaced.
    var seededProviderIDs: Set<String> = []
    /// Providers whose accounts show as one card, with each limit once.
    var unifiedProviderKinds: Set<ProviderKind> = []
}
