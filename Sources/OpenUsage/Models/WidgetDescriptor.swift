import Foundation

struct WidgetDescriptor: Identifiable, Hashable {
    let id: String
    let providerID: String
    let providerKind: ProviderKind
    let key: String
    let metricLabel: String
    let sample: WidgetData
    /// What the command line exports for the row; nil exports nothing.
    let limitResource: LimitResourceDescriptor?
    var historyRow: HistoryRow?

    init(provider: Provider, key: String, metricLabel: String, sample: WidgetData, limitResource: LimitResourceDescriptor? = nil) {
        id = "\(provider.id).\(key)"
        providerID = provider.id
        providerKind = provider.kind
        self.key = key
        self.metricLabel = metricLabel
        self.sample = sample
        self.limitResource = limitResource
    }

    var kindScopedKey: String { "\(providerKind.rawValue).\(key)" }

    var title: String { sample.title }

    /// What the row reads when the provider reports nothing for it; nil hides the row instead.
    var unreportedValues: [MetricValue]? {
        guard case .window(_, let first, let then) = historyRow else { return nil }
        return [first, then].compactMap(\.self).map { $0.metricValue(0) }
    }

    /// What's left of an open balance: money or credits the user holds, with no limit to measure it
    /// against. Limit Resets export as a balance too, but having none is not having run out of anything.
    func balance(in data: WidgetData) -> MetricValue? {
        guard !sample.showsResetExpiries, data.hasData, data.limit == nil else { return nil }
        return limitResource?.kind == .balance ? limitResource?.value(in: data.values) : nil
    }

    static func == (lhs: WidgetDescriptor, rhs: WidgetDescriptor) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
