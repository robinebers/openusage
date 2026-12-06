import Foundation

/// A row's title and value word are shown in the app's language. Its metric label stays English: a provider's
/// lines are matched on it, and the title in English is the label unless one is given.
extension WidgetDescriptor {
    /// Exports to the command line as a percent, under `export` or else the row's own key.
    static func percent(
        key: String,
        provider: Provider,
        title: LocalizedStringResource,
        metricLabel: String? = nil,
        export: String? = nil,
        periodDurationMs: Int? = nil,
        sessionStartSignal: WidgetData.SessionStartSignal? = nil
    ) -> WidgetDescriptor {
        WidgetDescriptor(provider, key, title, metricLabel, kind: .percent, limit: 100,
                         periodDurationMs: periodDurationMs, sessionStartSignal: sessionStartSignal)
            .exportingLimit(export ?? key, unit: "percent")
    }

    static func boundedDollars(
        key: String,
        provider: Provider,
        title: LocalizedStringResource,
        metricLabel: String? = nil,
        limit: Double,
        valueWord: LocalizedStringResource? = nil
    ) -> WidgetDescriptor {
        WidgetDescriptor(provider, key, title, metricLabel, kind: .dollars, limit: limit, valueWord: valueWord)
    }

    static func boundedCount(
        key: String,
        provider: Provider,
        title: LocalizedStringResource,
        limit: Double,
        periodDurationMs: Int? = nil
    ) -> WidgetDescriptor {
        WidgetDescriptor(provider, key, title, nil, kind: .count, limit: limit, periodDurationMs: periodDurationMs)
    }

    static func values(
        key: String,
        provider: Provider,
        title: LocalizedStringResource,
        metricLabel: String? = nil,
        valueWord: LocalizedStringResource? = nil,
        showsResetExpiries: Bool = false
    ) -> WidgetDescriptor {
        WidgetDescriptor(provider, key, title, metricLabel, kind: .dollars, limit: nil, valueWord: valueWord,
                         showsResetExpiries: showsResetExpiries)
    }

    /// A row that shows a provider's text, followed by `valueWord`.
    static func badge(
        key: String,
        provider: Provider,
        title: LocalizedStringResource,
        metricLabel: String,
        valueWord: LocalizedStringResource
    ) -> WidgetDescriptor {
        WidgetDescriptor(provider, key, title, metricLabel, kind: .count, limit: nil, valueWord: valueWord)
    }

    private init(
        _ provider: Provider, _ key: String, _ title: LocalizedStringResource, _ metricLabel: String?,
        kind: MetricKind, limit: Double?, valueWord: LocalizedStringResource? = nil, periodDurationMs: Int? = nil,
        sessionStartSignal: WidgetData.SessionStartSignal? = nil, showsResetExpiries: Bool = false
    ) {
        let sample = WidgetData(
            title: String(localized: title), kind: kind, used: 0, limit: limit, showsResetExpiries: showsResetExpiries,
            periodDurationMs: periodDurationMs, unboundedValueWord: valueWord.map { String(localized: $0) },
            sessionStartSignal: sessionStartSignal
        )
        self.init(provider: provider, key: key, metricLabel: metricLabel ?? title.english, sample: sample)
    }
}
