import Foundation

struct DashboardFamily: Identifiable {
    let id: String
    let provider: Provider
    var accounts: [DashboardAccount]

    /// Unify Multiple Accounts is on: the card shows one account standing for all of them.
    var isUnified: Bool { accounts.contains { !$0.members.isEmpty } }
    /// The accounts the card stands for, unified or not, in the user's order.
    var accountIDs: [String] { accounts.flatMap(\.accountIDs) }

    var hidingEmails: DashboardFamily {
        DashboardFamily(
            id: id, provider: provider.hidingEmail,
            accounts: accounts.map(\.hidingEmail)
        )
    }
}

struct DashboardAccount: Identifiable {
    let provider: Provider
    let lines: [DashboardLine]
    /// Before the account's first reading, the metrics it shows, each drawn as a skeleton row.
    var waitingMetricIDs: [String] = []
    /// For a unified account, the accounts it stands for, in the user's order.
    var members: [DashboardAccount] = []

    var id: String { provider.id }
    var name: String { provider.accountName }
    var accountIDs: [String] { members.isEmpty ? [id] : members.map(\.id) }
    var hidingEmail: DashboardAccount {
        DashboardAccount(provider: provider.hidingEmail, lines: lines, waitingMetricIDs: waitingMetricIDs, members: members.map(\.hidingEmail))
    }
}

struct DashboardLine: Identifiable {
    /// One account's own reading of a unified limit.
    struct Member: Identifiable {
        let provider: Provider
        let line: DashboardLine
        var id: String { line.id }
    }

    let descriptor: WidgetDescriptor
    let data: WidgetData
    /// For a unified limit, every account that reports it, in the user's order.
    var members: [Member] = []
    /// For a unified limit, every account's copy of it, including accounts still waiting for a reading.
    var copyIDs: [String] = []
    var id: String { descriptor.id }

    /// What menu bar selection and Hide act on: each account's own copy of a unified limit.
    var metricIDs: [String] { copyIDs.isEmpty ? [id] : copyIDs }

    func isSelected(in ids: Set<String>) -> Bool { !ids.isDisjoint(with: metricIDs) }

    // Spent reset grants remain available to CLI clients.
    var isVisible: Bool {
        guard data.hasData else { return false }
        if data.showsResetExpiries { return data.resetCreditCount > 0 }
        return true
    }
}

extension DashboardFamily {
    static func make(
        groups: [ProviderMetrics], keeping selected: Set<String> = [], isWaiting: (Provider) -> Bool = { _ in false }, line: (WidgetDescriptor) -> DashboardLine
    ) -> [DashboardFamily] {
        var families: [DashboardFamily] = []
        var unifiedOrders: [String: [String]] = [:]
        for group in groups {
            // In Customize a saved choice remains editable while its first value is pending.
            let waiting = isWaiting(group.provider) && !group.metrics.contains { selected.contains($0.id) }
            let account = waiting
                ? DashboardAccount(provider: group.provider, lines: [], waitingMetricIDs: group.metrics.map(\.id))
                : DashboardAccount(provider: group.provider, lines: group.metrics.map(line).compactMap { reading in
                    if reading.isVisible { return reading }
                    guard selected.contains(reading.id) else { return nil }
                    var missing = reading.data
                    missing.hasData = false
                    return DashboardLine(descriptor: reading.descriptor, data: missing)
                })
            let familyID = group.provider.kind.rawValue
            if group.unifiesAccounts { unifiedOrders[familyID] = group.unifiedOrder }
            if let index = families.firstIndex(where: { $0.id == familyID }) {
                families[index].accounts.append(account)
            } else {
                families.append(DashboardFamily(id: familyID, provider: group.provider, accounts: [account]))
            }
        }
        return families.map { family in
            guard let order = unifiedOrders[family.id] else { return family }
            return family.unifyingAccounts(order: order)
        }
    }
}

extension Provider {
    var isNamedByEmail: Bool {
        accountLabel?.contains("@") ?? false
    }

    var hidingEmail: Provider {
        guard isNamedByEmail else { return self }
        var copy = self; copy.accountLabel = nil; return copy
    }
}
