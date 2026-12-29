import Foundation

/// Each provider's metrics, declared once for the dashboard, the sample data and the command line. An
/// account shows them in this order, and a metric's `export` is what the command line prints for it.
extension Provider {
    var widgetDescriptors: [WidgetDescriptor] {
        switch kind {
        case .claude:
            [
                percent("session", "Session", startsOnFirstUse: true),
                percent("weekly", "Weekly"),
                percent("sonnet", "Sonnet"),
                percent("fable", "Fable"),
                metric("extra", "Extra Usage", metricLabel: "Extra usage spent", limit: 100, valueWord: "spent",
                       export: .init("extraUsage", unit: "usd", source: .progressOrValue(kind: .dollars))),
                rateLimitResets
            ]
        case .codex:
            [
                percent("session", "Session"),
                percent("weekly", "Weekly"),
                percent("spark", "Spark"),
                percent("sparkWeekly", "Spark Weekly"),
                metric("credits", "Extra Usage", metricLabel: "Credits",
                       export: .init("credits", kind: .balance, unit: "credits", source: .value(kind: .count, label: "credits"))),
                metric("creditLimit", "Credit Limit", kind: .count, limit: 0),
                rateLimitResets,
                history("today", .window(.today, .tokens)),
                history("yesterday", .window(.yesterday, .tokens)),
                history("last30", .window(.lastDays(30), .tokens))
            ]
        case .cursor:
            [
                percent("usage", "Total Usage", metricLabel: "Total usage", exportKey: "totalUsage"),
                percent("auto", "Build Models", metricLabel: "Cursor Models", exportKey: "autoUsage"),
                percent("api", "Other Models", exportKey: "apiUsage"),
                metric("onDemand", "Extra Usage", metricLabel: "On-demand", limit: 100, valueWord: "spent",
                       export: .init("onDemand", unit: "usd", source: .progressOrValue(kind: .dollars))),
                percent("grokBot", "Grok Bot", metricLabel: "Grok Bot usage"),
                metric("requests", "Requests", kind: .count, limit: 500, periodDurationMs: CursorUsageMapper.billingPeriodMs,
                       export: .init("requests", unit: "requests")),
                metric("credits", "Credits", valueWord: "left",
                       export: .init("credits", kind: .balance, unit: "usd", source: .value(kind: .dollars))),
                history("today", .window(.today, .spend, then: .tokens)),
                history("yesterday", .window(.yesterday, .spend, then: .tokens)),
                history("last30", .window(.lastDays(30), .spend, then: .tokens))
            ]
        case .amp:
            [
                metric("agent", "Agent Usage", limit: 20, export: .init("agentUsage", unit: "usd")),
                metric("orbHours", "Orb Hours", kind: .count, limit: 750, export: .init("orbHours", unit: "hours")),
                percent("free", "Amp Free"),
                metric("credits", "Credits", metricLabel: "Individual Credits", valueWord: "left",
                       export: .init("credits", kind: .balance, unit: "usd", source: .value(kind: .dollars)))
            ]
        case .antigravity:
            AntigravityMetric.all.map { metric in
                percent(metric.key, metric.title, metricLabel: metric.label, exportKey: metric.exportKey,
                        periodDurationMs: metric.window.periodMs, startsOnFirstUse: metric.window == .session)
            }
        case .capy:
            [
                metric("credits", "Credits", export: .init("credits", kind: .balance, unit: "usd", source: .progressOrValue(kind: .dollars))),
                metric("reviewCredits", "Reviews", kind: .count,
                       export: .init("reviewCredits", kind: .balance, unit: "credits", source: .progressOrValue(kind: .count))),
                metric("machineMinutes", "Minutes", kind: .count,
                       export: .init("machineMinutes", kind: .balance, unit: "minutes", source: .progressOrValue(kind: .count))),
                history("today", .window(.today, .spend, then: .tokens)),
                history("yesterday", .window(.yesterday, .spend, then: .tokens)),
                history("last30", .window(.lastDays(30), .spend, then: .tokens))
            ]
        case .copilot where organization != nil:
            [
                metric("orgCredits", "Org Credits",
                       export: .init("orgCredits", unit: "credits", source: .value(kind: .count, label: "credits"))),
                metric("orgSpend", "Org Spend", valueWord: "spent",
                       export: .init("orgSpend", unit: "usd", source: .value(kind: .dollars)))
            ]
        case .copilot:
            [
                metric("premium", "Credits", kind: .percent, limit: 100,
                       export: .init("premiumCredits", unit: "credits", source: .progressOrValue(kind: .count))),
                metric("extra", "Extra Usage", export: .init("extraUsage", unit: "count", source: .value(kind: .count))),
                metric("chat", "Chat", kind: .count, limit: 0, export: .init("chat", unit: "percent")),
                metric("completions", "Completions", kind: .count, limit: 0, export: .init("completions", unit: "percent"))
            ]
        case .devin:
            [
                percent("daily", "Daily", metricLabel: "Daily quota"),
                percent("weekly", "Weekly", metricLabel: "Weekly quota"),
                metric("extra", "Extra Usage", metricLabel: "Extra usage balance", valueWord: "left",
                       export: .init("extraUsageBalance", kind: .balance, unit: "usd", source: .value(kind: .dollars)))
            ]
        case .nexus:
            [
                percent("session", "Session", startsOnFirstUse: true),
                percent("monthly", "Monthly")
            ]
        case .grok:
            [
                percent("weekly", "Weekly", metricLabel: "Weekly limit"),
                // The badge holds the amount and the descriptor its word. The label differs from the one saved
                // readings carried with "cap" in the text, so those never show it twice.
                metric("payAsYouGo", "Extra Usage", metricLabel: "Pay-as-you-go cap", kind: .count, valueWord: "cap")
            ]
        case .kiro:
            [
                metric("credits", "Credits", kind: .count, limit: 1000,
                       export: .init("credits", unit: "credits", source: .progressOrValue(kind: .count, label: "used")))
            ] + (1...KiroUsageMapper.bonusSlots).map { slot in
                // Each reading titles a bonus row after its grant, such as Kiro holiday credits.
                metric("bonus\(slot)", "Bonus \(slot)", metricLabel: KiroUsageMapper.bonusLabel(slot), kind: .count, limit: 500,
                       export: .init("bonus\(slot)", unit: "credits"))
            } + [
                metric("extra", "Extra Usage", metricLabel: "Extra Credits", kind: .count, limit: 10000,
                       export: .init("extraCredits", unit: "credits"))
            ]
        case .muse:
            [
                percent("session", "Session", startsOnFirstUse: true),
                percent("weekly", "Weekly")
            ]
        case .ollama:
            [
                percent("session", "Session"),
                percent("weekly", "Weekly"),
                percent("monthly", "Monthly"),
                metric("purchasedCredits", "Extra Usage", metricLabel: "Purchased Credits", valueWord: "left",
                       export: .init("purchasedCredits", kind: .balance, unit: "usd", source: .value(kind: .dollars))),
                history("today", .window(.today, .usageValue, then: .tokens)),
                history("yesterday", .window(.yesterday, .usageValue, then: .tokens)),
                history("last30", .window(.lastDays(30), .usageValue, then: .tokens)),
                history("requests", title: "Requests", .measure(.requests, over: .lastDays(30)))
            ]
        case .opencodeGo:
            [
                percent("session", "Session", startsOnFirstUse: true),
                percent("weekly", "Weekly"),
                percent("monthly", "Monthly")
            ]
        case .openrouter:
            [
                metric("balance", "Balance", valueWord: "left",
                       export: .init("balance", kind: .balance, unit: "usd", source: .value(kind: .dollars))),
                history("today", .window(.today, .spend)),
                history("yesterday", .window(.yesterday, .spend)),
                history("week", .window(.thisWeek, .spend)),
                history("month", .window(.thisMonth, .spend)),
                history("prior30", .window(.priorDays(30), .spend)),
                metric("keyLimit", "Key Limit", limit: 100, export: .init("keyLimit", unit: "usd")),
                metric("budget", "Budget", limit: 100),
                metric("freeRequests", "Free Requests", kind: .count, limit: 50)
            ]
        case .vercel:
            [
                percent("session", "Session", startsOnFirstUse: true),
                percent("monthly", "Monthly"),
                metric("credits", "Extra Usage", metricLabel: "AI Gateway Credits", valueWord: "left",
                       export: .init("credits", kind: .balance, unit: "usd", source: .value(kind: .dollars)))
            ]
        case .zai:
            [
                percent("session", "Session"),
                percent("weekly", "Weekly"),
                metric("webSearches", "Web Searches", kind: .count, limit: 0, export: .init("webSearches", unit: "searches")),
                rateLimitResets
            ]
        }
    }

    private var rateLimitResets: WidgetDescriptor {
        metric("rateLimitResets", "Limit Resets", metricLabel: MetricLine.resetsLabel, showsResetExpiries: true,
               export: .init("rateLimitResets", kind: .balance, unit: "resets", source: .value(kind: .count, label: "available")))
    }

    /// A percent of a limit, exported as one under `exportKey` or else the metric's own key.
    func percent(
        _ key: String, _ title: LocalizedStringResource, metricLabel: String? = nil, exportKey: String? = nil,
        periodDurationMs: Int? = nil, startsOnFirstUse: Bool = false
    ) -> WidgetDescriptor {
        metric(key, title, metricLabel: metricLabel, kind: .percent, limit: 100, periodDurationMs: periodDurationMs,
               startsOnFirstUse: startsOnFirstUse, export: .init(exportKey ?? key, unit: "percent"))
    }

    /// A metric's title and value word are shown in the app's language. Its label stays English: a provider's
    /// lines are matched on it, and the title in English is the label unless one is given. A metric with a
    /// `limit` is measured against it, and one without shows its values, or a provider's text before `valueWord`.
    func metric(
        _ key: String, _ title: LocalizedStringResource, metricLabel: String? = nil, kind: MetricKind = .dollars,
        limit: Double? = nil, periodDurationMs: Int? = nil, valueWord: LocalizedStringResource? = nil,
        showsResetExpiries: Bool = false, startsOnFirstUse: Bool = false, export: LimitResourceDescriptor? = nil
    ) -> WidgetDescriptor {
        let sample = WidgetData(
            title: String(localized: title), kind: kind, used: 0, limit: limit, showsResetExpiries: showsResetExpiries,
            periodDurationMs: periodDurationMs, unboundedValueWord: valueWord.map { String(localized: $0) },
            startsOnFirstUse: startsOnFirstUse
        )
        return WidgetDescriptor(provider: self, key: key, metricLabel: metricLabel ?? title.english, sample: sample, limitResource: export)
    }
}
