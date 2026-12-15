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
        let start = usage.period.map { min($0.start, now) }
        let from = min(last30, start ?? last30)
        var windows = [from..<now]
        if let start, start > from, start != Calendar.utc.startOfDay(for: start) {
            windows = [from..<start, start..<now]
        }
        for window in windows {
            let buckets = try await series(window, path: org + "/usage/series", token: token)
            for (bucket, totals) in buckets {
                if bucket >= today { try usage.today.add(totals) }
                if bucket >= yesterday && bucket < today { try usage.yesterday.add(totals) }
                if bucket >= last30 { try usage.last30Days.add(totals) }
                if let period = usage.period, bucket >= period.start, bucket < period.end { try usage.period?.totals?.add(totals) }
            }
        }
        return usage
    }

    private func series(_ window: Range<Date>, path: String, token: String) async throws -> [Date: CapyUsage.Totals] {
        let query = "from=\(OpenUsageISO8601.string(from: window.lowerBound).urlFormEncoded)"
            + "&to=\(OpenUsageISO8601.string(from: window.upperBound).urlFormEncoded)&granularity=day&limit=1000"
        var cursors: Set<String> = []
        var buckets: [Date: CapyUsage.Totals] = [:]
        var next = "\(path)?\(query)"
        while true {
            guard let page = try await get(next, token: token) as? [String: Any],
                  let items = page["items"] as? [[String: Any]] else { throw ProviderError.invalidResponse }
            for item in items {
                guard let start = ProviderParse.date(item["start"]), window.lowerBound <= start, start < window.upperBound else {
                    throw ProviderError.invalidResponse
                }
                var totals = buckets[start] ?? .init()
                try totals.add(Self.totals(item))
                buckets[start] = totals
            }
            guard let cursor = ProviderParse.text(page["cursor"]) else { return buckets }
            guard cursors.insert(cursor).inserted else { throw ProviderError.invalidResponse }
            next = "\(path)?\(query)&cursor=\(cursor.urlFormEncoded)"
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

    private static func totals(_ item: [String: Any]) throws -> CapyUsage.Totals {
        let tokens = try fields(item["tokens"])
        let reference = try fields(item["referenceDollars"])
        guard let input = Int(exactly: try number(tokens["inputTokens"]) ?? 0),
              let output = Int(exactly: try number(tokens["outputTokens"]) ?? 0),
              input >= 0, output >= 0, input <= Int.max - output else { throw ProviderError.invalidResponse }
        return try .init(
            billedDollars: number(item["billedDollars"]) ?? 0,
            tokens: input + output,
            connectedSubscription: number(reference["connectedSubscription"]),
            byok: number(reference["byok"])
        )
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
