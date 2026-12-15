import Foundation

/// Capy's billing state: the organization's credit balance, its billing period, and the allowances included
/// with its plan.
struct CapyBillingState: Decodable, Sendable {
    struct Balance: Decodable, Sendable {
        var grantedCredits: Double?
        var usedCredits: Double?
        var remainingCredits: Double?
        var unlimited: Bool?
        var sources: [Source]?
    }

    struct Source: Decodable, Sendable {
        var resetsAt: Date?
    }

    struct Period: Decodable, Sendable {
        var start: Date
        var end: Date
    }

    struct Allowance: Decodable, Sendable {
        var feature: String
        var granted: Double?
        var used: Double?
        var remaining: Double?
        var resetsAt: Date?
        var unlimited: Bool?
    }

    var balance: Balance?
    var period: Period?
    var included: [Allowance]?

    static func decode(_ data: Data) throws -> CapyBillingState {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = OpenUsageISO8601.date(from: text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not an ISO 8601 date"))
            }
            return date
        }
        do {
            let state = try decoder.decode(CapyBillingState.self, from: data)
            let features = state.included?.map(\.feature) ?? []
            guard Set(features).count == features.count, state.period.map({ $0.start < $0.end }) ?? true else {
                throw ProviderError.invalidResponse
            }
            return state
        } catch is DecodingError {
            throw ProviderError.invalidResponse
        }
    }
}

extension CapyUsage {
    /// Takes the balances and billing period the billing state reports, each with its own reset. A field the state
    /// leaves out stays unreported. Credits read as dollars, and machine hours as the minutes Capy shows.
    mutating func apply(_ billing: CapyBillingState) {
        if let balance = billing.balance {
            credits = Balance(
                remaining: balance.remainingCredits.map { $0 / CapyUsage.creditsPerDollar } ?? credits?.remaining,
                granted: balance.grantedCredits.map { $0 / CapyUsage.creditsPerDollar },
                resetsAt: balance.sources?.compactMap(\.resetsAt).min(),
                unlimited: balance.unlimited ?? credits?.unlimited ?? false
            )
        }
        if let state = billing.period, period?.start != state.start || period?.end != state.end {
            period = Period(start: state.start, end: state.end, totals: nil)
        }
        for allowance in billing.included ?? [] {
            let scale = allowance.feature == "machine_hours" ? 60.0 : 1
            let balance = Balance(
                remaining: allowance.remaining.map { $0 * scale }, granted: allowance.granted.map { $0 * scale },
                resetsAt: allowance.resetsAt, unlimited: allowance.unlimited ?? false
            )
            switch allowance.feature {
            case "review_credits": reviewCredits = balance
            case "machine_hours": machineMinutes = balance
            default: continue
            }
        }
    }
}
