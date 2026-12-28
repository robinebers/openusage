import Foundation
import XCTest
@testable import OpenUsage

/// AI Gateway's credits answer for a team on the $5 plan with an open 5-hour window, keys as fx's tests record them.
private let fiveDollarPass = #"""
{"balance":"12.5","total_used":"40","token_pass":{"granted":"5","remaining":"3.75","resets_at":"2027-01-01T00:00:00.000Z",
"window":{"limit":"1","resets_at":"2026-12-18T17:40:00.000Z","started_at":"2026-12-18T12:40:00.000Z","used":"0.25"}}}
"""#

@MainActor
final class VercelProviderTests: XCTestCase {

    private func date(_ text: String) throws -> Date {
        try XCTUnwrap(OpenUsageISO8601.date(from: text))
    }

    func testVercelSignsInWithVercelOrAnAPIKeyAndShowsItsMetricsInOrder() throws {
        let kind = try XCTUnwrap(ProviderKind(rawValue: "vercel"))
        XCTAssertTrue(AddAccountChoice.all.contains(.provider(kind)))
        XCTAssertEqual(kind.authMethods, [.oauth, .apiKey(keyPage: VercelUsageClient.apiKeysPage)])
        XCTAssertTrue(ProviderLoginCatalog.login(for: kind, method: .oauth, organization: "", domain: .github) is VercelLogin)
        XCTAssertTrue(ProviderLoginCatalog.login(for: kind, method: kind.authMethods[1], organization: "", domain: .github) is APIKeyLogin)
        XCTAssertEqual(Account(kind: kind, label: "Acme").provider.widgetDescriptors.map(\.title), ["Session", "Monthly", "Extra Usage"])
        XCTAssertEqual(kind.links.map(\.label), ["Status Page", "Usage Dashboard"])
    }

    func testTheFiveDollarPassShowsItsWindowItsMonthAndTheGatewayCredits() throws {
        let usage = try VercelUsageMapper.map(Data(fiveDollarPass.utf8))
        XCTAssertEqual(usage.plan, "Token Pass")
        XCTAssertEqual(usage.lines, [
            .percent("Session", 25, resetsAt: try date("2026-12-18T17:40:00.000Z"), periodMs: MetricPeriod.sessionMs),
            .percent("Monthly", 25, resetsAt: try date("2027-01-01T00:00:00.000Z")),
            .values(label: "AI Gateway Credits", values: [MetricValue(number: 12.5, kind: .dollars)])
        ])
    }

    func testAWindowNoRequestOpenedYetIsUnspentWithNoReset() throws {
        let usage = try VercelUsageMapper.map(Data(#"""
        {"balance":"0","token_pass":{"granted":"5","remaining":"5","resets_at":"2027-01-01T00:00:00.000Z",
        "window":{"limit":"1","resets_at":null,"started_at":null,"used":"0"}}}
        """#.utf8))
        XCTAssertEqual(usage.lines.first, .percent("Session", 0, resetsAt: nil, periodMs: MetricPeriod.sessionMs))
    }

    func testPlanUsesPlusOnlyForPositiveRemainingCreditWithoutAWindow() throws {
        let cases = [
            (#"{"granted":"20","remaining":"18"}"#, "Token Pass Plus"),
            (#"{"granted":"20","remaining":"18","window":null}"#, "Token Pass Plus"),
            (#"{"granted":"5","remaining":"5","window":{"limit":"1","used":"0"}}"#, "Token Pass"),
            (#"{"granted":"5","remaining":"0"}"#, "Token Pass"),
            (#"{"granted":"5","remaining":null}"#, "Token Pass")
        ]
        for (pass, plan) in cases {
            let body = Data(#"{"balance":"1","token_pass":\#(pass)}"#.utf8)
            XCTAssertEqual(try VercelUsageMapper.map(body).plan, plan, pass)
        }
    }

    func testUnavailableMonthlyAmountsKeepTheSessionAndBalance() throws {
        for amounts in [#""granted":"5","remaining":null"#, #""granted":null,"remaining":"2""#] {
            let body = Data(#"{"balance":"3","token_pass":{\#(amounts),"window":{"limit":"1","used":"0.5"}}}"#.utf8)
            XCTAssertTrue(try VercelUsageMapper.hasTokenPass(body))
            XCTAssertEqual(try VercelUsageMapper.map(body).lines, [
                .percent("Session", 50, resetsAt: nil, periodMs: MetricPeriod.sessionMs),
                .values(label: "AI Gateway Credits", values: [MetricValue(number: 3, kind: .dollars)])
            ])
        }
    }

    func testTokenPassPlusHasNoSessionAndAProratedGrantIsMeasuredAgainstItself() throws {
        let plus = try VercelUsageMapper.map(Data(#"{"token_pass":{"granted":"20","remaining":"18","resets_at":"2027-01-01T00:00:00.000Z","window":null}}"#.utf8))
        XCTAssertEqual(plus.lines.map(\.label), ["Monthly"])
        XCTAssertEqual(plus.lines.first, .percent("Monthly", 10, resetsAt: try date("2027-01-01T00:00:00.000Z")))

        let prorated = try VercelUsageMapper.map(Data(#"{"token_pass":{"granted":"2.5","remaining":"2.5","window":{"limit":"1","used":"0.5"}}}"#.utf8))
        XCTAssertEqual(prorated.lines, [
            .percent("Session", 50, resetsAt: nil, periodMs: MetricPeriod.sessionMs),
            .percent("Monthly", 0, resetsAt: nil)
        ])
    }

    func testProratedMonthKeepsItsResetWithoutInventingAPaceWindow() throws {
        let usage = try VercelUsageMapper.map(Data(#"""
        {"token_pass":{"granted":"2.50","remaining":"1.25","resets_at":"2027-01-01T00:00:00.000Z"}}
        """#.utf8))
        XCTAssertEqual(usage.lines, [
            .percent("Monthly", 50, resetsAt: try date("2027-01-01T00:00:00.000Z"), periodMs: nil)
        ])
    }

    func testAUsedUpMonthHidesTheWindowAndAnOverspentOneStaysFull() throws {
        for remaining in ["0", "-1"] {
            let usage = try VercelUsageMapper.map(Data(#"""
            {"balance":"-2","token_pass":{"granted":"5","remaining":"\#(remaining)","window":{"limit":"1","used":"0.5","resets_at":"2026-12-18T17:40:00.000Z"}}}
            """#.utf8))
            XCTAssertEqual(usage.lines, [
                .percent("Monthly", 100, resetsAt: nil),
                .values(label: "AI Gateway Credits", values: [MetricValue(number: 0, kind: .dollars)])
            ], remaining)
        }
        let overWindow = try VercelUsageMapper.map(Data(#"{"token_pass":{"granted":"5","remaining":"4","window":{"limit":"1","used":"1.0000001"}}}"#.utf8))
        XCTAssertEqual(overWindow.lines.first, .percent("Session", 100, resetsAt: nil, periodMs: MetricPeriod.sessionMs))
    }

    func testATeamWithoutATokenPassSaysSoAndOtherShapesAreInvalid() throws {
        for body in [#"{"balance":"1","token_pass":null}"#, #"{"balance":"1"}"#] {
            XCTAssertThrowsError(try VercelUsageMapper.map(Data(body.utf8))) { error in
                XCTAssertEqual(error as? ProviderError, .unavailable("This Vercel team has no Token Pass. Subscribe on the Token Pass tab in AI Gateway."))
            }
            XCTAssertEqual(try VercelUsageMapper.hasTokenPass(Data(body.utf8)), false)
        }
        for body in ["", "[]", "not json", "{}", #"{"balance":"1","token_pass":{}}"#, #"{"token_pass":"5"}"#, #"{"token_pass":{"granted":"x","remaining":"\u001b[2K"}}"#] {
            XCTAssertThrowsError(try VercelUsageMapper.hasTokenPass(Data(body.utf8)), body)
            XCTAssertThrowsError(try VercelUsageMapper.map(Data(body.utf8)), body) { error in
                XCTAssertEqual(error as? ProviderError, .invalidResponse, body)
            }
        }
    }

    func testASignInReadsItsOwnTeamAndAnAPIKeyNamesNone() async throws {
        let http = RoutingHTTPClient { _ in .json(fiveDollarPass) }
        let tokens = OAuthTokens(accessToken: "vercel-access", extras: [VercelLogin.teamKey: "team_acme"])
        let signedIn = try await AccountProviderRuntime.forTesting(.vercel, credential: .oauth(tokens), http: http).refresh().get()
        XCTAssertEqual(signedIn.lines.map(\.label), ["Session", "Monthly", "AI Gateway Credits"])

        let keyed = try await AccountProviderRuntime.forTesting(.vercel, credential: .apiKey(" vck_key "), http: http).refresh().get()
        XCTAssertEqual(keyed.plan, "Token Pass")

        XCTAssertEqual(http.requests.map(\.url.absoluteString), [
            "https://ai-gateway.vercel.sh/coding-agent/v1/credits?teamId=team_acme",
            "https://ai-gateway.vercel.sh/coding-agent/v1/credits"
        ])
        XCTAssertEqual(http.requests.map { $0.headers["Authorization"] }, ["Bearer vercel-access", "Bearer vck_key"])
    }

    func testARefusedKeyAsksForANewOneAndARefusedSignInRenewsOnce() async throws {
        let refused = try await AccountProviderRuntime.forTesting(
            .vercel, credential: .apiKey("vck_old"), http: RoutingHTTPClient { _ in .json(#"{"error":{"type":"authentication_error"}}"#, status: 401) }
        ).refresh()
        XCTAssertEqual(refused.failure?.message, "Vercel rejected the API key. Replace it on the account's page.")

        let http = RoutingHTTPClient { request in
            if request.url.path == "/login/oauth/token" {
                return .json(#"{"access_token":"renewed","refresh_token":"rotated","expires_in":3600,"token_type":"Bearer"}"#)
            }
            return request.headers["Authorization"] == "Bearer renewed" ? .json(fiveDollarPass) : .json("{}", status: 401)
        }
        let tokens = OAuthTokens(accessToken: "stale", refreshToken: "refresh", extras: [VercelLogin.teamKey: "team_acme"])
        let renewed = try await AccountProviderRuntime.forTesting(.vercel, credential: .oauth(tokens), http: http).refresh().get()
        XCTAssertEqual(renewed.lines.count, 3)
        let renewal = try XCTUnwrap(http.requests.first { $0.url.path == "/login/oauth/token" })
        XCTAssertEqual(renewal.formFields, ["grant_type": "refresh_token", "client_id": VercelLogin.clientID, "refresh_token": "refresh"])
    }

    func testTheSignInPicksTheDefaultTeamWithATokenPassAndNamesTheAccountAfterIt() async throws {
        let http = Self.signIn(passes: ["team_side": true, "team_acme": true, "team_none": false], defaultTeam: "team_acme")
        let prompt = TestSwitch<LoginPrompt?>(nil)

        let result = try await VercelLogin(http: http).login(prompt: { prompt.value = $0 }, pastedCode: AsyncStream { $0.finish() })

        XCTAssertEqual(result.label, "Acme")
        guard case .oauth(let tokens) = result.credential else { return XCTFail("expected a sign-in") }
        XCTAssertEqual(tokens.accessToken, "vercel-access")
        XCTAssertEqual(tokens.refreshToken, "vercel-refresh")
        XCTAssertNotNil(tokens.expiresAt)
        XCTAssertEqual(tokens.extras, [OAuthTokens.identityKey: "vercel:team_acme", VercelLogin.teamKey: "team_acme"])
        XCTAssertEqual(prompt.value?.deviceCode?.userCode, "ABCD-EFGH")
        XCTAssertEqual(prompt.value?.deviceCode?.verificationURL, URL(string: "https://vercel.com/oauth/device?user_code=ABCD-EFGH"))
        let start = try XCTUnwrap(http.requests.first { $0.url.path == "/login/oauth/device-authorization" })
        XCTAssertEqual(start.formFields, ["client_id": VercelLogin.clientID, "scope": "openid offline_access"])
        let checked = http.requests.filter { $0.url.path == "/coding-agent/v1/credits" }.compactMap(\.url.query)
        XCTAssertEqual(Set(checked), ["teamId=team_side", "teamId=team_acme", "teamId=team_none"], "a limited team isn't checked")
    }

    func testWithoutADefaultPassTheFirstListedTeamWithOneIsChosen() async throws {
        let http = Self.signIn(passes: ["team_side": true, "team_acme": true, "team_none": false], defaultTeam: "team_none")
        let result = try await VercelLogin(http: http).login(prompt: { _ in }, pastedCode: AsyncStream { $0.finish() })
        XCTAssertEqual(result.label, "Side Project")
    }

    func testLimitedAndFailedChecksOfferDifferentRecoverySteps() async throws {
        let cases: [([String: Bool?], String)] = [
            (["team_side": false, "team_acme": false, "team_none": false],
             "Vercel denied access to one or more teams. Use an AI Gateway API key for your Token Pass team."),
            (["team_side": false, "team_acme": nil, "team_none": false],
             "OpenUsage couldn’t check every Vercel team for a Token Pass. Click Try Again.")
        ]
        for (passes, message) in cases {
            do {
                let result = try await VercelLogin(http: Self.signIn(passes: passes, defaultTeam: nil))
                    .login(prompt: { _ in }, pastedCode: AsyncStream { $0.finish() })
                XCTFail("signed in to \(result.label) without a Token Pass")
            } catch {
                XCTAssertEqual(error.localizedDescription, message)
            }
        }
    }

    func testUserNotFoundStillFindsPassInListedTeams() async throws {
        let http = RoutingHTTPClient { request in
            switch request.url.path {
            case "/v2/user": return .json("{}", status: 404)
            case "/v2/teams":
                return .json(#"{"teams":[{"id":"limited","limited":true},{"id":"free"},{"id":"paid","name":"Work"},{"id":"other"}]}"#)
            case "/coding-agent/v1/credits":
                return .json(request.url.query == "teamId=free" ? #"{"balance":"0","token_pass":null}"# : fiveDollarPass)
            default: return .json("{}", status: 404)
            }
        }
        let team = try await VercelLogin(http: http).tokenPassTeam(accessToken: "token")
        XCTAssertEqual(team, VercelTeam(id: "paid", name: "Work"))
        XCTAssertFalse(http.requests.contains { $0.url.query == "teamId=limited" })
    }

    func testFailedUserLookupNeverSelectsAnotherSubscribedTeam() async throws {
        for status in [401, 403, 429, 503, 200, 0] {
            let http = RoutingHTTPClient { request in
                switch request.url.path {
                case "/v2/teams": return .json(#"{"teams":[{"id":"first"},{"id":"preferred"}]}"#)
                case "/v2/user":
                    if status == 0 { throw URLError(.timedOut) }
                    return .json(#"{"user":{"defaultTeamId":42}}"#, status: status)
                default: return .json(fiveDollarPass)
                }
            }
            do {
                _ = try await VercelLogin(http: http).tokenPassTeam(accessToken: "token")
                XCTFail("selected a team after a failed user lookup")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("Try Again"))
            }
            XCTAssertFalse(http.requests.contains { $0.url.path == "/coding-agent/v1/credits" })
        }
    }

    func testFailedDefaultPassCheckDoesNotSelectAnotherTeam() async throws {
        let http = Self.signIn(passes: ["team_side": true, "team_acme": nil], defaultTeam: "team_acme")
        do {
            _ = try await VercelLogin(http: http).tokenPassTeam(accessToken: "token")
            XCTFail("selected a team after the default team check failed")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Try Again"))
        }
    }

    func testSigningInAgainRequiresASavedOAuthTeamBeforeStartingDeviceLogin() async throws {
        for missing in [false, true] {
            let vault = InMemoryCredentialVault()
            let store = makeAccountStore(vault: vault)
            let credential: AccountCredential = missing
                ? .oauth(.init(accessToken: "old", extras: [VercelLogin.teamKey: "team_side"])) : .apiKey("key")
            let account = try store.add(kind: .vercel, label: "Work", credential: credential)
            if missing { try vault.delete(account.id) }
            let http = Self.signIn(passes: ["team_acme": true], defaultTeam: "team_acme")
            let flow = AddAccountFlow(
                store: store, openURL: { _ in },
                login: { _, _, _, _ in VercelLogin(http: http) },
                replaceCredential: { _, _ in XCTFail("replaced an unconfirmed team") },
                signingInAgainTo: account
            )
            flow.startSigningInAgain()
            try await waitUntil { !flow.isWorking }
            XCTAssertTrue(flow.errorMessage?.contains("saved Vercel team") == true)
            XCTAssertTrue(http.requests.isEmpty)
            XCTAssertEqual(try vault.load(account.id), missing ? nil : credential)
        }
    }

    func testLimitedTeamsPreventAFalseNoSubscriptionMessage() async throws {
        for limited in [true, false] {
            let http = RoutingHTTPClient { request in
                switch request.url.path {
                case "/v2/user": return .json(#"{"user":{}}"#)
                case "/v2/teams": return .json(#"{"teams":[{"id":"team","limited":\#(limited)}]}"#)
                default: return .json(#"{"balance":"0","token_pass":null}"#)
                }
            }
            do {
                _ = try await VercelLogin(http: http).tokenPassTeam(accessToken: "token")
                XCTFail("signed in without a pass")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(limited ? "denied access" : "None of your Vercel teams"))
            }
        }
    }

    func testSigningInAgainReadsOnlyTheSavedTeamAfterTheDefaultChanges() async throws {
        let store = makeAccountStore()
        let extras = [VercelLogin.teamKey: "team_side", OAuthTokens.identityKey: "vercel:team_side"]
        let account = try store.add(kind: .vercel, label: "Work", credential: .oauth(.init(accessToken: "old", extras: extras)))
        let http = Self.signIn(passes: ["team_side": true, "team_acme": true], defaultTeam: "team_acme")
        let flow = AddAccountFlow(
            store: store, openURL: { _ in },
            login: { _, _, _, _ in VercelLogin(http: http) },
            replaceCredential: { credential, id in
                XCTAssertEqual(id, account.cardID)
                XCTAssertEqual(credential.signInIdentity, "vercel:team_side")
                _ = try await AccountProviderRuntime.forTesting(.vercel, credential: credential, http: http).refresh().get()
            },
            signingInAgainTo: account
        )
        flow.startSigningInAgain()
        try await waitUntil { !flow.isWorking }
        XCTAssertTrue(flow.isFinished, flow.errorMessage ?? "sign-in did not finish")
        XCTAssertEqual(http.requests.compactMap(\.url.query), ["teamId=team_side"])
        XCTAssertFalse(http.requests.contains { $0.url.path == "/v2/user" || $0.url.path == "/v2/teams" })
    }

    func testDefaultTeamOutsideTheScanOrMissingFromTheListIsPreferred() async throws {
        for id in ["team_24", "personal"] {
            let http = Self.teamScan(defaultTeam: id, pass: id)
            let team = try await VercelLogin(http: http).tokenPassTeam(accessToken: "token")
            XCTAssertEqual(team, VercelTeam(id: id, name: id == "personal" ? id : "Team 24"))
            XCTAssertEqual(http.requests.filter { $0.url.path == "/coding-agent/v1/credits" }.count, 4)
        }
    }

    func testLimitedDefaultTeamStaysExcluded() async throws {
        let http = Self.signIn(passes: ["team_saml": true, "team_side": true], defaultTeam: "team_saml")
        let team = try await VercelLogin(http: http).tokenPassTeam(accessToken: "token")
        XCTAssertEqual(team.id, "team_side")
        XCTAssertFalse(http.requests.contains { $0.url.query == "teamId=team_saml" })
    }

    func testTruncatedScanReportsTheLimitAndDoesNotCheckExtraTeams() async throws {
        let http = Self.teamScan(defaultTeam: "team_24", pass: "team_20")
        do {
            _ = try await VercelLogin(http: http).tokenPassTeam(accessToken: "token")
            XCTFail("found a pass outside the scan")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("only the first 20"))
        }
        let queries = http.requests.compactMap(\.url.query).filter { $0.hasPrefix("teamId=") }
        XCTAssertEqual(queries.count, 20)
        XCTAssertEqual(Set(queries), Set((1...19).map { "teamId=team_\($0)" } + ["teamId=team_24"]))
    }

    func testRefusalsSuggestAnAPIKeyAndTransientFailuresOfferRetry() async throws {
        for status in [401, 403, 404, 408, 429, 503] {
            let http = RoutingHTTPClient { request in
                switch request.url.path {
                case "/v2/teams": return .json(#"{"teams":[]}"#)
                case "/v2/user": return .json(#"{"user":{"defaultTeamId":"personal"}}"#)
                default: return .status(status)
                }
            }
            do {
                _ = try await VercelLogin(http: http).tokenPassTeam(accessToken: "token")
                XCTFail("accepted HTTP \(status)")
            } catch {
                let expected = [408, 429, 503].contains(status) ? "Try Again" : "API key"
                XCTAssertTrue(error.localizedDescription.contains(expected), "HTTP \(status): \(error)")
            }
        }
    }

    func testOnlyRefusalsSayDeniedAndOtherAnswersNeverHideALaterPass() async throws {
        let unchecked = "OpenUsage couldn’t check every Vercel team for a Token Pass. Click Try Again or use an AI Gateway API key."
        let denied = "Vercel denied access to one or more teams. Use an AI Gateway API key for your Token Pass team."
        for (status, message) in [(400, unchecked), (402, unchecked), (404, unchecked), (401, denied), (403, denied)] {
            for laterPass in [false, true] {
                let http = RoutingHTTPClient { request in
                    switch request.url.path {
                    case "/v2/teams": return .json(#"{"teams":[{"id":"first"},{"id":"later"}]}"#)
                    case "/v2/user": return .json(#"{"user":{}}"#)
                    default:
                        if request.url.query == "teamId=first" { return .status(status) }
                        return .json(laterPass ? fiveDollarPass : #"{"balance":"0","token_pass":null}"#)
                    }
                }
                do {
                    let team = try await VercelLogin(http: http).tokenPassTeam(accessToken: "token")
                    XCTAssertTrue(laterPass, "HTTP \(status) signed in without a pass")
                    XCTAssertEqual(team.id, "later", "HTTP \(status)")
                } catch {
                    XCTAssertFalse(laterPass, "HTTP \(status) hid the later team's pass")
                    XCTAssertEqual(error.localizedDescription, message, "HTTP \(status)")
                }
            }
        }
    }

    private static func teamScan(defaultTeam: String, pass: String) -> RoutingHTTPClient {
        let teams = (1...24).map { #"{"id":"team_\#($0)","name":"Team \#($0)"}"# }.joined(separator: ",")
        return RoutingHTTPClient { request in
            switch request.url.path {
            case "/v2/teams": return .json(#"{"teams":[\#(teams)]}"#)
            case "/v2/user": return .json(#"{"user":{"defaultTeamId":"\#(defaultTeam)"}}"#)
            default: return .json(request.url.query == "teamId=\(pass)" ? fiveDollarPass : #"{"balance":"0","token_pass":null}"#)
            }
        }
    }

    /// Vercel's sign-in endpoints, and a credits answer for each team: a pass, none, or a failure for nil.
    private static func signIn(passes: [String: Bool?], defaultTeam: String?) -> RoutingHTTPClient {
        RoutingHTTPClient { request in
            switch request.url.path {
            case "/login/oauth/device-authorization":
                return .json(#"{"device_code":"device","user_code":"ABCD-EFGH","verification_uri":"https://vercel.com/device","verification_uri_complete":"https://vercel.com/oauth/device?user_code=ABCD-EFGH","expires_in":600,"interval":5}"#)
            case "/login/oauth/token":
                return .json(#"{"access_token":"vercel-access","refresh_token":"vercel-refresh","expires_in":3600,"token_type":"Bearer","scope":"openid offline_access"}"#)
            case "/v2/teams":
                return .json(#"""
                {"teams":[{"id":"team_side","slug":"side","name":"Side Project"},{"id":"team_acme","slug":"acme","name":"Acme"},
                {"id":"team_saml","slug":"corp","name":"Corp","limited":true,"limitedBy":["scope"]},{"id":"team_none","slug":"none"}],
                "pagination":{"count":4,"next":null}}
                """#)
            case "/v2/user":
                return .json(defaultTeam.map { #"{"user":{"id":"user_1","defaultTeamId":"\#($0)"}}"# } ?? #"{"user":{"id":"user_1"}}"#)
            case "/coding-agent/v1/credits":
                let team = request.url.query?.replacingOccurrences(of: "teamId=", with: "") ?? ""
                guard let entry = passes[team], let hasPass = entry else { return .json("{}", status: 503) }
                return .json(hasPass ? fiveDollarPass : #"{"balance":"0","token_pass":null}"#)
            default:
                return .json("{}", status: 404)
            }
        }
    }
}
