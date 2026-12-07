import Foundation

/// Only the new layout is writable. Earlier versions keep their own layout and menu bar settings.
@MainActor
final class LayoutPersistence {
    static let key = "openusage.layout.v3"
    static let previousKey = "openusage.layout.v2"

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func load(for registry: WidgetRegistry) -> LayoutState {
        do {
            let decoder = JSONDecoder()
            if let data = defaults.data(forKey: Self.key) {
                return try decoder.decode(LayoutState.self, from: data)
            }

            let data = defaults.data(forKey: Self.previousKey)
            let limit = defaults.string(forKey: "menuBarLimit")
            guard data != nil || limit != nil else { return LayoutState() }
            let previous = try data.map { try decoder.decode(LayoutV2.self, from: $0) } ?? LayoutV2()
            let migrated = previous.migrated(limit: limit, registry: registry)
            // Complete the import even if the user makes no edits before going back to 0.8.1.
            save(migrated)
            return migrated
        } catch {
            AppLog.warn(.config, "saved layout failed to decode; starting a new one: \(error.logDescription)")
            return LayoutState()
        }
    }

    func save(_ state: LayoutState) {
        do {
            defaults.set(try JSONEncoder().encode(state), forKey: Self.key)
        } catch {
            AppLog.warn(.config, "failed to persist layout: \(error.logDescription)")
        }
    }
}

/// Read-only copy of the fields needed from 0.8.1.
private struct LayoutV2: Decodable {
    var hiddenMetricIDs: Set<String>?
    var priorityPinIDs: Set<String>?
    var providerOrder: [String] = []
    var metricOrderByProvider: [String: [String]] = [:]
    var seededProviderIDs: Set<String> = []
    var unifiedProviderKinds: Set<ProviderKind>?

    func migrated(limit: String?, registry: WidgetRegistry) -> LayoutState {
        var state = LayoutState(
            hiddenMetricIDs: hiddenMetricIDs ?? [],
            menuBarLimit: limit.flatMap(MenuBarLimit.init(rawValue:)) ?? .upToThree,
            providerOrder: providerOrder,
            metricOrderByProvider: metricOrderByProvider,
            seededProviderIDs: seededProviderIDs,
            unifiedProviderKinds: unifiedProviderKinds ?? []
        )
        let savedIDs = seededProviderIDs.union(providerOrder)
        let accounts = Set(registry.providers.map(\.id).filter { savedIDs.isEmpty || savedIDs.contains($0) })
        // 0.8.1 could leave pins for removed accounts on disk until the next layout edit.
        let pins = (priorityPinIDs ?? []).subtracting(state.hiddenMetricIDs).compactMap(registry.descriptor(id:))
        if limit != "iconOnly" && pins.isEmpty {
            // 0.8.1 also accepted layouts that predate the pins field. A saved limit alone
            // leaves the new account defaults in effect.
            if priorityPinIDs != nil || !savedIDs.isEmpty {
                state.menuBarAllLimitsByDefault = accounts
                state.menuBarPriorityOnly = true
            }
            return state
        }

        // Leave accounts without picks empty so the new account default cannot add extra readings.
        for id in accounts { state.menuBarSelections[id] = [] }
        if limit != "iconOnly" {
            for pin in pins { state.menuBarSelections[pin.providerID, default: []].insert(pin.id) }
        }
        return state
    }
}
