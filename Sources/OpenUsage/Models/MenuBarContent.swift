import Foundation

struct MenuBarContent: Equatable {
    struct Item: Equatable, Identifiable {
        let id: String
        let provider: Provider
        let label: String
        let value: String

        var description: String { "\(provider.fullName) \(label) \(value)" }
    }

    var items: [Item] = []
    var updateAvailable = false
    var availableWidth: CGFloat = .infinity

    var isEmpty: Bool { items.isEmpty }

    var accessibilityText: String {
        let update = updateAvailable ? [String(localized: "Update available")] : []
        return (items.map(\.description) + update).joined(separator: "; ")
    }
}

extension WidgetDataStore {
    /// The editor and status item use the same All Usage cards. Keep an explicitly chosen
    /// reading available to deselect even while the account has no value for it.
    func menuBarFamilies(using layout: LayoutStore) -> [DashboardFamily] {
        let selected = Set(layout.state.menuBarSelections.values.joined())
        return families(in: layout.displayGroups, keeping: selected)
    }

    func menuBarItems(using layout: LayoutStore, now: Date = Date()) -> [MenuBarContent.Item] {
        let accounts = menuBarFamilies(using: layout).flatMap(\.accounts)
        let selected = Set(accounts.flatMap { layout.menuBarIDs(for: $0) })
        return MenuBarContentBuilder.items(accounts: accounts, selected: selected, limit: layout.menuBarLimit) { line in
            !layout.menuBarPriorityOnly ||
                PriorityItem.Reason(line, now: now, burningFast: burningFast, useItOrLoseIt: showsUseItOrLoseIt) != nil
        }
    }
}

enum MenuBarContentBuilder {
    /// Only accounts with a matching reading count. A unified card is already one account.
    static func items(
        accounts: [DashboardAccount], selected: Set<String>, limit: MenuBarLimit = .all,
        include: (DashboardLine) -> Bool = { _ in true }
    ) -> [MenuBarContent.Item] {
        var items: [MenuBarContent.Item] = []
        var shown = 0
        for account in accounts {
            let readings = account.lines.compactMap { line -> MenuBarContent.Item? in
                guard line.isSelected(in: selected), include(line) else { return nil }
                let data = line.data
                return .init(id: line.id, provider: account.provider, label: data.title, value: data.menuBarValue)
            }
            guard !readings.isEmpty else { continue }
            items.append(contentsOf: readings)
            shown += 1
            if shown == limit.count { break }
        }
        return items
    }
}
