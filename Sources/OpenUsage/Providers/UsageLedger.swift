import Foundation

protocol UsageHistorySource: Sendable {
    /// The calendar whose days the provider reports.
    var calendar: Calendar { get }
    /// Whether today and yesterday stay read for an hour; otherwise every refresh rereads them.
    var rereadsHourly: Bool { get }
    /// The days read in full, keyed by day start. A day that could not be read is left out.
    /// Today's read ends at `asOf`. `rateLimitedFor` is how long to wait when the provider rate-limited the read.
    func read(_ days: [Date], asOf: Date) async -> (days: [Date: UsageDay], rateLimitedFor: TimeInterval?)
}

extension UsageHistorySource {
    var rereadsHourly: Bool { false }

    /// Reads `days` from one request's report: `day` gives each its figures, a quiet day included. A request
    /// that fails, is refused, or has a body `parse` rejects is logged under `label` and reads no day. With
    /// `rateLimitedAsOf`, a 429 also says how long to wait: its Retry-After, or an hour.
    func readDays<Report>(
        _ days: [Date],
        label: String,
        tag: String,
        rateLimitedAsOf: Date? = nil,
        request: () async throws -> HTTPResponse,
        parse: (Data) -> Report?,
        day: (Report, Date) -> UsageDay
    ) async -> (days: [Date: UsageDay], rateLimitedFor: TimeInterval?) {
        let response: HTTPResponse
        do {
            response = try await request()
        } catch {
            AppLog.warn(tag, "\(label): request failed: \(error.logDescription)")
            return ([:], nil)
        }
        if let asOf = rateLimitedAsOf, response.statusCode == 429 {
            let wait = response.retryAfter(now: asOf) ?? RefreshSetting.secondaryReadInterval
            AppLog.warn(tag, "\(label): rate limited; next read in \(Int(wait))s")
            return ([:], wait)
        }
        guard response.isSuccess else {
            AppLog.warn(tag, "\(label): HTTP \(response.statusCode)")
            return ([:], nil)
        }
        guard let report = parse(response.body) else {
            AppLog.warn(tag, "\(label): invalid response")
            return ([:], nil)
        }
        return (Dictionary(uniqueKeysWithValues: days.map { ($0, day(report, $0)) }), nil)
    }
}

/// An account's read days, in memory only. Its source is its only writer.
@MainActor
final class UsageLedger {
    private(set) var days: [Date: UsageDay] = [:]
    /// Nothing is read before this once the provider rate-limited a read.
    private var resumeAt: Date?
    /// Today at the last record, whose read ended before the day did.
    private var partialDay: Date?
    /// When the last read was sent, and the day that was today then.
    private var lastRead: (at: Date, today: Date)?

    /// `span` runs back from today. Today and yesterday are read on every refresh, an older day until one
    /// read of it after its end succeeds.
    func due(_ span: [Date]) -> [Date] {
        Array(span.prefix(2)) + span.dropFirst(2).filter { days[$0] == nil || $0 == partialDay }
    }

    /// Days outside `span` are dropped, and a due day that did not come back is unread, so a failed re-read
    /// removes the day instead of showing an old value.
    func record(_ read: [Date: UsageDay], due: [Date], span: [Date]) {
        let kept = Set(span).subtracting(due)
        days = days.filter { kept.contains($0.key) }.merging(read) { _, new in new }
        partialDay = span.first
    }

    func isHeld(at now: Date) -> Bool { resumeAt.map { now < $0 } ?? false }

    func hold(for wait: TimeInterval, from now: Date) { resumeAt = now.addingTimeInterval(wait) }

    /// Whether nothing is due for a source that rereads hourly: the last read was sent on this same day,
    /// less than an hour ago. A new day is read at once.
    func isResting(_ span: [Date], at now: Date) -> Bool {
        guard let lastRead, lastRead.today == span.first else { return false }
        return now < lastRead.at.addingTimeInterval(RefreshSetting.secondaryReadInterval)
    }

    func noteRead(at now: Date, today: Date) { lastRead = (now, today) }

    /// A forced refresh reads today and yesterday again at once.
    func forgetLastRead() { lastRead = nil }
}

extension AccountProviderRuntime {
    /// Reads the due days and returns every read day. Never throws, so history cannot fail the card.
    func refreshHistory(using source: some UsageHistorySource, ledger: UsageLedger? = nil) async -> UsageHistory? {
        let ledger = ledger ?? usageLedger
        guard let dayCount = HistoryRow.dayCount(for: widgetDescriptors) else { return nil }
        let calendar = source.calendar
        let asOf = now()
        let span = UsageHistory.dayStarts(0..<dayCount, now: asOf, calendar: calendar)
        if source.rereadsHourly, ledger.isResting(span, at: asOf) {
            return UsageHistory(calendar: calendar, asOf: asOf, days: ledger.days)
        }
        let due = ledger.due(span)
        if ledger.isHeld(at: asOf) {
            ledger.record([:], due: due, span: span)
        } else {
            ledger.noteRead(at: asOf, today: span[0])
            let read = await source.read(due, asOf: asOf)
            ledger.record(read.days, due: due, span: span)
            if let wait = read.rateLimitedFor { ledger.hold(for: wait, from: now()) }
        }
        return UsageHistory(calendar: calendar, asOf: asOf, days: ledger.days)
    }
}

extension Calendar {
    /// Days that start at midnight UTC and weeks that start on Monday, as OpenRouter counts its weekly limits.
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
}
