import XCTest
@testable import OpenUsage

final class LimitsEnvelopeTests: XCTestCase {
    private let fetchedAt = OpenUsageISO8601.date(from: "2026-07-13T01:39:30.000Z")!
    private let generatedAt = OpenUsageISO8601.date(from: "2026-07-13T01:40:00.000Z")!

    private func json(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func envelope(_ provider: Provider, snapshot: ProviderSnapshot, at date: Date? = nil) throws -> [String: Any] {
        try json(LimitsEnvelope(providers: [provider], snapshots: [provider.id: snapshot], generatedAt: date ?? generatedAt).data)
    }

    private func limitResource(_ key: String, of provider: Provider, snapshot: ProviderSnapshot) throws -> [String: Any] {
        let root = try envelope(provider, snapshot: snapshot)
        let entry = try XCTUnwrap((root["providers"] as? [String: Any])?[provider.id] as? [String: Any])
        return try XCTUnwrap((entry["resources"] as? [String: Any])?[key] as? [String: Any])
    }

    @MainActor
    func testEnvelopeMatchesTheDocumentedExample() throws {
        let account = Account(id: UUID(uuidString: "1A2B3C4D-0000-0000-0000-000000000000")!, kind: .codex, label: "Work")
        let snapshot = ProviderSnapshot(
            providerID: account.cardID,
            displayName: "ChatGPT",
            plan: "Pro 200",
            lines: [
                .progress(label: "Session", used: 42, limit: 100, format: .percent,
                          resetsAt: OpenUsageISO8601.date(from: "2026-07-13T06:00:00.000Z"),
                          periodDurationMs: 18_000_000),
                .values(label: "Credits", values: CodexUsageMapper.creditValues(remaining: 821.6)),
                .badge(label: "Pay as you go", text: "2500 cap")
            ],
            refreshedAt: fetchedAt
        )
        let actual = try envelope(account.provider, snapshot: snapshot)
        let expected = try json(Data(RepositoryPage.fencedBlock("json", in: "docs/cli.md").utf8))

        XCTAssertEqual(actual as NSDictionary, expected as NSDictionary)

        let expired = try envelope(account.provider, snapshot: snapshot, at: fetchedAt.addingTimeInterval(RefreshSetting.stalenessThreshold))
        let entries = try XCTUnwrap(expired["providers"] as? [String: [String: Any]])
        XCTAssertEqual(entries[account.cardID]?["stale"] as? Bool, true)
    }

    func testCardWithoutSnapshotHasNoEntryAndTheEnvelopeHasOnlyFilledKeys() throws {
        let envelope = LimitsEnvelope(providers: [Provider(id: "codex@ab12cd34", kind: .codex)], snapshots: [:], generatedAt: generatedAt)
        let pending = try json(envelope.data)
        XCTAssertTrue((pending["providers"] as? [String: Any])?.isEmpty == true)
        XCTAssertEqual(Set(pending.keys), ["schema", "generatedAt", "providers"])
    }

    func testProvidersPrintInTheRequestedOrderAndOnlyThoseRequested() throws {
        let providers = ["zai@2", "zai@1"].map { Provider(id: $0, kind: .zai) }
        func snapshot(_ id: String) -> ProviderSnapshot {
            ProviderSnapshot(providerID: id, displayName: "Z.ai",
                             lines: [.progress(label: "Weekly", used: 1, limit: 100, format: .percent)],
                             refreshedAt: fetchedAt)
        }
        let envelope = LimitsEnvelope(
            providers: providers,
            snapshots: ["zai@1": snapshot("zai@1"), "zai@2": snapshot("zai@2"), "zai@3": snapshot("zai@3")],
            generatedAt: generatedAt
        )

        let root = try json(envelope.data)
        XCTAssertEqual(Set((root["providers"] as? [String: Any])?.keys.map { $0 } ?? []), ["zai@1", "zai@2"])
    }

    func testFlexibleConsumptionExportsUncappedValueWithoutInventingLimit() throws {
        let provider = Provider(id: "claude", kind: .claude)
        let snapshot = ProviderSnapshot(
            providerID: "claude",
            displayName: "Claude",
            lines: [.values(label: "Extra usage spent", values: [MetricValue(number: 12.5, kind: .dollars)])],
            refreshedAt: fetchedAt
        )
        let resource = try limitResource("extraUsage", of: provider, snapshot: snapshot)

        XCTAssertEqual(resource["used"] as? Double, 12.5)
        XCTAssertEqual(resource["unit"] as? String, "usd")
        XCTAssertNil(resource["limit"])
        XCTAssertNil(resource["remaining"])
        XCTAssertNil(resource["utilization"])
    }

    func testClaudeExtraUsageExportsItsBillingCurrencyAsTheUnit() throws {
        let provider = Provider(id: "claude", kind: .claude)
        func unit(_ line: MetricLine) throws -> String? {
            let snapshot = ProviderSnapshot(providerID: "claude", displayName: "Claude", lines: [line], refreshedAt: fetchedAt)
            return try limitResource("extraUsage", of: provider, snapshot: snapshot)["unit"] as? String
        }

        XCTAssertEqual(try unit(.progress(label: "Extra usage spent", used: 12.34, limit: 50, format: .currency(code: "EUR"))), "eur")
        XCTAssertEqual(try unit(.values(label: "Extra usage spent",
                                        values: [MetricValue(number: 15, kind: .dollars, currencyCode: "EUR")])), "eur")
    }

    @MainActor
    func testCopilotPremiumCreditsExportsPersonalCountAndPaidPercent() throws {
        let account = Account(kind: .copilot, label: "Copilot")
        let personal = ProviderSnapshot(
            providerID: account.cardID,
            displayName: "Copilot",
            plan: "Business",
            lines: [.values(label: "Credits", values: [MetricValue(number: 2111, kind: .count)])],
            refreshedAt: fetchedAt
        )
        let paid = ProviderSnapshot(
            providerID: account.cardID,
            displayName: "Copilot",
            plan: "Pro",
            lines: [.progress(label: "Credits", used: 59, limit: 100, format: .percent)],
            refreshedAt: fetchedAt
        )

        let provider = account.provider
        let count = try limitResource("premiumCredits", of: provider, snapshot: personal)
        XCTAssertEqual(count["used"] as? Double, 2111)
        XCTAssertEqual(count["unit"] as? String, "credits")
        XCTAssertNil(count["limit"])

        let percent = try limitResource("premiumCredits", of: provider, snapshot: paid)
        XCTAssertEqual(percent["used"] as? Double, 59)
        XCTAssertEqual(percent["unit"] as? String, "percent")
        XCTAssertEqual(percent["limit"] as? Double, 100)
    }

    func testProgressResourceUnitFollowsRuntimeMetricFormat() throws {
        let provider = Provider(id: "cursor", kind: .cursor)
        let snapshot = ProviderSnapshot(
            providerID: "cursor",
            displayName: "Cursor",
            lines: [.progress(label: "Total usage", used: 37, limit: 750, format: .count(suffix: "requests"))],
            refreshedAt: fetchedAt
        )
        let resource = try limitResource("totalUsage", of: provider, snapshot: snapshot)

        XCTAssertEqual(resource["unit"] as? String, "requests")
        XCTAssertEqual(resource["used"] as? Double, 37)
        XCTAssertEqual(resource["limit"] as? Double, 750)
    }

    @MainActor
    func testAReportedZeroCodexBalanceIsExported() throws {
        let account = Account(kind: .codex, label: "ChatGPT")
        let provider = account.provider
        let usage = try CodexUsageMapper.mapUsageResponse(
            .json(#"{"credits":{"balance":"0"}}"#)
        ).usage
        let resource = try limitResource(
            "credits", of: provider, snapshot: ProviderSnapshot(provider: provider, plan: usage.plan, lines: usage.lines)
        )
        XCTAssertEqual(resource["available"] as? Double, 0)
    }

    @MainActor
    func testResetExpiriesPrintSortedAsISO8601() throws {
        let account = Account(kind: .claude, label: "Claude")
        let later = OpenUsageISO8601.date(from: "2026-07-20T01:39:30.000Z")!
        let sooner = OpenUsageISO8601.date(from: "2026-07-14T01:39:30.000Z")!
        let snapshot = ProviderSnapshot(
            providerID: account.cardID,
            displayName: "Claude",
            lines: [.values(label: "Rate Limit Resets",
                            values: [MetricValue(number: 2, kind: .count, label: "available")],
                            expiriesAt: [later, sooner])],
            refreshedAt: fetchedAt
        )
        let resource = try limitResource("rateLimitResets", of: account.provider, snapshot: snapshot)

        XCTAssertEqual(resource["kind"] as? String, "balance")
        XCTAssertEqual(resource["unit"] as? String, "resets")
        XCTAssertEqual(resource["available"] as? Double, 2)
        XCTAssertEqual(resource["expiresAt"] as? [String], ["2026-07-14T01:39:30.000Z", "2026-07-20T01:39:30.000Z"])
    }

    @MainActor
    func testAntigravityExportsOnlyReportedWindowsUnderTheirExistingKeys() throws {
        var account = Account(kind: .antigravity, label: "Work")
        account.antigravityProfile = AntigravityProfile(id: UUID(), email: nil)
        let provider = account.provider
        let usage = try AntigravityUsageMapper.map(Data("""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"buckets":[
          {"id":"3p-5h","window":"5h","remaining_fraction":0.8,"reset_time":"1970-01-01T00:00:00Z"}
        ]}]}}}
        """.utf8))
        let snapshot = ProviderSnapshot(provider: provider, plan: usage.plan, lines: usage.lines)
        let root = try envelope(provider, snapshot: snapshot)
        let entry = try XCTUnwrap((root["providers"] as? [String: Any])?[account.cardID] as? [String: Any])
        let resources = try XCTUnwrap(entry["resources"] as? [String: Any])
        XCTAssertEqual(Array(resources.keys), ["nonGeminiSession"])
        let session = try XCTUnwrap(resources["nonGeminiSession"] as? [String: Any])
        XCTAssertEqual(session["used"] as? Double, 20)
        XCTAssertEqual(session["remaining"] as? Double, 80)
        XCTAssertEqual(session["windowSeconds"] as? Double, 18_000)
        XCTAssertNil(session["resetsAt"])
    }
}
