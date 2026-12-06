import Foundation

enum ResetClaimOutcome: Equatable, Sendable {
    case success
    case nothingToReset
    case noCredit
    case unconfirmed
    case unavailableNow(until: Date?)
    /// Claude refused this reset because another one has to be used first (`not_next_grant`).
    case notNextReset(next: ResetKind?)
    case failed(ResetClaimFailure)
}

extension ResetClaimOutcome {
    /// A provider's answer to a claim. An auth failure is the expired sign-in; any other answer that isn't
    /// a successful JSON object `outcome` recognizes is a refusal.
    static func reading(_ response: HTTPResponse, _ outcome: ([String: Any]) -> ResetClaimOutcome?) -> ResetClaimOutcome {
        if ProviderError.isAuthFailure(response) { return .failed(.signInExpired) }
        guard (200..<300).contains(response.statusCode), let body = ProviderParse.jsonObject(response.body) else {
            return .failed(.refused)
        }
        return outcome(body) ?? .failed(.refused)
    }

    func message(now: Date = Date()) -> String {
        switch self {
        case .success:
            String(localized: "Reset claimed. Enjoy!")
        case .nothingToReset:
            String(localized: "Your usage doesn't need a reset yet")
        case .noCredit:
            String(localized: "That reset is no longer available")
        case .unconfirmed:
            String(localized: "Your reset may still be going through. Check again in a minute.")
        case .unavailableNow(let until):
            switch until.flatMap({ Formatters.whenLabel(at: $0, mode: .relative, now: now) }) {
            case nil: String(localized: "Resets can't be used right now.")
            case Formatters.imminent: String(localized: "Resets can't be used right now. Try again soon.")
            case let when?: String(localized: "Resets can't be used right now. Try again in \(when).")
            }
        case .notNextReset(let next):
            next.map { String(localized: "Claude wants your \($0.title) used first. Nothing was used.") }
                ?? String(localized: "Claude wants another reset used first. Nothing was used.")
        case .failed(.signInExpired):
            String(localized: "Your sign-in expired. Sign in again from the account's page.")
        case .failed(.notPermitted):
            String(localized: "This sign-in can't use resets. Remove the account and add it again.")
        case .failed(.connection):
            String(localized: "Couldn't connect. Check your internet connection and try again.")
        case .failed(.refused):
            String(localized: "Couldn't reset usage. Please try again.")
        }
    }
}

enum ResetClaimFailure: Equatable, Sendable {
    case signInExpired
    case notPermitted
    case connection
    case refused

    init(_ error: Error) {
        switch error {
        case ProviderError.signInExpired:
            self = .signInExpired
        case is URLError, ProviderError.connectionFailed, ProviderError.unreachable:
            self = .connection
        default:
            self = .refused
        }
    }
}

/// What a reset refills, read from the provider's own fields. Ties at one expiry list in this order.
enum ResetKind: Int, Sendable {
    case session, weekly, fable, full

    var title: String {
        switch self {
        case .session: String(localized: "Session Reset")
        case .weekly: String(localized: "Weekly Reset")
        case .fable: String(localized: "Fable Reset")
        case .full: String(localized: "Full Reset")
        }
    }
}

/// The record a claim spends: Claude's grant, ChatGPT's credit with that expiry, or Z.ai's exact record.
enum ResetClaimRef: Hashable, Sendable {
    case claudeGrant(String)
    case codexCredit(Date)
    case zai(ZAIReset)

    /// Orders two resets that share an expiry and a kind, so the list keeps its order across refreshes.
    fileprivate var tieBreaker: (record: Int, grant: String) {
        switch self {
        case .claudeGrant(let id): (0, id)
        case .codexCredit: (0, "")
        case .zai(let reset): (reset.recordID, "")
        }
    }
}

extension MetricLine {
    static let resetsLabel = "Rate Limit Resets"

    /// The Limit Resets row: how many resets the account holds, and when each one that has an expiry ends.
    static func resets(count: Int, expiriesAt: [Date]) -> MetricLine {
        .values(label: resetsLabel, values: [MetricValue(number: Double(count), kind: .count, label: "available")], expiriesAt: expiriesAt)
    }
}

/// One reset on the Limit Resets timeline: one row each, for every provider.
struct ResetItem: Hashable, Sendable {
    let kind: ResetKind
    let expiresAt: Date
    let claim: ResetClaimRef
    /// Whether the row offers Use.
    var usable = true
    /// The confirmation's sentence; nil keeps the general wording.
    var confirmDetail: String?

    static func timelineOrder(_ lhs: ResetItem, _ rhs: ResetItem) -> Bool {
        let (left, right) = (lhs.claim.tieBreaker, rhs.claim.tieBreaker)
        return (lhs.expiresAt, lhs.kind.rawValue, left.record, left.grant) < (rhs.expiresAt, rhs.kind.rawValue, right.record, right.grant)
    }
}

@MainActor
struct ResetClaimService {
    let accountID: String
    /// Every reset the account holds, one row each; empty until the provider's list is read.
    let items: [ResetItem]
    let claimReset: @MainActor (_ claim: ResetClaimRef, _ requestID: String) async -> ResetClaimOutcome
    let refreshAccount: @MainActor () async -> WidgetDataStore.RefreshOutcome

    /// Spends exactly the reset on the chosen row. The claim's result shows first; the refresh that drops
    /// the spent row starts at once behind it.
    func claim(_ item: ResetItem, requestID: String) async -> ResetClaimOutcome {
        let outcome = await claimReset(item.claim, requestID)
        if case .failed = outcome { return outcome }
        Task { await refreshAfterClaim() }
        return outcome
    }

    private func refreshAfterClaim() async {
        let outcome = await refreshAccount()
        guard outcome != .refreshed, outcome != .cacheHit else { return }
        AppLog.warn(.refresh, "\(accountID) post-claim refresh \(outcome); meters may lag until the next pass")
    }
}
