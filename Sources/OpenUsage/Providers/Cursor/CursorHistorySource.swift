import Foundation

/// Reads Cursor's usage events a local day at a time: at most 4 days at once, for at most 20 seconds.
struct CursorHistorySource: UsageHistorySource {
    var client: CursorUsageClient
    var accountID: String
    var calendar: Calendar = .current
    var budget: TimeInterval = 20
    var pageSize = 1000

    private static let maxConcurrentDays = 4

    private enum DayResult: Sendable {
        case read(Date, UsageDay)
        case failed(String)
        case rateLimited(TimeInterval?)
        case deadline
    }

    func read(_ days: [Date], asOf: Date) async -> (days: [Date: UsageDay], rateLimitedFor: TimeInterval?) {
        var due = days[...]
        var read: [Date: UsageDay] = [:]
        var failures: [String] = []
        var deadlineHit = false
        var rateLimitedFor: TimeInterval?

        await withTaskGroup(of: DayResult.self) { group in
            defer { group.cancelAll() }
            var reading = 0
            func readNext() {
                guard let start = due.popFirst() else { return }
                reading += 1
                group.addTask { await readDay(start, asOf: asOf) }
            }
            for _ in 0..<Self.maxConcurrentDays { readNext() }
            group.addTask { [budget] in
                try? await Task.sleep(for: .seconds(budget))
                return .deadline
            }
            while reading > 0, let result = await group.next() {
                switch result {
                case .read(let start, let day):
                    read[start] = day
                case .failed(let reason):
                    failures.append(reason)
                case .rateLimited(let retryAfter):
                    rateLimitedFor = retryAfter ?? RefreshSetting.secondaryReadInterval
                    return
                case .deadline:
                    deadlineHit = true
                    return
                }
                reading -= 1
                readNext()
            }
        }

        guard !Task.isCancelled else { return (read, rateLimitedFor) }
        if let first = failures.first {
            AppLog.warn(LogTag.plugin("cursor"), "\(accountID) usage history: \(failures.count) of \(days.count) days failed (\(first))")
        }
        if deadlineHit {
            AppLog.warn(LogTag.plugin("cursor"), "\(accountID) usage history: ran out of time with \(days.count - read.count) of \(days.count) days missing")
        }
        if let rateLimitedFor {
            AppLog.warn(LogTag.plugin("cursor"), "\(accountID) usage history: rate limited; next read in \(Int(rateLimitedFor))s")
        }
        return (read, rateLimitedFor)
    }

    private func readDay(_ start: Date, asOf: Date) async -> DayResult {
        guard let next = calendar.dateInterval(of: .day, for: start)?.end else { return .failed("invalid day") }
        let end = Date(timeIntervalSince1970: Double(Int(min(next, asOf).timeIntervalSince1970 * 1000) - 1) / 1000)
        var events = CursorUsageEvents()
        var count = 0
        var expectedTotal: Int?
        for page in 1... {
            let response: HTTPResponse
            do {
                guard let sent = try await client.usageEventsPage(start: start, end: end, page: page, pageSize: pageSize)
                else { return .failed("request could not be prepared from the current session") }
                response = sent
            } catch {
                return .failed("request failed")
            }
            if response.statusCode == 429 { return .rateLimited(response.retryAfter(now: asOf)) }
            guard (200..<300).contains(response.statusCode) else { return .failed("HTTP \(response.statusCode)") }
            guard let added = events.add(page: response.body, of: start, calendar: calendar) else { return .failed("invalid response") }
            guard expectedTotal ?? added.total == added.total else { return .failed("incomplete pages") }
            expectedTotal = added.total
            count += added.events
            if count == added.total { return .read(start, events.day) }
            guard count < added.total, added.events > 0 else { return .failed("incomplete pages") }
        }
        return .failed("incomplete pages")
    }
}
