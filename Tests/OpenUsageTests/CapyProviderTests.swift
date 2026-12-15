import XCTest
@testable import OpenUsage

@MainActor
final class CapyProviderTests: XCTestCase {
    func testCapySignsInFromAccountsWithTheApprovedMetricOrder() throws {
        let kind = try XCTUnwrap(ProviderKind(rawValue: "capy"))
        XCTAssertTrue(AddAccountChoice.all.contains(.provider(kind)))
        XCTAssertTrue(ProviderLoginCatalog.login(for: kind, method: .oauth, organization: "", domain: .github) is CapyLogin)
        XCTAssertEqual(Account(kind: kind, label: "Studio").provider.widgetDescriptors.map(\.title), [
            "Credits", "Review Credits", "Machine Minutes", "Today", "Yesterday", "Last 30 Days"
        ])
    }

    func testSignInKeepsTheClerkSessionAndNamesTheAccountAfterItsOrganization() async throws {
        let http = RoutingHTTPClient { request in
            switch (request.url.host(), request.url.path()) {
            case ("clerk.capy.ai", "/v1/client"):
                XCTAssertEqual(request.headers["Cookie"], "__client=client-token")
                return .json(#"{"response":{"last_active_session_id":"sess_2","sessions":[{"id":"sess_1","status":"ended"},{"id":"sess_2","status":"active"}]}}"#)
            case ("clerk.capy.ai", "/v1/client/sessions/sess_2/tokens"):
                return .json(#"{"object":"token","jwt":"\#(unsignedJWT(#"{"exp":1800000000}"#))"}"#)
            case ("api.capy.ai", "/app/organizations"):
                return .json(#"[{"id":"org_1","name":"Studio"},{"id":"org_2","name":"Other"}]"#)
            default:
                return .status(404)
            }
        }
        let login = CapyLogin(http: http, signIn: { _ in "client-token" })
        let (label, credential) = try await login.login(prompt: { _ in }, pastedCode: AsyncStream { $0.finish() })

        XCTAssertEqual(label, "Studio")
        guard case .oauth(let tokens) = credential else { return XCTFail("not a sign-in") }
        XCTAssertEqual(tokens.refreshToken, "client-token")
        XCTAssertEqual(tokens.expiresAt, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(tokens.extras[CapyLogin.sessionKey], "sess_2")
        XCTAssertEqual(tokens.extras[CapyLogin.organizationKey], "org_1")
        XCTAssertEqual(credential.signInIdentity, "capy:org_1")
    }

    func testRenewalKeepsARotatedClientAndAnEndedSessionAsksToSignInAgain() async throws {
        let rotated = RoutingHTTPClient { _ in
            .json(#"{"jwt":"next"}"#, headers: ["set-cookie": "__client=rotated; Path=/; HttpOnly; Secure"])
        }
        let grant = try await CapyLogin.refresh(session: "sess_2")("client-token", rotated, Date())
        XCTAssertEqual(grant.accessToken, "next")
        XCTAssertEqual(grant.refreshToken, "rotated")

        do {
            _ = try await CapyLogin.refresh(session: "sess_2")("client-token", RoutingHTTPClient { _ in .status(401) }, Date())
            XCTFail("an ended session must ask to sign in again")
        } catch {
            XCTAssertEqual(error as? ProviderError, .signInExpired(.capy))
        }
    }

    func testTheAccountShowsEveryMetricWithItsOwnResetAndCreditsDollarsInTheMenuBar() async throws {
        let now = CapyUsageClientTests.now
        let jwt = unsignedJWT(#"{"exp":1800000000}"#)
        let http = RoutingHTTPClient { request in
            switch request.url.path() {
            case "/app/orgs/org_1/billing": return .json(CapyUsageClientTests.billing)
            case "/app/orgs/org_1/billing/usage/series":
                return CapyUsageClientTests.series(CapyUsageClientTests.bucket("2026-12-14", #"""
                {"key":"paid","credits":21170,"tokens":{"inputTokens":9000000,"outputTokens":500000,"cacheReadTokens":0,"cacheWriteTokens":0}},
                {"key":"byok","credits":4000}
                """#))
            default: return .status(404)
            }
        }
        let credential = AccountCredential.oauth(OAuthTokens(
            accessToken: jwt, refreshToken: "client-token", expiresAt: Date(timeIntervalSince1970: 1_800_000_000),
            extras: [CapyLogin.sessionKey: "sess_1", CapyLogin.organizationKey: "org_1"]
        ))
        let runtime = try AccountProviderRuntime.forTesting(.capy, credential: credential, http: http, now: { now })
        let defaults = isolatedDefaults()
        let layout = LayoutStore(registry: .from([runtime]), defaults: defaults)
        let store = WidgetDataStore.forTesting([runtime], defaults: defaults, now: { now })
        await store.refreshAll()
        let lines = try XCTUnwrap(store.accounts(in: layout.displayGroups).first).lines

        XCTAssertEqual(lines.prefix(3).map(\.data.amountText), ["35% left", "72% left", "48% left"])
        XCTAssertEqual(lines.prefix(3).map { $0.data.compactResetText(now: now) }, ["19d 14h", "6d 14h", "19d 14h"])
        XCTAssertEqual(lines.suffix(3).map(\.data.unboundedDetail), ["$0 · 0 tokens", "$25.17 · 9.5M tokens", "$25.17 · 9.5M tokens"])
        XCTAssertEqual(store.snapshots[runtime.provider.id]?.capyUsage?.period?.totals?.billedDollars, 21.17)
        store.meterStyle = .used
        XCTAssertEqual(store.menuBarItems(using: layout).map(\.value), ["$111.55"])
    }

    func testMissingFieldsStayUnreportedAndMachineHoursReadAsMinutes() throws {
        let json = #"""
        {"balance":{"unlimited":true},
         "included":[{"feature":"review_credits","remaining":0},
                     {"feature":"machine_hours","remaining":2.5}]}
        """#
        var usage = CapyUsage()
        usage.apply(try CapyBillingState.decode(Data(json.utf8)))
        XCTAssertEqual(CapyUsageMapper.map(usage, now: Date()).lines, [
            .badge(label: "Credits", text: "Unlimited"),
            .values(label: "Review Credits", values: [.init(number: 0, kind: .count, label: "left")]),
            .values(label: "Machine Minutes", values: [.init(number: 150, kind: .count, label: "left")])
        ])
        XCTAssertNil(usage.period)
        for broken in [#"{"included":[{"feature":"review_credits"},{"feature":"review_credits"}]}"#,
                       #"{"period":{"start":"2027-01-04T00:00:00Z","end":"2026-12-04T00:00:00Z"}}"#,
                       #"{"balance":{"remainingCredits":"lots"}}"#] {
            XCTAssertThrowsError(try CapyBillingState.decode(Data(broken.utf8))) { XCTAssertEqual($0 as? ProviderError, .invalidResponse) }
        }
    }
}
