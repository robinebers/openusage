import Foundation

struct ProviderSnapshot: Hashable, Sendable, Codable {
    let providerID: String
    let displayName: String
    var antigravityProfileID: UUID?
    var plan: String?
    var lines: [MetricLine]
    /// Range details read with these lines, keyed by descriptor key.
    var usageBreakdowns: [String: UsageBreakdown]?
    /// Row titles this reading renames, keyed by line label.
    var lineTitles: [String: String]?
    /// Labels of lines the provider keeps serving past from another pool. See `WidgetData.drawsOnReserve`.
    var reserveBackedLines: [String]?
    /// Claude's last reset-grants answer, so each reset keeps its kind and Use at launch.
    var resetGrants: ClaudeResetGrantStatus?
    var notice: String?
    var refreshedAt: Date

    init(
        providerID: String,
        displayName: String,
        plan: String? = nil,
        lines: [MetricLine],
        notice: String? = nil,
        refreshedAt: Date = Date()
    ) {
        self.providerID = providerID
        self.displayName = displayName
        self.plan = plan
        self.lines = lines
        self.notice = notice
        self.refreshedAt = refreshedAt
    }

    func line(label: String) -> MetricLine? {
        lines.first { $0.label == label }
    }

    var staleAt: Date { refreshedAt.addingTimeInterval(RefreshSetting.stalenessThreshold) }

    func isStale(at date: Date) -> Bool { date >= staleAt }

    init(provider: Provider, plan: String?, lines: [MetricLine], notice: String? = nil, refreshedAt: Date = Date()) {
        self.init(providerID: provider.id, displayName: provider.displayName, plan: plan, lines: lines, notice: notice,
                  refreshedAt: refreshedAt)
    }
}

struct RefreshFailure: Error, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case rateLimited(retryAfter: TimeInterval?)
        case unreachable
        /// No network path, which can pass within seconds. See `URLError.meansOffline`.
        case offline
        case refused
    }

    /// Shown to the user, in the app's language.
    var message: String
    var kind: Kind
    /// The same message in English, for the log.
    var logMessage: String
}

extension RefreshFailure {
    init(error: Error) {
        let kind: Kind = switch error {
        case ProviderError.rateLimited(let retryAfter): .rateLimited(retryAfter: retryAfter)
        case let error as URLError where error.meansOffline: .offline
        case ProviderError.unreachable(_, offline: true): .offline
        case is URLError, ProviderError.connectionFailed, ProviderError.unreachable: .unreachable
        default: .refused
        }
        self.init(message: error.localizedDescription, kind: kind, logMessage: error.logDescription)
    }

    init(_ message: LocalizedStringResource, kind: Kind) {
        self.init(message: String(localized: message), kind: kind, logMessage: message.english)
    }
}
