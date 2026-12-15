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
        XCTAssertEqual(snapshot.capyUsage?.period?.totals.billedDollars, 208.45)
        store.meterStyle = .used
        XCTAssertEqual(store.menuBarItems(using: layout).map(\.value), ["$111.55"])
    }
    #endif
}
