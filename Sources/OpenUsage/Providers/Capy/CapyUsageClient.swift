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
        /// Nil when the period came from somewhere the usage series was not read for.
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

struct CapyUsageClient: Sendable {
    var http: any HTTPClient

    func fetch(token: String, now: Date) async throws -> CapyUsage {
        let balance = try await get("balance", token: token)
        guard let unlimited = balance["unlimited"] as? Bool else { throw ProviderError.invalidResponse }
        var usage = CapyUsage()
        let remaining = try Self.number(balance["remainingDollars"])
        if unlimited || remaining != nil {
            usage.credits = .init(remaining: remaining, unlimited: unlimited)
        }
        if !(balance["periodStart"] is NSNull && balance["periodEnd"] is NSNull) {
            guard let start = ProviderParse.date(balance["periodStart"]), let end = ProviderParse.date(balance["periodEnd"]),
                  start <= now, now < end else { throw ProviderError.invalidResponse }
            usage.period = .init(start: start, end: end, totals: .init())
        }

        let today = Calendar.utc.startOfDay(for: now)
        let yesterday = today.addingTimeInterval(-86_400)
        let last30 = today.addingTimeInterval(-29 * 86_400)
        let from = min(last30, usage.period?.start ?? last30)
        var windows = [from..<now]
        if let start = usage.period?.start, start > from, start < now, start != Calendar.utc.startOfDay(for: start) {
            windows = [from..<start, start..<now]
        }
        for window in windows {
            let buckets = try await series(window, token: token)
            for (start, totals) in buckets.sorted(by: { $0.key < $1.key }) {
                if start >= today { try usage.today.add(totals) }
                if start >= yesterday && start < today { try usage.yesterday.add(totals) }
                if start >= last30 { try usage.last30Days.add(totals) }
                if let period = usage.period, start >= period.start { try usage.period?.totals?.add(totals) }
            }
        }
        return usage
    }

    private func series(_ window: Range<Date>, token: String) async throws -> [Date: CapyUsage.Totals] {
        let from = OpenUsageISO8601.string(from: window.lowerBound)
        let to = OpenUsageISO8601.string(from: window.upperBound)
        let path = "series?from=\(from)&to=\(to)&granularity=day&limit=1000"
        var next = path
        var cursors: Set<String> = []
        var buckets: [Date: CapyUsage.Totals] = [:]
        while true {
            let page = try await get(next, token: token)
            guard page["granularity"] as? String == "day", (page["groupBy"] as? [String])?.isEmpty == true,
                  ProviderParse.date(page["from"]) == OpenUsageISO8601.date(from: from),
                  ProviderParse.date(page["to"]) == OpenUsageISO8601.date(from: to),
                  let items = page["items"] as? [[String: Any]] else { throw ProviderError.invalidResponse }
            for item in items {
                guard let start = ProviderParse.date(item["start"]), window.contains(start) else {
                    throw ProviderError.invalidResponse
                }
                buckets[start] = try Self.totals(item)
            }
            if page["cursor"] is NSNull { return buckets }
            guard let cursor = page["cursor"] as? String, !cursor.isEmpty, cursors.insert(cursor).inserted else {
                throw ProviderError.invalidResponse
            }
            next = "\(path)&cursor=\(cursor.urlFormEncoded)"
        }
    }

    private func get(_ path: String, token: String) async throws -> [String: Any] {
        let url = URL(string: "https://api.capy.ai/api/v1/usage/\(path)")!
        let response = try await http.get(url, bearer: token, headers: ["Accept": "application/json"])
        if response.statusCode == 403 { throw ProviderError.requestFailed(403) }
        let object = try ProviderError.requireSuccessJSON(response, kind: .capy)
        guard object["currency"] as? String == "USD" else { throw ProviderError.invalidResponse }
        return object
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
