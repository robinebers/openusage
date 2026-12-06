import Foundation

/// What one history row shows. A row holds two figures at most, because a third overflows the value column.
enum HistoryRow: Hashable, Sendable {
    /// "Today  $1.20 · 1.2M tokens"
    case window(UsageWindow, UsageMeasure, then: UsageMeasure? = nil)
    /// "Requests  4.1K in 30 days"; the descriptor names the row.
    case measure(UsageMeasure, over: UsageWindow)

    var window: UsageWindow {
        switch self {
        case .window(let window, _, _), .measure(_, over: let window): window
        }
    }

    /// The row's line, nil when none of its figures was reported, and a window row's hover detail; a
    /// measure row has none. Both read one sum of the window.
    func reading(label: String, in history: UsageHistory) -> (line: MetricLine?, breakdown: UsageBreakdown?) {
        let breakdown: UsageBreakdown? = if case .window = self { UsageBreakdown(window, in: history) } else { nil }
        let totals = breakdown?.totals ?? history.summary(over: window).usage.totals
        let values: [MetricValue] = switch self {
        case .window(_, let first, let then):
            [first, then].compactMap { $0 }.compactMap { measure in totals[measure].map(measure.metricValue) }
        case .measure(let measure, _):
            totals[measure].map { [MetricValue(number: $0, kind: measure.metricValue($0).kind)] } ?? []
        }
        return (values.isEmpty ? nil : .values(label: label, values: values), breakdown)
    }

    static func append(to snapshot: inout ProviderSnapshot, for descriptors: [WidgetDescriptor], in history: UsageHistory?) {
        guard let history else { return }
        var breakdowns: [String: UsageBreakdown] = [:]
        for descriptor in descriptors {
            guard let row = descriptor.historyRow else { continue }
            let (line, breakdown) = row.reading(label: descriptor.metricLabel, in: history)
            if let line { snapshot.lines.append(line) }
            breakdowns[descriptor.key] = breakdown
        }
        snapshot.usageBreakdowns = breakdowns.isEmpty ? nil : breakdowns
    }

    /// How many days back from today the descriptors' rows reach, so a source reads exactly those.
    static func dayCount(for descriptors: [WidgetDescriptor]) -> Int? {
        descriptors.compactMap { $0.historyRow?.window.dayOffsets?.upperBound }.max().map { $0 + 1 }
    }
}

extension WidgetDescriptor {
    /// A window row is titled by its window. A measure row needs `title`, and its figure reads with the window's phrase.
    static func history(key: String, provider: Provider, title: LocalizedStringResource? = nil, _ row: HistoryRow) -> WidgetDescriptor {
        let phrase: LocalizedStringResource? = if case .measure = row { row.window.phrase } else { nil }
        var descriptor = values(key: key, provider: provider, title: title ?? row.window.title, valueWord: phrase)
        descriptor.historyRow = row
        if case .window(_, let first, let then) = row {
            descriptor.unreportedValues = [first, then].compactMap(\.self).map { $0.metricValue(0) }
        }
        return descriptor
    }
}
