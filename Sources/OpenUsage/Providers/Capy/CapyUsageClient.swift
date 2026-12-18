import Foundation

/// The balances Capy's public usage API reports for an organization.
struct CapyUsage: Hashable, Sendable {
    struct Balance: Hashable, Sendable {
        var remaining: Double?
        var granted: Double?
        var resetsAt: Date?
        var unlimited = false
    }

    var organization: String?
    var credits: Balance?
    var reviewCredits: Balance?
    var machineMinutes: Balance?
}

/// Reads an organization's balances and daily usage through Capy's public API with a read-only key.
struct CapyUsageClient: Sendable {
    static let apiBase = URL(string: "https://api.capy.ai/api/v1/usage/")!
    var http: any HTTPClient
    var retryDelay: Duration = .seconds(1)

    private struct BalanceBody: Decodable {
        struct Organization: Decodable { var name: String? }
        struct Allowance: Decodable {
            var feature: String
            var unit: String?
            var granted: Double?
            var remaining: Double?
            var resetsAt: Date?
        }

        var organization: Organization?
        var grantedDollars: Double?
        var remainingDollars: Double?
        var resetsAt: Date?
        var unlimited: Bool
        var included: [Allowance]?
    }

    private struct SeriesPage: Decodable {
        struct Item: Decodable {
            struct Dimensions: Decodable {
                var itemType: String?
                var itemId: String?
                var model: String?
                var label: String?
            }
            struct Reference: Decodable {
                var connectedSubscription: Double
                var byok: Double
            }
            struct Tokens: Decodable {
                var inputTokens: Double
                var outputTokens: Double
                var cacheReadTokens: Double
                var cacheWriteTokens: Double
            }

            var start: Date
            var dimensions: Dimensions
            var billedDollars: Double
            var referenceDollars: Reference
            var tokens: Tokens
        }

        var items: [Item]
        var cursor: String?
    }

    /// The balance answer, kept whole so the account can be named after its organization.
    func balanceBody(key: String) async throws -> Data {
        try await get(Self.apiBase.appending(path: "balance"), key: key)
    }

    static func usage(fromBalance data: Data) throws -> CapyUsage {
        let body = try decode(BalanceBody.self, from: data)
        var usage = CapyUsage(organization: body.organization?.name.flatMap { $0.isEmpty ? nil : $0 })
        usage.credits = .init(remaining: body.remainingDollars, granted: body.grantedDollars, resetsAt: body.resetsAt, unlimited: body.unlimited)
        let features = body.included?.map(\.feature) ?? []
        guard Set(features).count == features.count else { throw ProviderError.invalidResponse }
        for allowance in body.included ?? [] {
            let balance = CapyUsage.Balance(remaining: allowance.remaining, granted: allowance.granted, resetsAt: allowance.resetsAt)
            switch (allowance.feature, allowance.unit?.lowercased()) {
            case ("review_credits", "credits"): usage.reviewCredits = balance
            case ("machine_minutes", "minutes"): usage.machineMinutes = balance
            default: continue
            }
        }
        return usage
    }

    /// The last 30 UTC days, every day read even when Capy omits it for having no usage. Each day holds its API
    /// value (what Capy billed plus the estimated value of usage through connected subscriptions and the
    /// organization's own keys), its tokens by kind, and the same by model for model usage.
    func days(key: String, now: Date) async throws -> [Date: UsageDay] {
        let today = Calendar.utc.startOfDay(for: now)
        var days: [Date: UsageDay] = [:]
        for offset in 0..<30 {
            days[today.addingTimeInterval(Double(-offset) * 86_400)] = UsageDay(totals: .zero([.spend, .tokens]), byModel: [:])
        }
        var components = URLComponents(url: Self.apiBase.appending(path: "series"), resolvingAgainstBaseURL: false)!
        let query = [
            URLQueryItem(name: "from", value: OpenUsageISO8601.string(from: today.addingTimeInterval(-29 * 86_400))),
            URLQueryItem(name: "to", value: OpenUsageISO8601.string(from: now)),
            URLQueryItem(name: "granularity", value: "day"),
            URLQueryItem(name: "groupBy", value: "item"),
            URLQueryItem(name: "limit", value: "1000")
        ]
        var cursors: Set<String> = []
        var cursor: String?
        repeat {
            components.queryItems = query + (cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [])
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            let page = try Self.decode(SeriesPage.self, from: try await get(components.url!, key: key))
            for item in page.items {
                let day = Calendar.utc.startOfDay(for: item.start)
                guard days[day] != nil else { continue }
                days[day]?.add(try Self.day(item))
            }
            cursor = page.cursor
            if let cursor, !cursors.insert(cursor).inserted { throw ProviderError.invalidResponse }
        } while cursor != nil
        return days
    }

    /// Capy's input count includes cache reads and writes; the parts split it so they add up to the total.
    private static func day(_ item: SeriesPage.Item) throws -> UsageDay {
        let tokens = item.tokens
        let counts = [tokens.inputTokens, tokens.outputTokens, tokens.cacheReadTokens, tokens.cacheWriteTokens]
        let dollars = item.billedDollars + item.referenceDollars.connectedSubscription + item.referenceDollars.byok
        guard counts.allSatisfy({ $0 >= 0 && $0.isFinite }), dollars.isFinite else { throw ProviderError.invalidResponse }
        let parts = UsageTotals(values: [
            .inputTokens: max(0, tokens.inputTokens - tokens.cacheReadTokens - tokens.cacheWriteTokens),
            .cacheReadTokens: tokens.cacheReadTokens, .cacheWriteTokens: tokens.cacheWriteTokens,
            .outputTokens: tokens.outputTokens
        ])
        let total = UsageTotals(values: [.spend: dollars, .tokens: parts.values.values.reduce(0, +)])
        var day = UsageDay(totals: total.adding(parts), byModel: [:])
        let dimensions = item.dimensions
        if dimensions.itemType == "llm", let name = dimensions.label ?? dimensions.model ?? dimensions.itemId {
            day.byModel = [name: total]
        }
        return day
    }

    /// Capy's usage analytics answer 503 now and then while they sync, so a read tries twice more before failing.
    private func get(_ url: URL, key: String) async throws -> Data {
        var response = try await http.get(url, bearer: key, headers: ["Accept": "application/json"])
        for _ in 0..<2 where response.statusCode == 503 {
            try await Task.sleep(for: retryDelay)
            response = try await http.get(url, bearer: key, headers: ["Accept": "application/json"])
        }
        if response.statusCode == 403 {
            throw ProviderError.unavailable("Capy didn’t allow this key to read the organization’s usage. Use a key with access to the whole organization.")
        }
        try ProviderError.requireSuccess(response, kind: .capy)
        return response.body
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = OpenUsageISO8601.date(from: text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not an ISO 8601 date"))
            }
            return date
        }
        do {
            return try decoder.decode(type, from: data)
        } catch is DecodingError {
            throw ProviderError.invalidResponse
        }
    }
}
