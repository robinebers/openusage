import Foundation
import XCTest
@testable import OpenUsage

/// Answers a personal key got from Fireworks on Dec 29, 2026, with the account's details replaced.
private enum NexusFixtures {
    static let maxUsage = #"""
    {"monthly":{"startTime":"2026-12-29T00:00:00Z","endTime":"2027-01-29T00:00:00Z","usedPercent":0.0043015},
    "name":"accounts/acme/users/dev/nexusPlanUsage","overageStatus":"OVERAGE_STATUS_ACTIVE",
    "rollingWindow":{"startTime":"2026-12-29T10:16:17Z","endTime":"2026-12-29T15:16:17Z","usedPercent":0.0215075}}
    """#
    static let maxPlan = #"{"nexusPlans":[{"state":"ACTIVE","tier":"PRO","level":"MAX","seatCount":1}]}"#
    static let owner = ["x-fireworks-account-id": "acme", "x-fireworks-developer-email": "dev+nexus@example.com"]

    static func http(
        owner: [String: String] = owner, users: String = #"{"users":[{"name":"accounts/acme/users/dev"}]}"#,
        usage: HTTPResponse = .json(maxUsage), plans: String = maxPlan
    ) -> RoutingHTTPClient {
        RoutingHTTPClient { request in
            switch request.url.path {
            case "/verifyApiKey": .status(200, headers: owner)
            case "/v1/accounts/acme/users": .json(users)
            case "/v1/accounts/acme/users/dev/nexusPlanUsage": usage
            case "/v1/accounts/acme/nexusPlans": .json(plans)
            default: .status(404)
            }
        }
    }
}

@MainActor
final class NexusProviderTests: XCTestCase {
    private func date(_ text: String) throws -> Date {
        try XCTUnwrap(OpenUsageISO8601.date(from: text))
    }

    private func add(_ http: RoutingHTTPClient) async throws -> (label: String, credential: AccountCredential) {
        try await APIKeyLogin(kind: .nexus, http: http).login(
            prompt: { _ in }, pastedCode: AsyncStream { $0.yield(" fw_key "); $0.finish() }
        )
    }

    func testAPastedKeyAddsTheAccountUnderItsEmailAndShowsSessionThenMonthly() async throws {
        let http = NexusFixtures.http()
        let added = try await add(http)
        XCTAssertEqual(added.label, "dev+nexus@example.com")
        XCTAssertEqual(added.credential, .apiKey("fw_key"))
        XCTAssertEqual(http.requests.map(\.url.absoluteString), [
            "https://api.fireworks.ai/verifyApiKey",
            "https://api.fireworks.ai/v1/accounts/acme/users?filter=email%3D%22dev%2Bnexus%40example.com%22&pageSize=2",
            "https://api.fireworks.ai/v1/accounts/acme/users/dev/nexusPlanUsage",
            "https://api.fireworks.ai/v1/accounts/acme/nexusPlans"
        ])
        XCTAssertEqual(Set(http.requests.map { $0.headers["Authorization"] }), ["Bearer fw_key"])

        let snapshot = try await AccountProviderRuntime.forTesting(.nexus, credential: added.credential, http: http).refresh().get()
        XCTAssertEqual(snapshot.plan, "Max")
        XCTAssertEqual(snapshot.lines, [
            .percent("Session", 0.0215075, resetsAt: try date("2026-12-29T15:16:17Z"), periodMs: MetricPeriod.sessionMs),
            .percent("Monthly", 0.0043015, resetsAt: try date("2027-01-29T00:00:00Z"), periodMs: 31 * MetricPeriod.dayMs)
        ])
        XCTAssertEqual(snapshot.lines.map(\.label), Account(kind: .nexus, label: "").provider.widgetDescriptors.map(\.metricLabel))
    }

    func testBeforeTheFirstRequestSessionReadsZeroWithNoReset() throws {
        let lines = try NexusUsageMapper.lines(Data(#"""
        {"monthly":{"startTime":"2026-12-24T00:00:00Z","endTime":"2027-01-01T00:00:00Z","usedPercent":100.4},"rollingWindow":null}
        """#.utf8))
        XCTAssertEqual(lines, [
            .percent("Session", 0, resetsAt: nil, periodMs: MetricPeriod.sessionMs),
            .percent("Monthly", 100, resetsAt: try date("2027-01-01T00:00:00Z"), periodMs: 8 * MetricPeriod.dayMs)
        ])
    }

    func testThePlanIsNamedByItsLevelThenItsTier() throws {
        let cases: [(plans: String, name: String?)] = [
            (#"{"state":"ENDED","tier":"PRO","level":"ULTRA"},{"state":"CANCELING","tier":"PRO","level":"STANDARD"}"#, "Pro"),
            (#"{"state":"ACTIVE","tier":"PRO"}"#, "Pro"),
            (#"{"state":"ACTIVE","tier":"PRO","level":"ULTRA"}"#, "Ultra"),
            (#"{"state":"ACTIVE","tier":"TEAMS","level":"LEVEL_UNSPECIFIED"}"#, "Team"),
            (#"{"state":"ENDED","tier":"PRO"}"#, nil)
        ]
        for (plans, name) in cases {
            let root = try XCTUnwrap(ProviderParse.jsonObject(Data(#"{"nexusPlans":[\#(plans)]}"#.utf8)))
            XCTAssertEqual(NexusUsageMapper.plan(root), name, plans)
        }
    }

    func testAKeyRevokedSinceItWasCheckedIsReportedAsRejectedOnTheNextRefresh() async throws {
        let isRevoked = TestSwitch(false)
        let working = NexusFixtures.http()
        let http = RoutingHTTPClient { request in
            guard isRevoked.value else { return try await working.send(request) }
            return .status(request.url.path == "/verifyApiKey" ? 401 : 403)
        }
        let runtime = try AccountProviderRuntime.forTesting(.nexus, credential: .apiKey("fw_key"), http: http)
        _ = try await runtime.refresh().get()
        isRevoked.value = true
        _ = await runtime.refresh()
        let next = await runtime.refresh()
        XCTAssertEqual(next.failure?.message, "Fireworks Nexus rejected the API key. Replace it on the account's page.")
    }

    func testAKeyThatCannotShowUsageIsRefusedWithWhatToDo() async throws {
        let notAPerson = "This key doesn’t belong to a Nexus user. Use a personal API key from Nexus settings, not a service account key."
        let noPlan = "This key has no active Nexus plan. Use an API key from Nexus settings, not a Fireworks platform key."
        let cases: [(name: String, http: RoutingHTTPClient, message: String)] = [
            ("invalid", RoutingHTTPClient { _ in .status(401) }, "Fireworks Nexus rejected the API key."),
            ("service account", NexusFixtures.http(owner: ["x-fireworks-account-id": "acme"]), notAPerson),
            ("two users", NexusFixtures.http(users: #"{"users":[{"name":"accounts/acme/users/dev"},{"name":"accounts/acme/users/ops"}]}"#), notAPerson),
            ("platform, no such usage", NexusFixtures.http(usage: .status(404)), noPlan),
            ("platform, not allowed", NexusFixtures.http(usage: .status(403)), noPlan),
            ("enterprise", NexusFixtures.http(usage: .json(#"{"monthly":null,"rollingWindow":null}"#)), "Nexus reports no usage limits for this plan.")
        ]
        for (name, http, message) in cases {
            do {
                _ = try await add(http)
                XCTFail("\(name): added")
            } catch {
                XCTAssertEqual(error.localizedDescription, message, name)
            }
        }
    }
}
