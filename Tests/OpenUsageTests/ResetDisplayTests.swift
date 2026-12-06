import XCTest
@testable import OpenUsage

final class ResetDisplayTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testWhenLabelCountsDownAndCollapsesImminentDeadlines() {
        XCTAssertEqual(Formatters.whenLabel(at: now.addingTimeInterval(2 * 3600 + 360), now: now), "2h 6m")
        XCTAssertEqual(Formatters.whenLabel(at: now.addingTimeInterval(60), now: now), "soon")
    }

    func testMissingResetDateSignalKeepsCountdownForSubOnePercentSession() {
        // Claude reports utilization in whole percents, so an in-flight session under 1% reads
        // used == 0 — but its reset date exists precisely because the window started. The row must show
        // the normal countdown, never "not started".
        var data = WidgetData(title: "Session", kind: .percent, used: 0, limit: 100)
        data.sessionStartSignal = .missingResetDate
        data.periodDurationMs = 5 * 3600 * 1000
        data.resetsAt = now.addingTimeInterval(2 * 3600)

        XCTAssertFalse(data.isFreshSessionWindow(now: now))
        XCTAssertEqual(data.compactResetText(now: now), "2h")

        data.resetsAt = nil
        XCTAssertTrue(data.isFreshSessionWindow(now: now))
        XCTAssertNil(data.compactResetText(now: now))
    }

    func testNonSessionWindowNeverReadsNotStarted() {
        let period: TimeInterval = 7 * 24 * 3600
        var data = WidgetData(title: "Weekly", kind: .percent, used: 0, limit: 100)
        data.periodDurationMs = Int(period * 1000)
        data.resetsAt = now.addingTimeInterval(period / 2)

        XCTAssertFalse(data.isFreshSessionWindow(now: now))
        XCTAssertEqual(data.compactResetText(now: now), "3d 12h")
    }

    func testALimitResettingMonthsOutCountsDownInMonthsAndDays() {
        var data = WidgetData(title: "Monthly", kind: .percent, used: 10, limit: 100)
        data.resetsAt = Calendar.current.date(byAdding: DateComponents(month: 3, day: 17), to: now)

        XCTAssertEqual(data.compactResetText(now: now), "3mo 17d")
    }

    func testACapWithoutAResetDateHasNoResetUnderEitherClockSetting() {
        var data = WidgetData(title: "Credits", kind: .dollars, used: 12, limit: 20)
        for mode in [ResetDisplayMode.relative, .absolute] {
            data.resetDisplayMode = mode
            XCTAssertNil(data.compactResetText(now: now))
        }
    }

    @MainActor
    func testResetsRowIsWiredOnlyOnClaudeCodexAndZAIAccounts() {
        let runtimes = ProviderKind.allCases.map {
            AccountProviderRuntime(account: Account(kind: $0, label: "Work"), vault: InMemoryCredentialVault())
        }
        let resetsRows = runtimes.flatMap { runtime in
            runtime.widgetDescriptors.filter { $0.sample.showsResetExpiries }
        }

        XCTAssertEqual(resetsRows.map(\.id), runtimes.filter { [.claude, .codex, .zai].contains($0.account.kind) }
            .map { "\($0.account.cardID).rateLimitResets" })
        XCTAssertTrue(resetsRows.allSatisfy { $0.metricLabel == "Rate Limit Resets" })
    }

    func testResetsPopoverEntriesAreSoonestFirstAndNumbered() {
        let entries = RateLimitResetsDetail.entries(
            from: [
                (now.addingTimeInterval(12 * 24 * 3600 + 18 * 3600), nil),
                (now.addingTimeInterval(WidgetData.expiryCriticalWindow - 3600), nil)
            ],
            now: now
        )

        XCTAssertEqual(entries.map(\.number), [1, 2])
        XCTAssertEqual(entries[0].severity, .critical)
        XCTAssertEqual(entries[1].severity, .normal)
        XCTAssertEqual(entries[1].expiry, Formatters.dateAndTime(entries[1].date))
        XCTAssertTrue(entries[1].expiry.contains(" at "), entries[1].expiry)
        XCTAssertEqual(entries[1].countdown, "12d 18h")
    }

    func testResetsPopoverRowReadsItsKindCountdownAndExpiryWithoutUseBy() {
        let expiry = now.addingTimeInterval(3 * 24 * 3600)
        let item = ResetItem(kind: .weekly, expiresAt: expiry, claim: .claudeGrant("g"))
        let entry = RateLimitResetsDetail.content(count: 1, expiries: [], items: [item], now: now).entries.first
        let absolute = Formatters.dateAndTime(expiry)
        XCTAssertEqual(entry?.item?.kind.title, "Weekly Reset")
        XCTAssertEqual(entry?.expiry, absolute)
        XCTAssertEqual(entry?.countdown, "3d")
        XCTAssertEqual(entry?.accessibilityLabel, "Reset 1, Weekly Reset, \(absolute), expires in 3d")
    }

    func testResetsPopoverPastDueAndImminentEntriesKeepTheirTimeAndReadExpiring() {
        for offset in [-60.0, 180.0] {
            let expiry = now.addingTimeInterval(offset)
            let entries = RateLimitResetsDetail.entries(from: [(expiry, nil)], now: now)
            let time = Formatters.dateAndTime(expiry)

            XCTAssertEqual(entries.count, 1)
            XCTAssertEqual(entries[0].expiry, time)
            XCTAssertNil(entries[0].countdown)
            XCTAssertEqual(entries[0].accessibilityLabel, "Reset 1, \(time), expiring")
            XCTAssertEqual(entries[0].severity, .critical)
        }
    }

    func testResetsPopoverContentResolvesEmptyCountOnlyAndTimeline() {
        XCTAssertEqual(RateLimitResetsDetail.content(count: 0, expiries: [], items: [], now: now), .empty)

        XCTAssertEqual(
            RateLimitResetsDetail.content(count: 3, expiries: [], items: [], now: now),
            .unknownExpiries(count: 3)
        )

        let expiries = [now.addingTimeInterval(4 * 24 * 3600)]
        guard case .timeline(let entries) = RateLimitResetsDetail.content(count: 1, expiries: expiries, items: [], now: now) else {
            return XCTFail("expected timeline")
        }
        XCTAssertEqual(entries.count, 1)
    }

    func testClaimingOneOfTwoResetsWithOneExpiryLeavesTheOtherOnTheTimeline() {
        let shared = now.addingTimeInterval(4 * 24 * 3600)
        let later = now.addingTimeInterval(6 * 24 * 3600)
        let items = [shared, shared, later].map { ResetItem(kind: .full, expiresAt: $0, claim: .codexCredit($0)) }

        let visible = RateLimitResetsDetail.visibleItems(items, claimed: [.codexCredit(shared): 1])
        XCTAssertEqual(visible.map(\.expiresAt), [shared, later])
        XCTAssertEqual(RateLimitResetsDetail.visibleItems(Array(items.prefix(2)), claimed: [.codexCredit(shared): 2]), [])

        let content = RateLimitResetsDetail.content(count: 3, expiries: [], items: items, claimed: [.codexCredit(shared): 1], now: now)
        XCTAssertEqual(content.entries.map(\.key), [
            .init(claim: .codexCredit(shared), date: shared, ordinal: 0), .init(claim: .codexCredit(later), date: later, ordinal: 0)
        ])
    }

    func testDurationShowsTheLargestUnitAndTheNextOneDownWithMoForMonths() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Dubai")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 9))!
        func duration(_ components: DateComponents) -> String? {
            Formatters.duration(from: start, to: calendar.date(byAdding: components, to: start)!, calendar: calendar)
        }
        XCTAssertEqual(duration(DateComponents(minute: 45)), "45m")
        XCTAssertEqual(duration(DateComponents(hour: 4, minute: 12)), "4h 12m")
        XCTAssertEqual(duration(DateComponents(day: 2, hour: 5)), "2d 5h")
        XCTAssertEqual(duration(DateComponents(day: 17)), "17d", "no zero tail")
        XCTAssertEqual(duration(DateComponents(day: 29, hour: 23)), "29d 23h", "just under a month keeps days and hours")
        XCTAssertEqual(duration(DateComponents(month: 1)), "1mo", "a calendar month, Nov 10 to Dec 10, not 30 days")
        XCTAssertEqual(duration(DateComponents(day: 30)), "1mo")
        XCTAssertEqual(duration(DateComponents(month: 3, day: 17)), "3mo 17d")
        XCTAssertEqual(duration(DateComponents(month: 3, day: 27, hour: 2)), "3mo 27d")
        XCTAssertEqual(duration(DateComponents(month: 11, day: 29, hour: 23)), "11mo 29d")
        XCTAssertEqual(duration(DateComponents(month: 14)), "1y 2mo", "12 months on roll into calendar years")
        XCTAssertEqual(duration(DateComponents(year: 1, day: 5)), "1y", "the unit after years is months, and it's zero")
        XCTAssertNil(Formatters.duration(from: start, to: start.addingTimeInterval(-60), calendar: calendar))
        XCTAssertEqual(Formatters.whenLabel(at: calendar.date(byAdding: .month, value: 4, to: start)!, now: start), "4mo",
                       "the resets popover's countdown")
    }

    func testDurationRoundsUpToTheMinuteAndDropsZeroTails() {
        XCTAssertEqual(Formatters.duration(from: now, to: now.addingTimeInterval(4 * 24 * 3600 + 52 * 60)), "4d")
        XCTAssertEqual(Formatters.duration(from: now, to: now.addingTimeInterval(9 * 24 * 3600 + 21 * 3600)), "9d 21h")
        XCTAssertEqual(Formatters.duration(from: now, to: now.addingTimeInterval(5 * 3600)), "5h")
        XCTAssertEqual(Formatters.duration(from: now, to: now.addingTimeInterval(52 * 60 - 30)), "52m")
        XCTAssertEqual(Formatters.duration(from: now, to: now.addingTimeInterval(1)), "1m")
    }

    func testWeekdayTimeShowsMinutesSoTheHourNeverReadsAsADate() {
        let reset = Date(timeIntervalSince1970: 1_794_382_293) // Wed 2026-11-11 07:31:33 UTC
        let madrid = TimeZone(identifier: "Europe/Madrid")!

        XCTAssertEqual(TimeFormatSetting.auto.weekdayTime(reset, base: Locale(identifier: "es_ES"), timeZone: madrid), "mié, 8:31")
        XCTAssertEqual(TimeFormatSetting.auto.weekdayTime(reset, base: Locale(identifier: "en_US"), timeZone: madrid), "Wed 8:31\u{202F}AM")
        XCTAssertEqual(TimeFormatSetting.twentyFourHour.weekdayTime(reset, base: Locale(identifier: "en_US"), timeZone: madrid), "Wed 08:31")
    }

    func testDurationOfAResetTooFarOffForAnIntStillReadsInYears() {
        XCTAssertEqual(Formatters.duration(from: now, to: now.addingTimeInterval(1e300))?.hasSuffix("y"), true)
    }
}
