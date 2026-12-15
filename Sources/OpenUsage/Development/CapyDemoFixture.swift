#if OPENUSAGE_DEVELOPMENT
import Foundation

/// The approved Capy card's fictional organization. Its balances go through the billing state decoder and its
/// ranges through the same totals the usage series fills.
enum CapyDemoFixture {
    static func usage(now: Date) -> CapyUsage {
        let reset = Date(timeIntervalSince1970: (now.timeIntervalSince1970 + (5 * 24 + 14) * 3_600).rounded())
        let start = reset.addingTimeInterval(-31 * 24 * 3_600)
        var usage = CapyUsage(
            credits: .init(remaining: 111.55),
            today: .init(billedDollars: 8.62, tokens: 3_700_000),
            yesterday: .init(billedDollars: 21.17, tokens: 9_500_000),
            last30Days: .init(billedDollars: 492.18, tokens: 218_400_000),
            period: .init(start: start, end: reset,
                          totals: .init(billedDollars: 208.45, tokens: 96_200_000, connectedSubscription: 50.60, byok: 12.80))
        )
        // swiftlint:disable:next force_try
        usage.apply(try! CapyBillingState.decode(Data(billingState(start: start, reset: reset).utf8)))
        return usage
    }

    static func billingState(start: Date, reset: Date) -> String {
        let (start, reset) = (OpenUsageISO8601.string(from: start), OpenUsageISO8601.string(from: reset))
        return """
        {"balance":{"grantedCredits":320,"usedCredits":208.45,"remainingCredits":111.55,"unlimited":false,
                    "sources":[{"kind":"plan","resetsAt":"\(reset)"},{"kind":"purchase","resetsAt":null}]},
         "period":{"start":"\(start)","end":"\(reset)"},
         "included":[
           {"feature":"review_credits","units":"CREDITS","granted":100,"used":28,"remaining":72,"resetsAt":"\(reset)"},
           {"feature":"machine_hours","units":"MINUTES","granted":30000,"used":15634,"remaining":14366,"resetsAt":"\(reset)"}]}
        """
    }
}
#endif
