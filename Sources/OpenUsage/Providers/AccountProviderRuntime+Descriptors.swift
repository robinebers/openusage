import Foundation

extension AccountProviderRuntime {
    var widgetDescriptors: [WidgetDescriptor] {
        Self.widgetDescriptors(for: account)
    }

    static func widgetDescriptors(for account: Account) -> [WidgetDescriptor] {
        let provider = provider(for: account)
        return switch account.kind {
        case .claude:
            [
                .percent(key: "session", provider: provider, title: "Session", sessionStartSignal: .missingResetDate),
                .percent(key: "weekly", provider: provider, title: "Weekly"),
                .percent(key: "sonnet", provider: provider, title: "Sonnet"),
                .percent(key: "fable", provider: provider, title: "Fable"),
                .boundedDollars(key: "extra", provider: provider, title: "Extra Usage", metricLabel: "Extra usage spent",
                                limit: 100, valueWord: "spent")
                    .exportingLimit("extraUsage", unit: "usd", source: .progressOrValue(kind: .dollars)),
                rateLimitResets(provider)
            ]
        case .codex:
            [
                .percent(key: "session", provider: provider, title: "Session"),
                .percent(key: "weekly", provider: provider, title: "Weekly"),
                .percent(key: "spark", provider: provider, title: "Spark"),
                .percent(key: "sparkWeekly", provider: provider, title: "Spark Weekly"),
                .values(key: "credits", provider: provider, title: "Extra Usage", metricLabel: "Credits")
                    .exportingLimit("credits", kind: .balance, unit: "credits", source: .value(kind: .count, label: "credits")),
                .boundedCount(key: "creditLimit", provider: provider, title: "Credit Limit", limit: 0),
                rateLimitResets(provider),
                .history(key: "today", provider: provider, .window(.today, .tokens)),
                .history(key: "yesterday", provider: provider, .window(.yesterday, .tokens)),
                .history(key: "last30", provider: provider, .window(.lastDays(30), .tokens))
            ]
        case .cursor:
            [
                .percent(key: "usage", provider: provider, title: "Total Usage", metricLabel: "Total usage", export: "totalUsage"),
                .percent(key: "auto", provider: provider, title: "Build Models", metricLabel: "Cursor Models", export: "autoUsage"),
                .percent(key: "api", provider: provider, title: "Other Models", export: "apiUsage"),
                .boundedDollars(key: "onDemand", provider: provider, title: "Extra Usage", metricLabel: "On-demand",
                                limit: 100, valueWord: "spent")
                    .exportingLimit("onDemand", unit: "usd", source: .progressOrValue(kind: .dollars)),
                .percent(key: "grokBot", provider: provider, title: "Grok Bot", metricLabel: "Grok Bot usage"),
                .boundedCount(key: "requests", provider: provider, title: "Requests", limit: 500,
                              periodDurationMs: CursorUsageMapper.billingPeriodMs)
                    .exportingLimit("requests", unit: "requests"),
                .values(key: "credits", provider: provider, title: "Credits", valueWord: "left")
                    .exportingLimit("credits", kind: .balance, unit: "usd", source: .value(kind: .dollars)),
                .history(key: "today", provider: provider, .window(.today, .spend, then: .tokens)),
                .history(key: "yesterday", provider: provider, .window(.yesterday, .spend, then: .tokens)),
                .history(key: "last30", provider: provider, .window(.lastDays(30), .spend, then: .tokens))
            ]
        case .amp:
            [
                .boundedDollars(key: "agent", provider: provider, title: "Agent Usage", limit: 20)
                    .exportingLimit("agentUsage", unit: "usd"),
                .boundedCount(key: "orbHours", provider: provider, title: "Orb Hours", limit: 750)
                    .exportingLimit("orbHours", unit: "hours"),
                .percent(key: "free", provider: provider, title: "Amp Free"),
                .values(key: "credits", provider: provider, title: "Credits", metricLabel: "Individual Credits", valueWord: "left")
                    .exportingLimit("credits", kind: .balance, unit: "usd", source: .value(kind: .dollars))
            ]
        case .antigravity:
            AntigravityMetric.all.map { metric in
                .percent(key: metric.key, provider: provider, title: metric.title, metricLabel: metric.label,
                         export: metric.exportKey, periodDurationMs: metric.window.periodMs,
                         sessionStartSignal: metric.window == .session ? .missingResetDate : nil)
            }
        case .copilot where account.organization != nil:
            [
                .values(key: "orgCredits", provider: provider, title: "Org Credits")
                    .exportingLimit("orgCredits", unit: "credits", source: .value(kind: .count, label: "credits")),
                .values(key: "orgSpend", provider: provider, title: "Org Spend", valueWord: "spent")
                    .exportingLimit("orgSpend", unit: "usd", source: .value(kind: .dollars))
            ]
        case .copilot:
            [
                .percent(key: "premium", provider: provider, title: "Credits", metricLabel: "Credits")
                    .exportingLimit("premiumCredits", unit: "credits", source: .progressOrValue(kind: .count)),
                .values(key: "extra", provider: provider, title: "Extra Usage")
                    .exportingLimit("extraUsage", unit: "count", source: .value(kind: .count)),
                .boundedCount(key: "chat", provider: provider, title: "Chat", limit: 0)
                    .exportingLimit("chat", unit: "percent"),
                .boundedCount(key: "completions", provider: provider, title: "Completions", limit: 0)
                    .exportingLimit("completions", unit: "percent")
            ]
        case .devin:
            [
                .percent(key: "daily", provider: provider, title: "Daily", metricLabel: "Daily quota"),
                .percent(key: "weekly", provider: provider, title: "Weekly", metricLabel: "Weekly quota"),
                .values(key: "extra", provider: provider, title: "Extra Usage", metricLabel: "Extra usage balance", valueWord: "left")
                    .exportingLimit("extraUsageBalance", kind: .balance, unit: "usd", source: .value(kind: .dollars))
            ]
        case .grok:
            [
                .percent(key: "weekly", provider: provider, title: "Weekly", metricLabel: "Weekly limit"),
                // The badge holds the amount and the descriptor its word. The label differs from the one saved
                // readings carried with "cap" in the text, so those never show it twice.
                .badge(key: "payAsYouGo", provider: provider, title: "Extra Usage", metricLabel: "Pay-as-you-go cap", valueWord: "cap")
            ]
        case .muse:
            [
                .percent(key: "session", provider: provider, title: "Session", sessionStartSignal: .missingResetDate),
                .percent(key: "weekly", provider: provider, title: "Weekly")
            ]
        case .ollama:
            [
                .percent(key: "session", provider: provider, title: "Session"),
                .percent(key: "weekly", provider: provider, title: "Weekly"),
                .percent(key: "monthly", provider: provider, title: "Monthly"),
                .values(key: "purchasedCredits", provider: provider, title: "Extra Usage", metricLabel: "Purchased Credits", valueWord: "left")
                    .exportingLimit("purchasedCredits", kind: .balance, unit: "usd", source: .value(kind: .dollars)),
                .history(key: "today", provider: provider, .window(.today, .usageValue, then: .tokens)),
                .history(key: "yesterday", provider: provider, .window(.yesterday, .usageValue, then: .tokens)),
                .history(key: "last30", provider: provider, .window(.lastDays(30), .usageValue, then: .tokens)),
                .history(key: "requests", provider: provider, title: "Requests", .measure(.requests, over: .lastDays(30)))
            ]
        case .opencodeGo:
            [
                .percent(key: "session", provider: provider, title: "Session", sessionStartSignal: .missingResetDate),
                .percent(key: "weekly", provider: provider, title: "Weekly"),
                .percent(key: "monthly", provider: provider, title: "Monthly")
            ]
        case .openrouter:
            [
                .values(key: "balance", provider: provider, title: "Balance", valueWord: "left")
                    .exportingLimit("balance", kind: .balance, unit: "usd", source: .value(kind: .dollars)),
                .history(key: "today", provider: provider, .window(.today, .spend)),
                .history(key: "yesterday", provider: provider, .window(.yesterday, .spend)),
                .history(key: "week", provider: provider, .window(.thisWeek, .spend)),
                .history(key: "month", provider: provider, .window(.thisMonth, .spend)),
                .history(key: "prior30", provider: provider, .window(.priorDays(30), .spend)),
                .boundedDollars(key: "keyLimit", provider: provider, title: "Key Limit", limit: 100)
                    .exportingLimit("keyLimit", unit: "usd"),
                .boundedDollars(key: "budget", provider: provider, title: "Budget", limit: 100),
                .boundedCount(key: "freeRequests", provider: provider, title: "Free Requests", limit: 50)
            ]
        case .zai:
            [
                .percent(key: "session", provider: provider, title: "Session"),
                .percent(key: "weekly", provider: provider, title: "Weekly"),
                .boundedCount(key: "webSearches", provider: provider, title: "Web Searches", limit: 0)
                    .exportingLimit("webSearches", unit: "searches"),
                rateLimitResets(provider)
            ]
        }
    }

    private static func rateLimitResets(_ provider: Provider) -> WidgetDescriptor {
        .values(key: "rateLimitResets", provider: provider, title: "Limit Resets", metricLabel: MetricLine.resetsLabel,
                showsResetExpiries: true)
            .exportingLimit("rateLimitResets", kind: .balance, unit: "resets", source: .value(kind: .count, label: "available"))
    }
}
