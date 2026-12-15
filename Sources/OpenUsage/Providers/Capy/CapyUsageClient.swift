import Foundation

struct CapyUsage: Codable, Hashable, Sendable {
    struct Balance: Codable, Hashable, Sendable {
        var remaining: Double?
        var granted: Double?
        var resetsAt: Date?
        var unlimited = false
    }

    struct Totals: Codable, Hashable, Sendable {
        var billedDollars: Double = 0
        var tokens = 0
        var connectedSubscription: Double?
        var byok: Double?

        fileprivate mutating func add(_ other: Self) throws {
            guard tokens <= Int.max - other.tokens else { throw ProviderError.invalidResponse }
            tokens += other.tokens
            billedDollars += other.billedDollars
            if let value = other.connectedSubscription { connectedSubscription = (connectedSubscription ?? 0) + value }
            if let value = other.byok { byok = (byok ?? 0) + value }
            guard billedDollars.isFinite, (connectedSubscription ?? 0).isFinite, (byok ?? 0).isFinite else {
                throw ProviderError.invalidResponse
            }
        }
    }

    struct Period: Codable, Hashable, Sendable {
        var start: Date
        var end: Date
        /// Nil when the period's usage was not read.
        var totals: Totals?
    }

    /// Capy counts usage in credits; 1,000 credits are one dollar.
    static let creditsPerDollar = 1_000.0

    var credits: Balance?
    var reviewCredits: Balance?
    var machineMinutes: Balance?
    var today = Totals()
    var yesterday = Totals()
    var last30Days = Totals()
    var period: Period?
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
        usage.period?.totals = .init()

        let today = Calendar.utc.startOfDay(for: now)
        let yesterday = today.addingTimeInterval(-86_400)
        let last30 = today.addingTimeInterval(-29 * 86_400)
        for (start, totals) in try await series(last30..<now, path: org + "/usage/series", token: token) {
            if start >= today { try usage.today.add(totals) }
            if start >= yesterday && start < today { try usage.yesterday.add(totals) }
            try usage.last30Days.add(totals)
        }
        if let period = usage.period, period.start < now {
            for (_, totals) in try await series(period.start..<min(period.end, now), path: org + "/usage/series", token: token) {
                try usage.period?.totals?.add(totals)
            }
        }
        return usage
    }

    /// Reads the usage series by charge route in UTC days, the way Capy's Usage page does.
    private func series(_ window: Range<Date>, path: String, token: String) async throws -> [(Date, CapyUsage.Totals)] {
        let query = "timeZone=UTC&dimension=route"
            + "&from=\(OpenUsageISO8601.string(from: window.lowerBound).urlFormEncoded)"
            + "&to=\(OpenUsageISO8601.string(from: window.upperBound).urlFormEncoded)"
        guard let body = try await get("\(path)?\(query)", token: token) as? [String: Any],
              let buckets = body["buckets"] as? [[String: Any]] else { throw ProviderError.invalidResponse }
        return try buckets.map { bucket in
            guard let start = ProviderParse.date(bucket["start"]) else { throw ProviderError.invalidResponse }
            return (start, try Self.totals(bucket))
        }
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

    /// Capy bills the paid route and its token fee; usage through connected subscriptions and the organization's own
    /// keys carries only an estimated API value. Tokens count once per route, cache reads and writes included.
    private static func totals(_ bucket: [String: Any]) throws -> CapyUsage.Totals {
        guard let slices = bucket["slices"] as? [[String: Any]] else { throw ProviderError.invalidResponse }
        var totals = CapyUsage.Totals()
        for slice in slices {
            guard let key = ProviderParse.text(slice["key"]), let credits = try number(slice["credits"]) else {
                throw ProviderError.invalidResponse
            }
            let dollars = credits / CapyUsage.creditsPerDollar
            var part = CapyUsage.Totals()
            switch key {
            case "paid", "token_fee": part.billedDollars = dollars
            case "subscription": part.connectedSubscription = dollars
            case "byok": part.byok = dollars
            default: break
            }
            if key != "token_fee" { part.tokens = try tokenCount(slice["tokens"]) }
            try totals.add(part)
        }
        return totals
    }

    private static func tokenCount(_ raw: Any?) throws -> Int {
        let tokens = try fields(raw)
        let counts = try ["inputTokens", "outputTokens", "cacheReadTokens", "cacheWriteTokens"].map { key -> Int in
            guard let count = Int(exactly: try number(tokens[key]) ?? 0), count >= 0 else { throw ProviderError.invalidResponse }
            return count
        }
        let (cached, overflow) = counts[2].addingReportingOverflow(counts[3])
        let (total, overflow2) = max(counts[0], cached).addingReportingOverflow(counts[1])
        guard !overflow, !overflow2 else { throw ProviderError.invalidResponse }
        return total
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
