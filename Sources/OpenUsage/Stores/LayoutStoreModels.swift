struct ProviderMetrics: Identifiable {
    let provider: Provider
    let metrics: [WidgetDescriptor]
    /// Unify Multiple Accounts is on for the account's provider.
    var unifiesAccounts = false
    var id: String { provider.id }
}

struct LayoutState: Codable, Equatable {
    var hiddenMetricIDs: Set<String> = []
    /// Metrics listed under Pinned at the top of Priority. Not `pinnedMetricIDs`, which held the old menu-bar stars.
    var priorityPinIDs: Set<String> = []
    var providerOrder: [String] = []
    var metricOrderByProvider: [String: [String]] = [:]
    /// Accounts that already had their chance at a 0.7.x layout, so the user's later order is never replaced.
    var seededProviderIDs: Set<String> = []
    /// Providers whose accounts show as one card, with each limit once.
    var unifiedProviderKinds: Set<ProviderKind> = []
}

extension LayoutState {
    /// A layout is saved only when it changes, so one an earlier build wrote is read as written: builds
    /// handed out before 0.8.0's first beta saved no hidden metrics or pins, and its betas 1 through 7 saved
    /// no unified providers.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hiddenMetricIDs = try container.decodeIfPresent(Set<String>.self, forKey: .hiddenMetricIDs) ?? []
        priorityPinIDs = try container.decodeIfPresent(Set<String>.self, forKey: .priorityPinIDs) ?? []
        providerOrder = try container.decode([String].self, forKey: .providerOrder)
        metricOrderByProvider = try container.decode([String: [String]].self, forKey: .metricOrderByProvider)
        seededProviderIDs = try container.decode(Set<String>.self, forKey: .seededProviderIDs)
        unifiedProviderKinds = try container.decodeIfPresent(Set<ProviderKind>.self, forKey: .unifiedProviderKinds) ?? []
    }
}
