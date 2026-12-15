import Foundation

struct CapyUsage: Hashable, Sendable {
    struct Balance: Hashable, Sendable {
        var remaining: Double?
        var granted: Double?
        var resetsAt: Date?
        var unlimited = false
    }

    /// A span's API value and tokens.
    struct Totals: Hashable, Sendable {
        var dollars: Double = 0
        var tokens = 0

        fileprivate mutating func add(_ other: Self) throws {
            guard tokens <= Int.max - other.tokens else { throw ProviderError.invalidResponse }
            tokens += other.tokens
            dollars += other.dollars
            guard dollars.isFinite else { throw ProviderError.invalidResponse }
        }
    }

    /// Capy counts usage in credits; 1,000 credits are one dollar.
    static let creditsPerDollar = 1_000.0

    var credits: Balance?
    var reviewCredits: Balance?
    var machineMinutes: Balance?
    var today = Totals()
    var yesterday = Totals()
    var last30Days = Totals()
}

/// Reads an organization's billing state and daily usage the way Capy's Usage page does.
struct CapyUsageClient: Sendable {
    static let apiBase = URL(string: "https://api.capy.ai/app/")!
    var http: any HTTPClient

    struct Organization: Equatable, Sendable {
        let id: String
        let name: String?
    }

    func organizations(token: String) async throws -> [Organization] {
        let body = try await get("organizations", token: token)
        let list = (body as? [[String: Any]])
            ?? ["items", "organizations", "data"].lazy.compactMap { (body as? [String: Any])?[$0] as? [[String: Any]] }.first
        guard let list else { throw ProviderError.invalidResponse }
        return list.compactMap { entry in
            guard let id = ProviderParse.text(entry["id"]) else { return nil }
            return Organization(id: id, name: ProviderParse.text(entry["name"]))
        }
    }

    func fetch(token: String, organization: String, now: Date) async throws -> CapyUsage {
        let org = "orgs/\(organization.urlFormEncoded)/billing"
        let billing = try await getData(org, token: token)
        var usage = CapyUsage()
        usage.apply(try CapyBillingState.decode(billing))

        let today = Calendar.utc.startOfDay(for: now)
        let yesterday = today.addingTimeInterval(-86_400)
        let last30 = today.addingTimeInterval(-29 * 86_400)
        for (start, totals) in try await series(last30..<now, path: org + "/usage/series", token: token) {
            if start >= today { try usage.today.add(totals) }
            if start >= yesterday && start < today { try usage.yesterday.add(totals) }
            try usage.last30Days.add(totals)
        }
        return usage
    }

    /// The last 30 UTC days by model: each model's API value (what Capy billed plus the estimate for usage it didn't
    /// bill) and tokens, and the day's tokens by kind. Machine time and Capy's token fee are not models.
    func modelDays(token: String, organization: String, now: Date) async throws -> [Date: UsageDay] {
        let last30 = Calendar.utc.startOfDay(for: now).addingTimeInterval(-29 * 86_400)
        let path = "orgs/\(organization.urlFormEncoded)/billing/usage/series"
        let (buckets, labels) = try await read(last30..<now, dimension: "entry", path: path, token: token)
        var days: [Date: UsageDay] = [:]
        for (start, bucket) in buckets {
            var parts = UsageTotals()
            var models: [String: UsageTotals] = [:]
            for slice in try Self.slices(bucket) where slice.key != "machines" && slice.key != "token_fee" {
                let name = labels[slice.key] ?? slice.key
                let tokens = try Self.tokenParts(slice.fields["tokens"])
                parts = parts.adding(tokens)
                let estimate = try Self.number(slice.fields["estCredits"]) ?? 0
                guard estimate.isFinite else { throw ProviderError.invalidResponse }
                let dollars = (slice.credits + estimate) / CapyUsage.creditsPerDollar
                let model = UsageTotals(values: [.spend: dollars, .tokens: tokens.values.values.reduce(0, +)])
                models[name] = (models[name] ?? UsageTotals()).adding(model)
            }
            days[Calendar.utc.startOfDay(for: start), default: UsageDay(totals: UsageTotals())].add(UsageDay(totals: parts, byModel: models))
        }
        return days
    }

    /// Reads the usage series by charge route in UTC days, the way Capy's Usage page does.
    private func series(_ window: Range<Date>, path: String, token: String) async throws -> [(Date, CapyUsage.Totals)] {
        try await read(window, dimension: "route", path: path, token: token).buckets.map { start, bucket in
            (start, try Self.totals(bucket))
        }
    }

    private func read(_ window: Range<Date>, dimension: String, path: String, token: String)
        async throws -> (buckets: [(Date, [String: Any])], labels: [String: String]) {
        let query = "timeZone=UTC&dimension=\(dimension)"
            + "&from=\(OpenUsageISO8601.string(from: window.lowerBound).urlFormEncoded)"
            + "&to=\(OpenUsageISO8601.string(from: window.upperBound).urlFormEncoded)"
        guard let body = try await get("\(path)?\(query)", token: token) as? [String: Any],
              let buckets = body["buckets"] as? [[String: Any]] else { throw ProviderError.invalidResponse }
        let keys = body["keys"] as? [[String: Any]] ?? []
        let labels = Dictionary(keys.compactMap { key in
            ProviderParse.text(key["key"]).flatMap { name in ProviderParse.text(key["label"]).map { (name, $0) } }
        }, uniquingKeysWith: { first, _ in first })
        return (try buckets.map { bucket in
            guard let start = ProviderParse.date(bucket["start"]) else { throw ProviderError.invalidResponse }
            return (start, bucket)
        }, labels)
    }

    private func get(_ path: String, token: String) async throws -> Any {
        let data = try await getData(path, token: token)
        guard let body = try? JSONSerialization.jsonObject(with: data) else { throw ProviderError.invalidResponse }
        return body
    }

    private func getData(_ path: String, token: String) async throws -> Data {
        let url = URL(string: path, relativeTo: Self.apiBase)!.absoluteURL
        let response = try await http.get(url, bearer: token, headers: ["Accept": "application/json"])
        if response.statusCode == 403 { throw ProviderError.unavailable("Capy didn’t allow this account to see the organization’s billing.") }
        try ProviderError.requireSuccess(response, kind: .capy)
        return response.body
    }

    /// The API value of all usage, like other providers' daily rows: what Capy billed (the paid route and its token
    /// fee) plus the estimated value of usage through connected subscriptions and the organization's own keys.
    /// Tokens count once per route, cache reads and writes included.
    private static func totals(_ bucket: [String: Any]) throws -> CapyUsage.Totals {
        var totals = CapyUsage.Totals()
        for slice in try slices(bucket) {
            var part = CapyUsage.Totals()
            if ["paid", "token_fee", "subscription", "byok"].contains(slice.key) {
                part.dollars = slice.credits / CapyUsage.creditsPerDollar
            }
            if slice.key != "token_fee" {
                guard let tokens = Int(exactly: try tokenParts(slice.fields["tokens"]).values.values.reduce(0, +)) else {
                    throw ProviderError.invalidResponse
                }
                part.tokens = tokens
            }
            try totals.add(part)
        }
        return totals
    }

    private static func slices(_ bucket: [String: Any]) throws -> [(key: String, credits: Double, fields: [String: Any])] {
        guard let slices = bucket["slices"] as? [[String: Any]] else { throw ProviderError.invalidResponse }
        return try slices.map { slice in
            guard let key = ProviderParse.text(slice["key"]), let credits = try number(slice["credits"]), credits.isFinite else {
                throw ProviderError.invalidResponse
            }
            return (key, credits, slice)
        }
    }

    /// Capy's input count includes cache reads and writes; the parts split it so they add up to the total.
    private static func tokenParts(_ raw: Any?) throws -> UsageTotals {
        let tokens = try fields(raw)
        let counts = try ["inputTokens", "outputTokens", "cacheReadTokens", "cacheWriteTokens"].map { key -> Double in
            let count = try number(tokens[key]) ?? 0
            guard count >= 0, count < 1e15, count == count.rounded() else { throw ProviderError.invalidResponse }
            return count
        }
        let (input, output, cacheRead, cacheWrite) = (counts[0], counts[1], counts[2], counts[3])
        return UsageTotals(values: [
            .inputTokens: max(0, input - cacheRead - cacheWrite), .cacheReadTokens: cacheRead,
            .cacheWriteTokens: cacheWrite, .outputTokens: output
        ])
    }

    private static func fields(_ raw: Any?) throws -> [String: Any] {
        guard let raw, !(raw is NSNull) else { return [:] }
        guard let fields = raw as? [String: Any] else { throw ProviderError.invalidResponse }
        return fields
    }

    private static func number(_ raw: Any?) throws -> Double? {
        guard let raw, !(raw is NSNull) else { return nil }
        guard let value = ProviderParse.number(raw) else { throw ProviderError.invalidResponse }
        return value
    }
}
