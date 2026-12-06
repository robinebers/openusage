import Foundation

/// A row's title and value word are shown in the app's language. Its metric label stays English: a provider's
/// lines are matched on it, and the title in English is the label unless one is given.
extension WidgetDescriptor {
    static func percent(
        key: String,
        provider: Provider,
        title: LocalizedStringResource,
        metricLabel: String? = nil,
        periodDurationMs: Int? = nil,
        sessionStartSignal: WidgetData.SessionStartSignal? = nil
    ) -> WidgetDescriptor {
        var sample = WidgetData(title: String(localized: title), kind: .percent, used: 0, limit: 100, periodDurationMs: periodDurationMs)
        sample.sessionStartSignal = sessionStartSignal
        return WidgetDescriptor(provider: provider, key: key, metricLabel: metricLabel ?? title.english, sample: sample)
    }

    static func boundedDollars(
        key: String,
        provider: Provider,
        title: LocalizedStringResource,
        metricLabel: String? = nil,
        limit: Double,
        valueWord: LocalizedStringResource? = nil
    ) -> WidgetDescriptor {
        WidgetDescriptor(provider: provider, key: key, metricLabel: metricLabel ?? title.english,
                         sample: WidgetData(title: String(localized: title), kind: .dollars, used: 0, limit: limit,
                                            unboundedValueWord: valueWord.map { String(localized: $0) }))
    }

    static func boundedCount(
        key: String,
        provider: Provider,
        title: LocalizedStringResource,
        metricLabel: String? = nil,
        limit: Double,
        periodDurationMs: Int? = nil
    ) -> WidgetDescriptor {
        WidgetDescriptor(provider: provider, key: key, metricLabel: metricLabel ?? title.english,
                         sample: WidgetData(title: String(localized: title), kind: .count, used: 0, limit: limit,
                                            periodDurationMs: periodDurationMs))
    }

    static func values(
        key: String,
        provider: Provider,
        title: LocalizedStringResource,
        metricLabel: String? = nil,
        valueWord: LocalizedStringResource? = nil,
        showsResetExpiries: Bool = false
    ) -> WidgetDescriptor {
        var sample = WidgetData(title: String(localized: title), kind: .dollars, used: 0, limit: nil,
                                unboundedValueWord: valueWord.map { String(localized: $0) })
        sample.showsResetExpiries = showsResetExpiries
        return WidgetDescriptor(provider: provider, key: key, metricLabel: metricLabel ?? title.english, sample: sample)
    }

    /// A row that shows a provider's text, followed by `valueWord` when given.
    static func badge(
        key: String,
        provider: Provider,
        title: LocalizedStringResource,
        metricLabel: String? = nil,
        valueWord: LocalizedStringResource? = nil
    ) -> WidgetDescriptor {
        WidgetDescriptor(provider: provider, key: key, metricLabel: metricLabel ?? title.english,
                         sample: WidgetData(title: String(localized: title), kind: .count, used: 0, limit: nil,
                                            unboundedValueWord: valueWord.map { String(localized: $0) }))
    }
}
