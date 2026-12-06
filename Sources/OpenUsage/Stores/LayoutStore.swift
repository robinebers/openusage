import SwiftUI
import Observation

@MainActor
@Observable
final class LayoutStore {
    /// A key 0.7.x never reads, so its own layout stays as it left it for a downgrade.
    static let storageKey = "openusage.layout.v2"

    private(set) var state = LayoutState()

    static let maxUndoDepth = 40
    private var undoSnapshots: [LayoutState] = []

    private(set) var registry: WidgetRegistry
    private let defaults: UserDefaults

    init(registry: WidgetRegistry, defaults: UserDefaults) {
        self.registry = registry
        self.defaults = defaults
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
        var saved = savedLayout() ?? LayoutState()
        let unseeded = registry.providers.filter { !saved.seededProviderIDs.contains($0.id) }
        for provider in unseeded { seed(provider, into: &saved) }
        if !unseeded.isEmpty {
            saved.providerOrder = registry.orderedProviderIDs(savedOrder: saved.providerOrder)
            save(saved)
        }

        state = LayoutState(
            hiddenMetricIDs: saved.hiddenMetricIDs.filter { registry.descriptor(id: $0) != nil },
            priorityPinIDs: saved.priorityPinIDs.filter { registry.descriptor(id: $0) != nil },
            providerOrder: saved.providerOrder,
            metricOrderByProvider: saved.metricOrderByProvider.filter { registry.provider(id: $0.key) != nil },
            seededProviderIDs: saved.seededProviderIDs.filter { registry.provider(id: $0) != nil },
            unifiedProviderKinds: saved.unifiedProviderKinds.filter(ProviderKind.unifiable.contains)
        )
    }

    private func savedLayout() -> LayoutState? {
        guard let data = defaults.data(forKey: Self.storageKey) else { return nil }
        do {
            return try JSONDecoder().decode(LayoutState.self, from: data)
        } catch {
            AppLog.warn(.config, "saved layout failed to decode; starting a new one: \(error.logDescription)")
            return nil
        }
    }

    private func save(_ state: LayoutState) {
        do {
            defaults.set(try JSONEncoder().encode(state), forKey: Self.storageKey)
        } catch {
            AppLog.warn(.config, "failed to persist layout: \(error.logDescription)")
        }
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
                next.priorityPinIDs.subtract(ids)
            }
        }
    }

    func isMetricPinned(_ descriptorID: String) -> Bool {
        state.priorityPinIDs.contains(descriptorID)
    }

    /// Only a shown metric can be pinned.
    @discardableResult
    func setMetric(_ descriptorID: String, pinned: Bool) -> Bool {
        setMetrics([descriptorID], pinned: pinned)
    }

    @discardableResult
    func setMetrics(_ descriptorIDs: [String], pinned: Bool) -> Bool {
        let ids = descriptorIDs.filter { registry.descriptor(id: $0) != nil }
        return edit { next in
            if pinned {
                next.priorityPinIDs.formUnion(ids.filter(isMetricShown))
            } else {
                next.priorityPinIDs.subtract(ids)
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
        save(next)
        return true
    }

    @discardableResult
    func undo() -> Bool {
        guard let snapshot = undoSnapshots.popLast() else { return false }
        state = snapshot
        save(state)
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
