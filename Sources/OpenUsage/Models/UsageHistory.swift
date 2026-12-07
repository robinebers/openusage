import Foundation

/// One quantity a provider reports for a span. Never estimated, never priced.
enum UsageMeasure: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case spend
    /// Spend on the user's own provider keys; never added to `spend`.
    case byokSpend
    case usageValue
    case credits
    case usageEvents
    case requests
    case turns
    case tokens
    case inputTokens
    case cacheReadTokens
    case cacheWriteTokens
    case outputTokens
    case reasoningTokens

    /// The kinds of token a provider may split its total into, with their short names.
    static let tokenParts: [(measure: UsageMeasure, title: String)] = [
        (.inputTokens, String(localized: "Input")), (.cacheReadTokens, String(localized: "Cache Read")),
        (.cacheWriteTokens, String(localized: "Cache Write")), (.outputTokens, String(localized: "Output")),
        (.reasoningTokens, String(localized: "Reasoning")),
    ]

    func metricValue(_ number: Double) -> MetricValue {
        switch self {
        case .spend, .usageValue: MetricValue(number: number, kind: .dollars)
        case .byokSpend: MetricValue(number: number, kind: .dollars, label: "BYOK")
        case .credits: MetricValue(number: number, kind: .count, label: "credits")
        case .usageEvents: MetricValue(number: number, kind: .count, label: "events")
        case .requests: MetricValue(number: number, kind: .count, label: "requests")
        case .turns: MetricValue(number: number, kind: .count, label: "turns")
        case .tokens, .inputTokens, .cacheReadTokens, .cacheWriteTokens, .outputTokens, .reasoningTokens:
            MetricValue(number: number, kind: .count, label: "tokens")
        }
    }
}

/// The measures a provider reported for one span. A missing measure was not reported, which is never zero.
struct UsageTotals: Codable, Hashable, Sendable {
    var values: [UsageMeasure: Double] = [:]

    static func zero(_ measures: [UsageMeasure]) -> UsageTotals {
        UsageTotals(values: Dictionary(uniqueKeysWithValues: measures.map { ($0, 0) }))
    }

    subscript(_ measure: UsageMeasure) -> Double? { values[measure] }

    /// Sums what either reports, so a day missing a measure doesn't cost the range the rest of it.
    func adding(_ other: UsageTotals) -> UsageTotals {
        UsageTotals(values: values.merging(other.values, uniquingKeysWith: +))
    }
}

struct UsageDay: Hashable, Sendable {
    var totals: UsageTotals
    /// What the provider reported by model for the day; nil when it named none.
    var byModel: [String: UsageTotals]?

    /// Adds another reading's figures, in total and model by model.
    mutating func add(_ other: UsageDay) {
        totals = totals.adding(other.totals)
        if let models = other.byModel { byModel = (byModel ?? [:]).merging(models) { $0.adding($1) } }
    }
}

enum UsageWindow: Codable, Hashable, Sendable {
    case today
    case yesterday
    /// Today and the days before it.
    case lastDays(Int)
    /// The days before today.
    case priorDays(Int)
    /// The calendar's week or month so far; the source's calendar sets where a week starts.
    case thisWeek
    case thisMonth

    var title: LocalizedStringResource {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .lastDays(let count): "Last \(count) Days"
        case .priorDays(let count): "Prior \(count) Days"
        case .thisWeek: "This Week"
        case .thisMonth: "This Month"
        }
    }

    var phrase: LocalizedStringResource {
        switch self {
        case .today: "today"
        case .yesterday: "yesterday"
        case .lastDays(let count): "in \(count) days"
        case .priorDays(let count): "in prior \(count) days"
        case .thisWeek: "this week"
        case .thisMonth: "this month"
        }
    }

    /// Nil for a window whose length depends on the calendar.
    var dayOffsets: ClosedRange<Int>? {
        switch self {
        case .today: 0...0
        case .yesterday: 1...1
        case .lastDays(let count): 0...(count - 1)
        case .priorDays(let count): 1...count
        case .thisWeek, .thisMonth: nil
        }
    }
}

/// Usage a provider reported per local day, as of one moment.
struct UsageHistory: Hashable, Sendable {
    let calendar: Calendar
    let asOf: Date
    /// Keyed by day start; a day that is absent was not read.
    var days: [Date: UsageDay] = [:]
    /// A window's totals as the provider reported them; each measure they report wins over the sum of days.
    var reported: [UsageWindow: UsageTotals] = [:]

    /// The starts of the days `offsets` back from the day holding `now`.
    static func dayStarts(_ offsets: some Sequence<Int>, now: Date, calendar: Calendar) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return offsets.compactMap { calendar.date(byAdding: .day, value: -$0, to: today).map(calendar.startOfDay) }
    }

    /// The window's read days added up, each measure the provider reported for the window standing in for
    /// its sum, and how many of the window's days are unread. Sources record a successfully read date even
    /// when the provider had no activity to report, and a window the provider reported has no unread day.
    func summary(over window: UsageWindow) -> (usage: UsageDay, unread: Int) {
        var usage = UsageDay(totals: UsageTotals())
        var unread = 0
        if let offsets = window.dayOffsets {
            for start in Self.dayStarts(offsets, now: asOf, calendar: calendar) {
                if let day = days[start] { usage.add(day) } else { unread += 1 }
            }
        } else if let interval = calendar.dateInterval(of: window == .thisWeek ? .weekOfYear : .month, for: asOf) {
            for day in days.filter({ interval.contains($0.key) }).values { usage.add(day) }
        }
        if let reported = reported[window] {
            usage.totals.values.merge(reported.values) { _, reported in reported }
            unread = 0
        }
        return (usage, unread)
    }
}

/// What Top Models shows and ranks by.
enum ModelFigure: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case cost
    case tokens
    /// A model's part of the range's credits or turns, for a provider with no dollars or tokens by model.
    case share

    static let key = "usageBreakdownModelFigure"

    var label: String {
        switch self {
        case .cost: String(localized: "Cost")
        case .tokens: String(localized: "Tokens")
        case .share: String(localized: "Share")
        }
    }

    func text(_ number: Double) -> String {
        switch self {
        case .cost: MetricFormatter.number(number, kind: .dollars, style: .row)
        case .tokens: MetricFormatter.number(number, kind: .count, style: .row)
        case .share: number.formatted(.percent.precision(.fractionLength(0)).locale(Locale(identifier: "en_US")))
        }
    }
}

/// What a window's hover detail shows: what it charged, its tokens by kind, and its top models.
struct UsageBreakdown: Codable, Hashable, Sendable {
    struct Model: Codable, Hashable, Sendable {
        let name: String
        let dollars: Double?
        let tokens: Double?
        let share: Double?

        func number(_ figure: ModelFigure) -> Double? {
            switch figure {
            case .cost: dollars
            case .tokens: tokens
            case .share: share
            }
        }
    }

    struct TokenPart: Hashable, Sendable {
        let title: String
        let number: Double
    }

    static let shownModels = 5
    private static let dollarMeasures: [UsageMeasure] = [.spend, .usageValue]

    let window: UsageWindow
    private let reportingDay: Date
    private let reportingTimeZone: TimeZone
    let totals: UsageTotals
    private let unreadDays: Int
    /// Only the names and figures shown in the popover are kept with the snapshot.
    private let rankings: [ModelFigure: [Model]]
    /// What the models report, in order of preference. Credits or turns supply a share when neither
    /// dollars nor tokens were reported by model.
    var modelFigures: [ModelFigure] { ModelFigure.allCases.filter { rankings[$0] != nil } }

    init(_ window: UsageWindow, in history: UsageHistory) {
        let (usage, unread) = history.summary(over: window)
        let totals = usage.totals
        let models = usage.byModel ?? [:]
        func isReported(_ measure: UsageMeasure) -> Bool {
            models.values.contains { ($0[measure] ?? 0) > 0 }
        }
        let dollars = Self.dollarMeasures.first(where: isReported)
        let hasTokens = isReported(.tokens)
        let share = [UsageMeasure.credits, .turns].first { (totals[$0] ?? 0) > 0 && isReported($0) }

        self.window = window
        reportingDay = history.calendar.startOfDay(for: history.asOf)
        reportingTimeZone = history.calendar.timeZone
        self.totals = totals
        let everyModel = models.map { name, model in
            let fraction = share.flatMap { measure -> Double? in
                guard let amount = model[measure], let total = totals[measure] else { return nil }
                let contribution = amount / total
                return contribution.isFinite ? contribution : nil
            }
            return Model(
                name: name,
                dollars: dollars.flatMap { model[$0] },
                tokens: hasTokens ? model[.tokens] : nil,
                share: fraction
            )
        }
        let figures: [ModelFigure] = (dollars == nil ? [] : [.cost]) + (hasTokens ? [.tokens] : [])
        let available: [ModelFigure] = figures.isEmpty && share != nil ? [.share] : figures
        unreadDays = unread
        rankings = Dictionary(uniqueKeysWithValues: available.map { ($0, Self.rank(everyModel, by: $0)) })
    }

    /// Relative window names expire at midnight on the source's clock.
    func archivedTitle(at now: Date = Date()) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = reportingTimeZone
        guard !calendar.isDate(reportingDay, inSameDayAs: now),
              let end = calendar.date(byAdding: .day, value: -(window.dayOffsets?.lowerBound ?? 0), to: reportingDay)
        else { return nil }
        let date = end.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: reportingTimeZone))
        switch window {
        case .today, .yesterday: return date
        case .lastDays(let count), .priorDays(let count): return String(localized: "\(count) Days Ending \(date)")
        case .thisWeek: return String(localized: "Week Through \(date)")
        case .thisMonth: return String(localized: "Month Through \(date)")
        }
    }

    func models(by figure: ModelFigure) -> [Model] { rankings[figure] ?? [] }

    /// The top models by `figure`, the rest as Other.
    private static func rank(_ models: [Model], by figure: ModelFigure) -> [Model] {
        let ranked = models.filter { $0.number(figure) != nil }.sorted {
            let (left, right) = ($0.number(figure) ?? 0, $1.number(figure) ?? 0)
            return left != right ? left > right : $0.name < $1.name
        }
        let rest = ranked.dropFirst(Self.shownModels)
        guard !rest.isEmpty else { return ranked }
        func sum(_ number: (Model) -> Double?) -> Double? {
            let values = rest.compactMap(number)
            return values.isEmpty ? nil : values.reduce(0, +)
        }
        return ranked.prefix(Self.shownModels) + [Model(name: String(localized: "Other"), dollars: sum(\.dollars), tokens: sum(\.tokens), share: sum(\.share))]
    }

    /// Every figure is zero, so there is nothing to show beyond a zero total. Unread days can still have
    /// activity, unless nothing at all was reported for the range.
    var isEmpty: Bool {
        (unreadDays == 0 || totals.values.isEmpty) && totals.values.values.allSatisfy { $0 == 0 }
    }

    /// What the window charged, then its tokens and any spend on the user's own keys. A window that
    /// reports neither dollars nor tokens falls back to the first thing it does report.
    var figures: [String] {
        let charged = Self.dollarMeasures.first { totals[$0] != nil }
        let shown = [charged, .tokens, .byokSpend].compactMap(\.self).filter { measure in
            guard let number = totals[measure] else { return false }
            return measure != .byokSpend || number > 0
        }
        let measures = shown.isEmpty ? Array(UsageMeasure.allCases.filter { totals[$0] != nil }.prefix(1)) : shown
        return measures.compactMap { measure in
            totals[measure].map { MetricFormatter.string(for: measure.metricValue($0), style: .row) }
        }
    }

    /// The kinds of token that have any, largest first.
    var tokenParts: [TokenPart] {
        UsageMeasure.tokenParts
            .compactMap { part in totals[part.measure].map { TokenPart(title: part.title, number: $0) } }
            .filter { $0.number > 0 }
            .sorted { $0.number > $1.number }
    }

    /// Some providers count cached tokens inside input, so only parts that add up to the total can be
    /// drawn as shares of it.
    var tokenPartsFillTotal: Bool {
        guard let total = totals[.tokens], total > 0 else { return false }
        return abs(tokenParts.reduce(0) { $0 + $1.number } - total) < 1
    }
}
