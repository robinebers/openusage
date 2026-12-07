import Foundation

extension ProviderKind {
    /// The providers whose accounts can be unified, in the order Settings lists them.
    static let unifiable: [ProviderKind] = [.claude, .codex]
}

extension WidgetDataStore {
    /// A unified account shows the plan its accounts share, or Multiple when they differ.
    func plan(of account: DashboardAccount) -> String? {
        let plans = Set(account.accountIDs.compactMap(plan(for:)))
        return plans.count > 1 ? String(localized: "Multiple") : plans.first
    }
}

/// Unify Multiple Accounts: a provider's accounts shown as one, with each limit once.
extension DashboardFamily {
    func unifyingAccounts(order: [String] = []) -> DashboardFamily {
        guard accounts.count > 1 else { return self }
        var family = self
        family.accounts = [.unifying(accounts, order: order)]
        return family
    }
}

extension DashboardAccount {
    static func unifiedID(for kind: ProviderKind) -> String { "\(kind.rawValue).unified" }

    /// Each limit reads across the accounts that report it, so an account without it changes nothing.
    static func unifying(_ accounts: [DashboardAccount], order: [String] = []) -> DashboardAccount {
        let kind = accounts[0].provider.kind
        let provider = Provider(id: unifiedID(for: kind), kind: kind, accountLabel: String(localized: "\(accounts.count) Accounts"))
        let prefix = provider.id + "."
        let saved = order.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        let keys = mergedOrder(accounts.map { $0.lines.map(\.descriptor.key) })
        let lines = mergedOrder([saved, keys]).compactMap { key in
            DashboardLine.unifying(accounts.compactMap { account in
                account.lines.first { $0.descriptor.key == key }.map { DashboardLine.Member(provider: account.provider, line: $0) }
            }, as: provider, copyIDs: accounts.map { "\($0.id).\(key)" })
        }
        let waiting = lines.isEmpty && accounts.allSatisfy { !$0.waitingMetricIDs.isEmpty } ? accounts[0].waitingMetricIDs : []
        return DashboardAccount(provider: provider, lines: lines, waitingMetricIDs: waiting, members: accounts)
    }

    /// Every account's own order, kept: a key one account lacks goes just before the next key it shares with the others.
    static func mergedOrder(_ orders: [[String]]) -> [String] {
        var merged: [String] = []
        for order in orders {
            for (index, key) in order.enumerated() where !merged.contains(key) {
                let next = order[(index + 1)...].lazy.compactMap { merged.firstIndex(of: $0) }.first
                merged.insert(key, at: next ?? merged.endIndex)
            }
        }
        return merged
    }
}

extension DashboardLine {
    /// `copyIDs` names every account's copy of the limit, read or not, for menu bar selection and Hide.
    static func unifying(_ members: [Member], as provider: Provider, copyIDs: [String]) -> DashboardLine? {
        guard let first = members.first?.line else { return nil }
        var descriptor = WidgetDescriptor(
            provider: provider, key: first.descriptor.key, metricLabel: first.descriptor.metricLabel, sample: first.descriptor.sample
        )
        descriptor.limitResources = first.descriptor.limitResources
        // A selected menu bar metric may be waiting for a reading. Never pool its sample value.
        let readings = members.map(\.line.data).filter(\.hasData)
        let data = readings.isEmpty ? first.data : WidgetData.pooling(readings)
        return DashboardLine(descriptor: descriptor, data: data, members: members, copyIDs: copyIDs)
    }
}

extension WidgetData {
    /// Limits add up what each account used, up to its cap, against what each allows, so percents average, and a
    /// limit is used up only when every account's is. Limits in different units, or capped beside uncapped, add up what each spent.
    static func pooling(_ readings: [WidgetData]) -> WidgetData {
        var data = readings[0]
        data.periodDurationMs = nil
        data.sessionStartSignal = nil
        guard readings.allSatisfy({ $0.isBounded && $0.kind == data.kind && $0.currencyCode == data.currencyCode }) else {
            data = readings.first { !$0.isBounded } ?? data
            data.limit = nil
            data.expiriesAt = readings.flatMap(\.expiriesAt).sorted()
            let badges = readings.compactMap(\.valueTextOverride)
            if !badges.isEmpty {
                data.valueTextOverride = badges.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " · ")
                return data
            }
            data.values = summed(readings.flatMap { reading in
                reading.isBounded ? [MetricValue(number: reading.used, kind: reading.kind, currencyCode: reading.currencyCode)] : reading.values
            })
            data.hasData = !data.values.isEmpty
            return data
        }
        // An account over its own cap can't spend another account's room.
        let used = readings.reduce(0) { $0 + min($1.used, $1.limit ?? 0) }
        let limit = readings.reduce(0) { $0 + ($1.limit ?? 0) }
        guard limit > 0 else { return data }
        let scale = data.kind == .percent ? 100 / limit : 1
        func reading(used: Double) -> WidgetData {
            WidgetData(
                title: data.title, kind: data.kind, currencyCode: data.currencyCode, used: used, limit: limit * scale,
                displayMode: data.displayMode, priorityLimits: data.priorityLimits, resetDisplayMode: data.resetDisplayMode,
                resetsAt: readings.compactMap(\.resetsAt).min(), showsPaceMarks: data.showsPaceMarks
            )
        }
        let pooled = reading(used: used * scale)
        guard pooled.isSpent, !readings.allSatisfy(\.isSpent) else { return pooled }
        return reading(used: limit * scale - leastShown(data.kind))
    }

    private static func leastShown(_ kind: MetricKind) -> Double {
        switch kind {
        case .percent: 1
        case .count: 0.1
        case .dollars: 0.01
        }
    }

    /// Values with the same label, kind and currency add up, in the order they first appear.
    private static func summed(_ values: [MetricValue]) -> [MetricValue] {
        var sums: [MetricValue] = []
        for value in values {
            if let index = sums.firstIndex(where: { $0.label == value.label && $0.kind == value.kind && $0.currencyCode == value.currencyCode }) {
                sums[index].number += value.number
            } else {
                sums.append(value)
            }
        }
        return sums
    }
}
