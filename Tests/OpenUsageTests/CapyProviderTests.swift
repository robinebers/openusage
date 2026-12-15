import XCTest
@testable import OpenUsage

@MainActor
final class CapyProviderTests: XCTestCase {
    func testCapyReadingsAreRegisteredWithoutOfferingUnavailableSignIn() throws {
        let kind = try XCTUnwrap(ProviderKind(rawValue: "capy"))
        XCTAssertFalse(AddAccountChoice.all.contains(.provider(kind)))
        let provider = Account(kind: kind, label: "Studio").provider
        XCTAssertEqual(provider.widgetDescriptors.map(\.title), [
            "Credits", "Review Credits", "Machine Minutes", "Today", "Yesterday", "Last 30 Days"
        ])
    }

    func testTheRuntimeShowsOnlyTheReportedBalanceAndKeepsZeroDays() async throws {
        let now = OpenUsageISO8601.date(from: "2026-12-15T12:00:00Z")!
        let http = RoutingHTTPClient { request in
            if request.url.lastPathComponent == "balance" {
                return .json(#"{"currency":"USD","remainingDollars":111.55,"unlimited":false,"periodStart":null,"periodEnd":null}"#)
            }
            return .json(#"""
            {"currency":"USD","from":"2026-11-16T00:00:00Z","to":"2026-12-15T12:00:00Z",
             "granularity":"day","groupBy":[],"cursor":null,"items":[]}
            """#)
        }
        let runtime = try AccountProviderRuntime.forTesting(
            .capy, credential: .oauth(.init(accessToken: "synthetic")), http: http, now: { now }
        )
        let defaults = isolatedDefaults()
        let layout = LayoutStore(registry: .from([runtime]), defaults: defaults)
        let store = WidgetDataStore.forTesting([runtime], defaults: defaults)
        await store.refreshAll()
        let account = try XCTUnwrap(store.accounts(in: layout.displayGroups).first)
        XCTAssertEqual(account.lines.map(\.data.unboundedDetail), ["$111.55 left", "$0 · 0 tokens", "$0 · 0 tokens", "$0 · 0 tokens"])
        XCTAssertEqual(store.menuBarItems(using: layout).map(\.value), ["$111.55"])
        let today = try XCTUnwrap(account.lines.first { $0.descriptor.key == "today" })
        XCTAssertTrue(layout.setMenuBar(today.metricIDs, shown: true, in: [account]))
        XCTAssertEqual(store.menuBarItems(using: layout).map(\.value), ["$111.55", "$0"])
    }

    func testUnlimitedAndZeroAreNotMissingOrMeasuredAgainstZero() {
        let usage = CapyUsage(credits: .init(unlimited: true), reviewCredits: .init(remaining: 0, granted: 0))
        XCTAssertEqual(CapyUsageMapper.map(usage, now: Date()).lines, [
            .badge(label: "Credits", text: "Unlimited"),
            .values(label: "Review Credits", values: [.init(number: 0, kind: .count, label: "left")])
        ])
    }

    func testBillingStateDrivesAllThreeAllowancesWithTheirOwnResetsAndUnits() throws {
        let now = OpenUsageISO8601.date(from: "2026-12-15T09:41:00Z")!
        let json = #"""
        {"balance":{"grantedCredits":320,"usedCredits":208.45,"remainingCredits":111.55,"unlimited":false,
                    "sources":[{"resetsAt":"2027-01-04T00:00:00Z"},{"resetsAt":"2026-12-20T00:00:00Z"},{"resetsAt":null}]},
         "period":{"start":"2026-12-04T00:00:00Z","end":"2027-01-04T00:00:00Z"},
         "included":[
           {"feature":"review_credits","units":"CREDITS","granted":100,"used":28,"remaining":72,"resetsAt":"2026-12-22T00:00:00Z"},
           {"feature":"machine_hours","units":"MINUTES","granted":30000,"used":15634,"remaining":14366,"resetsAt":"2027-01-01T00:00:00Z"},
           {"feature":"future_feature","granted":5,"remaining":5}]}
        """#
        var usage = CapyUsage(credits: .init(remaining: 111.55), today: .init(billedDollars: 8.62, tokens: 3_700_000))
        usage.apply(try CapyBillingState.decode(Data(json.utf8)))
        let date = { OpenUsageISO8601.date(from: $0)! }

        XCTAssertEqual(usage.credits, .init(remaining: 111.55, granted: 320, resetsAt: date("2026-12-20T00:00:00Z")))
        XCTAssertEqual(usage.reviewCredits, .init(remaining: 72, granted: 100, resetsAt: date("2026-12-22T00:00:00Z")))
        XCTAssertEqual(usage.machineMinutes, .init(remaining: 14_366, granted: 30_000, resetsAt: date("2027-01-01T00:00:00Z")))
        XCTAssertEqual(usage.period?.start, date("2026-12-04T00:00:00Z"))
        XCTAssertNil(usage.period?.totals, "the period's charges come only from the usage series")
        XCTAssertEqual(CapyUsageMapper.map(usage, now: now).lines, [
            .progress(label: "Credits", used: 320 - 111.55, limit: 320, format: .dollars, resetsAt: date("2026-12-20T00:00:00Z")),
            .progress(label: "Review Credits", used: 28, limit: 100, format: .count(suffix: ""), resetsAt: date("2026-12-22T00:00:00Z")),
            .progress(label: "Machine Minutes", used: 15_634, limit: 30_000, format: .count(suffix: ""), resetsAt: date("2027-01-01T00:00:00Z"))
        ])
        XCTAssertEqual(CapyUsageMapper.map(usage, now: now).history?.reported[.today], UsageTotals(values: [.spend: 8.62, .tokens: 3_700_000]))
    }

    func testBillingStateLeavesOutWhatItDoesNotReport() throws {
        let json = #"""
        {"balance":{"unlimited":true},
         "included":[{"feature":"review_credits","remaining":4},
                     {"feature":"machine_hours","units":"HOURS","granted":500,"remaining":200}]}
        """#
        var usage = CapyUsage()
        usage.apply(try CapyBillingState.decode(Data(json.utf8)))
        XCTAssertEqual(CapyUsageMapper.map(usage, now: Date()).lines, [
            .badge(label: "Credits", text: "Unlimited"),
            .values(label: "Review Credits", values: [.init(number: 4, kind: .count, label: "left")])
        ])
        XCTAssertNil(usage.machineMinutes, "machine time in another unit is never converted")
        XCTAssertNil(usage.period)
        for broken in [#"{"included":[{"feature":"review_credits"},{"feature":"review_credits"}]}"#,
                       #"{"period":{"start":"2027-01-04T00:00:00Z","end":"2026-12-04T00:00:00Z"}}"#,
                       #"{"balance":{"remainingCredits":"lots"}}"#] {
            XCTAssertThrowsError(try CapyBillingState.decode(Data(broken.utf8))) { XCTAssertEqual($0 as? ProviderError, .invalidResponse) }
        }
    }

    #if OPENUSAGE_DEVELOPMENT
    func testSampleBalancesUsePercentagesAndMenuCreditsStayInDollars() throws {
        let provider = Account(kind: .capy, label: "Studio")
        var random = DemoRandom(seed: 42)
        let now = Date()
        let snapshot = try XCTUnwrap(DemoFactory.snapshots(for: [provider], now: now, using: &random)[provider.id])
        let runtime = StubRuntime(provider: provider.provider, descriptors: provider.provider.widgetDescriptors, snapshot: snapshot)
        let defaults = isolatedDefaults()
        let store = WidgetDataStore.forTesting([runtime], defaults: defaults)
        store.snapshots[provider.cardID] = snapshot
        let layout = LayoutStore(registry: .from([runtime]), defaults: defaults)
        let card = try XCTUnwrap(store.accounts(in: layout.displayGroups).first)
        XCTAssertEqual(card.lines.prefix(3).map(\.data.amountText), ["35% left", "72% left", "48% left"])
        XCTAssertTrue(card.lines.prefix(3).allSatisfy { $0.data.resetsAt != nil && $0.data.paceTooltip(now: now) == nil })
        XCTAssertEqual(card.lines.suffix(3).map(\.data.unboundedDetail), [
            "$8.62 · 3.7M tokens", "$21.17 · 9.5M tokens", "$492.18 · 218.4M tokens"
        ])
        XCTAssertEqual(snapshot.capyUsage?.period?.totals?.billedDollars, 208.45)
        store.meterStyle = .used
        XCTAssertEqual(store.menuBarItems(using: layout).map(\.value), ["$111.55"])
    }
    #endif
}
