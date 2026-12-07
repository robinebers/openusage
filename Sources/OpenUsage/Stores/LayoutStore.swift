import SwiftUI
import Observation

@MainActor
@Observable
final class LayoutStore {
    private(set) var state = LayoutState()

    static let maxUndoDepth = 40
    private var undoSnapshots: [LayoutState] = []

    private(set) var registry: WidgetRegistry
    private let defaults: UserDefaults
    private let persistence: LayoutPersistence

    init(registry: WidgetRegistry, defaults: UserDefaults) {
        self.registry = registry
        self.defaults = defaults
        self.persistence = LayoutPersistence(defaults: defaults)
        loadLayout()
    }

    /// The saved layout goes by id, so it is read again only when an account or a metric came or went.
    func apply(registry: WidgetRegistry) {
        let sameAccounts = Set(registry.providers.map(\.id)) == Set(self.registry.providers.map(\.id))
        let sameMetrics = registry.descriptorIDs == self.registry.descriptorIDs
        self.registry = registry
        if !sameAccounts { undoSnapshots.removeAll() }
        if !sameAccounts || !sameMetrics { loadLayout() }
    }

    private func loadLayout() {
        var saved = persistence.load(for: registry)
        let unseeded = registry.providers.filter { !saved.seededProviderIDs.contains($0.id) }
        for provider in unseeded { seed(provider, into: &saved) }
        if !unseeded.isEmpty {
            saved.providerOrder = registry.orderedProviderIDs(savedOrder: saved.providerOrder)
            persistence.save(saved)
        }

        let unifiedIDs = Set(registry.providers.map { DashboardAccount.unifiedID(for: $0.kind) })
        saved.hiddenMetricIDs = saved.hiddenMetricIDs.filter { registry.descriptor(id: $0) != nil }
        saved.menuBarSelections = saved.menuBarSelections.filter { registry.provider(id: $0.key) != nil }.mapValues { ids in
            ids.filter { registry.descriptor(id: $0) != nil }
        }
        saved.menuBarAllLimitsByDefault = saved.menuBarAllLimitsByDefault.filter { registry.provider(id: $0) != nil }
        saved.metricOrderByProvider = saved.metricOrderByProvider.filter { registry.provider(id: $0.key) != nil || unifiedIDs.contains($0.key) }
        saved.seededProviderIDs = saved.seededProviderIDs.filter { registry.provider(id: $0) != nil }
        saved.unifiedProviderKinds = saved.unifiedProviderKinds.filter(ProviderKind.unifiable.contains)
        state = saved
    }

    /// The only account of its provider takes that provider's 0.7.x hidden metrics and order.
    private func seed(_ provider: Provider, into saved: inout LayoutState) {
        saved.seededProviderIDs.insert(provider.id)
        let metrics = registry.descriptors(for: provider.id)
        let others = registry.orderedProviderIDs(savedOrder: saved.providerOrder)
            .filter { $0 != provider.id }
            .compactMap { registry.provider(id: $0) }
        guard !others.contains(where: { $0.kind == provider.kind }),
              let carried = LayoutV1Keys(defaults: defaults).carriedOver(to: provider, metrics: metrics, among: others)
        else { return }
        saved.hiddenMetricIDs.formUnion(carried.hidden)
        if let order = carried.metricOrder { saved.metricOrderByProvider[provider.id] = order }
        if let index = carried.providerIndex {
            var providers = others.map(\.id)
            providers.insert(provider.id, at: index)
            saved.providerOrder = providers
        }
        AppLog.notice(.config, "layout: \(provider.id) takes its provider's 0.7.x layout")
    }

    func isMetricShown(_ descriptorID: String) -> Bool {
        !state.hiddenMetricIDs.contains(descriptorID)
    }

    @discardableResult
    func setMetric(_ descriptorID: String, shown: Bool) -> Bool {
        setMetrics([descriptorID], shown: shown)
    }

    /// One undo step for them all, such as every account's copy of a unified limit.
    @discardableResult
    func setMetrics(_ descriptorIDs: [String], shown: Bool) -> Bool {
        let ids = descriptorIDs.filter { registry.descriptor(id: $0) != nil }
        return edit { next in
            if shown {
                next.hiddenMetricIDs.subtract(ids)
            } else {
                next.hiddenMetricIDs.formUnion(ids)
            }
        }
    }

    /// Unify Multiple Accounts, saved per provider. Settings → Display and the provider's menu both set it.
    func unifiesAccounts(of kind: ProviderKind) -> Bool {
        state.unifiedProviderKinds.contains(kind)
    }

    @discardableResult
    func setUnifiesAccounts(_ unifies: Bool, of kind: ProviderKind) -> Bool {
        edit { next in
            if unifies {
                next.unifiedProviderKinds.insert(kind)
            } else {
                next.unifiedProviderKinds.remove(kind)
            }
        }
    }

    var canUndo: Bool { !undoSnapshots.isEmpty }

    /// One undo step, published and saved once, and only when `change` changes the layout.
    func edit(_ change: (inout LayoutState) -> Void) -> Bool {
        var next = state
        change(&next)
        guard next != state else { return false }
        undoSnapshots.append(state)
        if undoSnapshots.count > Self.maxUndoDepth { undoSnapshots.removeFirst() }
        state = next
        persistence.save(next)
        return true
    }

    @discardableResult
    func undo() -> Bool {
        guard let snapshot = undoSnapshots.popLast() else { return false }
        state = snapshot
        persistence.save(state)
        return true
    }

    func metricOrder(for providerID: String) -> [String] {
        let valid = registry.descriptors(for: providerID).map(\.id)
        let validSet = Set(valid)
        var seen = Set<String>()
        let saved = (state.metricOrderByProvider[providerID] ?? []).filter { id in
            validSet.contains(id) && seen.insert(id).inserted
        }
        return saved + valid.filter { !seen.contains($0) }
    }
}
