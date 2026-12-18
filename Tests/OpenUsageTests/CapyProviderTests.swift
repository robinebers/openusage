import XCTest
@testable import OpenUsage

@MainActor
final class CapyProviderTests: XCTestCase {
    func testCapyAddsWithAReadOnlyKeyAndTheApprovedMetricOrder() throws {
        let kind = try XCTUnwrap(ProviderKind(rawValue: "capy"))
        XCTAssertTrue(AddAccountChoice.all.contains(.provider(kind)))
        XCTAssertEqual(kind.authMethods, [.apiKey(keyPage: URL(string: "https://capy.ai/settings/api")!)])
        XCTAssertTrue(ProviderLoginCatalog.login(for: kind, method: kind.authMethods[0], organization: "", domain: .github) is APIKeyLogin)
        XCTAssertEqual(Account(kind: kind, label: "Studio").provider.widgetDescriptors.map(\.title), [
            "Credits", "Reviews", "Minutes", "Today", "Yesterday", "Last 30 Days"
        ])
    }

    func testAKeyNamesTheAccountAfterItsOrganizationFromTheBalanceRead() async throws {
        let http = CapyUsageClientTests.http { _ in CapyUsageClientTests.page() }
        let result = try await APIKeyLogin(kind: .capy, http: http).login(prompt: { _ in }, pastedCode: AsyncStream { $0.yield("capy_key"); $0.finish() })
        XCTAssertEqual(result.label, "Studio")
        XCTAssertEqual(result.credential, .apiKey("capy_key"))
        XCTAssertEqual(http.requests.filter { $0.url.path == "/api/v1/usage/balance" }.count, 1, "the balance read names the account")
    }

    func testTheAccountShowsEveryMetricTopModelsAndCreditsDollarsInTheMenuBar() async throws {
        let now = CapyUsageClientTests.now
        let http = CapyUsageClientTests.http { _ in
            CapyUsageClientTests.page(
                CapyUsageClientTests.item("2026-12-14", type: "llm", label: "Claude Opus 5.5", billed: 21.25, byok: 4,
                                          input: 9_000_000, output: 500_000, cacheRead: 6_000_000, cacheWrite: 1_000_000),
                CapyUsageClientTests.item("2026-12-14", type: "machine", billed: 1)
            )
        }
        let runtime = try AccountProviderRuntime.forTesting(.capy, credential: .apiKey("capy_key"), http: http, now: { now })
        let defaults = isolatedDefaults()
        let layout = LayoutStore(registry: .from([runtime]), defaults: defaults)
        let store = WidgetDataStore.forTesting([runtime], defaults: defaults, now: { now })
        await store.refreshAll()
        let lines = try XCTUnwrap(store.accounts(in: layout.displayGroups).first).lines

        XCTAssertEqual(lines.prefix(3).map(\.data.amountText), ["35% left", "72% left", "48% left"])
        let barText = lines.prefix(3).map { line -> String? in
            guard case .bar(_, _, let value, _, _) = line.data.dashboardRow(now: now).mark else { return nil }
            return value
        }
        XCTAssertEqual(barText, ["35%", "72%", "48%"], "the bar shows the percent alone, like every meter, so it fits its column")
        XCTAssertEqual(lines.prefix(3).map { $0.data.compactResetText(now: now) }, ["19d 14h", "6d 14h", "19d 14h"])
        XCTAssertEqual(lines.suffix(3).map(\.data.unboundedDetail), ["$0 · 0 tokens", "$26.25 · 9.5M tokens", "$26.25 · 9.5M tokens"])
        let last30 = try XCTUnwrap(store.usageBreakdown(for: try XCTUnwrap(lines.last).descriptor))
        XCTAssertEqual(last30.models(by: .cost).map(\.name), ["Claude Opus 5.5"])
        XCTAssertEqual(last30.models(by: .cost).map(\.dollars), [25.25])
        XCTAssertEqual(last30.tokenParts.map(\.title), ["Cache Read", "Input", "Cache Write", "Output"])
        XCTAssertTrue(last30.tokenPartsFillTotal)
        store.meterStyle = .used
        XCTAssertEqual(store.menuBarItems(using: layout).map(\.value), ["$111.55"])
    }

    func testAnOverdrawnGrantStaysAUsedUpMeterWithItsResetAndExportsWhatIsOwed() async throws {
        let now = CapyUsageClientTests.now
        let overdrawn = #"""
        {"organization":{"id":"org_1","name":"Studio"},"grantedDollars":320,"usedDollars":323.25,"remainingDollars":-3.25,
         "resetsAt":"2027-01-04T00:00:00.000Z","unlimited":false,"included":[]}
        """#
        let http = CapyUsageClientTests.http(balance: overdrawn) { _ in CapyUsageClientTests.page() }
        let runtime = try AccountProviderRuntime.forTesting(.capy, credential: .apiKey("capy_key"), http: http, now: { now })
        let defaults = isolatedDefaults()
        let layout = LayoutStore(registry: .from([runtime]), defaults: defaults)
        let store = WidgetDataStore.forTesting([runtime], defaults: defaults, now: { now })
        await store.refreshAll()
        let credits = try XCTUnwrap(store.accounts(in: layout.displayGroups).first?.lines.first)

        XCTAssertTrue(credits.data.isSpent)
        XCTAssertEqual(credits.data.amountText, "0% left")
        XCTAssertEqual(credits.data.compactResetText(now: now), "19d 14h")
        XCTAssertEqual(store.menuBarItems(using: layout).map(\.value), ["-$3.25"])
        let snapshot = try XCTUnwrap(store.snapshots[runtime.provider.id])
        let export = try XCTUnwrap(JSONSerialization.jsonObject(
            with: LimitsEnvelope(providers: [runtime.provider], snapshots: [runtime.provider.id: snapshot], generatedAt: now).data
        ) as? [String: Any])
        let resources = try XCTUnwrap(((export["providers"] as? [String: Any])?[runtime.provider.id] as? [String: Any])?["resources"] as? [String: Any])
        let exported = try XCTUnwrap(resources["credits"] as? [String: Any])
        XCTAssertEqual(exported["available"] as? Double, -3.25)
        XCTAssertEqual(exported["limit"] as? Double, 320)
        XCTAssertEqual(exported["remaining"] as? Double, 0)
        XCTAssertEqual(exported["resetsAt"] as? String, "2027-01-04T00:00:00.000Z")
    }

    func testUnlimitedAndUngrantedBalancesShowWithoutAMeter() {
        let usage = CapyUsage(credits: .init(unlimited: true), reviewCredits: .init(remaining: 0), machineMinutes: .init(remaining: 150))
        XCTAssertEqual(CapyUsageMapper.map(usage, now: Date()).lines, [
            .badge(label: "Credits", text: "Unlimited"),
            .values(label: "Reviews", values: [.init(number: 0, kind: .count, label: "left")]),
            .values(label: "Minutes", values: [.init(number: 150, kind: .count, label: "left")])
        ])
    }
}
