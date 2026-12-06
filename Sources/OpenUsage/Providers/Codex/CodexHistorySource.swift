import Foundation

/// Reads one ChatGPT analytics report on UTC days. Token counts and supplemental workspace credits have
/// separate ledgers so a refused or rate-limited credits report cannot hide the primary counts.
struct CodexHistorySource: UsageHistorySource {
    enum Report: Sendable {
        case counts, teamCredits, enterpriseCredits

        static func workspaceCredits(for planType: String?) -> Self? {
            switch planType?.lowercased() {
            case "team", "self_serve_business_prolite", "self_serve_business_usage_based", "sci", "sci_plus":
                .teamCredits
            case "business", "ent26", "enterprise_cbp_automation", "enterprise_cbp_usage_based", "enterprise",
                 "edu", "edu_plus", "edu_pro":
                .enterpriseCredits
            default:
                nil
            }
        }
    }

    var client: CodexUsageClient
    var accessToken: String
    var chatGPTAccountID: String?
    var cardID: String
    var report: Report

    var calendar: Calendar { .utc }
    var rereadInterval: TimeInterval? { RefreshSetting.secondaryReadInterval }

    func read(_ days: [Date], asOf: Date) async -> (days: [Date: UsageDay], rateLimitedFor: TimeInterval?) {
        guard let first = days.min(), let last = days.max() else { return ([:], nil) }
        let dates = [URLQueryItem(name: "start_date", value: Self.date(first)), URLQueryItem(name: "end_date", value: Self.date(last))]
        let byDay = dates + [URLQueryItem(name: "group_by", value: "day")]
        let (path, query, parse): (String, [URLQueryItem], (Data) -> CodexUsageReports.Report?) = switch report {
        case .counts: ("analytics/daily-workspace-usage-counts", byDay + [URLQueryItem(name: "workspace_user", value: "true")],
                       CodexUsageReports.counts)
        case .teamCredits: ("usage/daily-workspace-user-token-usage-breakdown", byDay, CodexUsageReports.workspaceCredits)
        case .enterpriseCredits: ("usage/daily-workspace-user-credit-usage", dates + [URLQueryItem(name: "breakdown", value: "model")],
                                  CodexUsageReports.enterpriseCredits)
        }
        return await readDays(days, label: "\(cardID) usage history: \(path)", tag: LogTag.plugin("codex"), rateLimitedAsOf: asOf, request: {
            try await client.fetchReport(path, query: query, accessToken: accessToken, accountID: chatGPTAccountID)
        }, parse: parse) { report, day in
            report.days[Self.date(day)] ?? report.quietDay
        }
    }

    /// A day start's UTC `yyyy-MM-dd`, the date format of the reports and their range parameters.
    static func date(_ day: Date) -> String { day.formatted(.iso8601.year().month().day()) }
}
