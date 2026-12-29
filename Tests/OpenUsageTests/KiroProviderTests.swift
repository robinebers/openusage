import Foundation
import XCTest
@testable import OpenUsage

@MainActor
final class KiroProviderTests: XCTestCase {
    private nonisolated static let profileARN = "arn:aws:codewhisperer:us-east-1:123456789012:profile/TESTPROFILE1"
    private nonisolated static let reset = Date(timeIntervalSince1970: 1_798_761_600)
    private nonisolated static let bonusExpiry = Date(timeIntervalSince1970: 1_799_366_400)
    private nonisolated static let trialExpiry = Date(timeIntervalSince1970: 1_799_000_000)
    private nonisolated static let now = Date(timeIntervalSince1970: 1_798_000_000)

    /// A `GetUsageLimits` answer shaped like a Kiro Pro Google account's, with synthetic identity.
    private nonisolated static func usage(
        used: Double = 120.5, limit: Double = 1000, overage: Double = 0, overageStatus: String = "DISABLED",
        bonuses: String = #"[{"displayName":"Trial credits","currentUsage":40,"usageLimit":500,"expiresAt":1799366400,"status":"ACTIVE"},{"displayName":"Old promo","currentUsage":10,"usageLimit":10,"status":"EXPIRED"}]"#,
        trial: String = #"{"currentUsageWithPrecision":10.25,"usageLimitWithPrecision":100,"freeTrialExpiry":1799000000,"freeTrialStatus":"ACTIVE"}"#
    ) -> String {
        #"{"subscriptionInfo":{"subscriptionTitle":"KIRO PRO+","type":"Q_DEVELOPER_STANDALONE_PRO_PLUS"},"overageConfiguration":{"overageStatus":"\#(overageStatus)"},"userInfo":{"email":"kiro@example.com","userId":"user-123"},"usageBreakdownList":[{"resourceType":"CREDIT","currentUsage":121,"currentUsageWithPrecision":\#(used),"usageLimit":1000,"usageLimitWithPrecision":\#(limit),"currentOveragesWithPrecision":\#(overage),"overageCapWithPrecision":10000,"nextDateReset":1798761600,"bonuses":\#(bonuses),"freeTrialInfo":\#(trial)}]}"#
    }

    private func runtime(
        _ tokens: OAuthTokens = KiroProviderTests.social(),
        answer: @escaping @Sendable (HTTPRequest) -> HTTPResponse
    ) throws -> (AccountProviderRuntime, RoutingHTTPClient) {
        let http = RoutingHTTPClient { answer($0) }
        return (try .forTesting(.kiro, label: "kiro@example.com", credential: .oauth(tokens), http: http, now: { Self.now }), http)
    }

    private nonisolated static func social(accessToken: String = "kiro-access", expiresAt: Date? = nil) -> OAuthTokens {
        OAuthTokens(accessToken: accessToken, refreshToken: "kiro-refresh", expiresAt: expiresAt, extras: [
            KiroLogin.signInKey: KiroSignIn.google.rawValue, KiroLogin.profileKey: profileARN
        ])
    }

    func testReadsPlanCreditsEachBonusGrantAndThePlanFromTheProfilesRegion() async throws {
        let (runtime, http) = try runtime { _ in .json(Self.usage()) }

        let snapshot = try await runtime.refresh().get()

        XCTAssertEqual(snapshot.plan, "Kiro Pro+")
        XCTAssertEqual(snapshot.lines, [
            .progress(label: "Credits", used: 120.5, limit: 1000, format: .count(suffix: "credits"), resetsAt: Self.reset),
            .progress(label: "Bonus 1", used: 40, limit: 500, format: .count(suffix: "credits"), resetsAt: Self.bonusExpiry),
            .progress(label: "Bonus 2", used: 10.25, limit: 100, format: .count(suffix: "credits"), resetsAt: Self.trialExpiry)
        ], "an expired grant has no row, and overage stays hidden while it's off")
        XCTAssertEqual(snapshot.lineTitles, ["Bonus 1": "Trial credits", "Bonus 2": "Free Trial Credits"])
        XCTAssertEqual(snapshot.reserveBackedLines, ["Credits"])
        let request = try XCTUnwrap(http.requests.first)
        XCTAssertEqual(http.requests.count, 1)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.absoluteString, "https://management.us-east-1.kiro.dev/")
        XCTAssertEqual(request.headers["X-Amz-Target"], "AmazonCodeWhispererService.GetUsageLimits")
        XCTAssertEqual(request.headers["Content-Type"], "application/x-amz-json-1.0")
        XCTAssertEqual(request.headers["Authorization"], "Bearer kiro-access")
        XCTAssertEqual(request.jsonBody as? [String: String], [
            "origin": "KIRO_CLI", "profileArn": Self.profileARN, "resourceType": "AGENTIC_REQUEST"
        ], "a refresh doesn't ask for the email")
        XCTAssertEqual(runtime.widgetDescriptors.map(\.key), ["credits", "bonus1", "bonus2", "bonus3", "bonus4", "bonus5", "bonus6", "extra"])
    }

    func testOverageShowsAgainstItsCapAndLeavesThePlanAtItsLimit() async throws {
        let (runtime, _) = try runtime { _ in
            .json(Self.usage(used: 1012.5, overage: 12.5, overageStatus: "ENABLED", bonuses: "[]", trial: "null"))
        }

        let lines = try await runtime.refresh().get().lines

        XCTAssertEqual(lines, [
            .progress(label: "Credits", used: 1000, limit: 1000, format: .count(suffix: "credits"), resetsAt: Self.reset),
            .progress(label: "Extra Credits", used: 12.5, limit: 10000, format: .count(suffix: "credits"), resetsAt: Self.reset)
        ])
    }

    /// A real Kiro Pro answer's grants, with codes removed: each grant gets its own row in Kiro's order, a used-up
    /// one included and an expired one left out.
    func testEachGrantHasItsOwnRowAndAnExpiredOneHasNone() throws {
        let bonuses = "[" + [
            #"{"displayName":"kiroween-20-26","currentUsage":4000.0,"usageLimit":4000.0,"expiresAt":1798790400.0,"status":"EXHAUSTED"}"#,
            #"{"displayName":"Kiro holiday credits","currentUsage":3049.81,"usageLimit":10000.0,"expiresAt":1801439999.0,"status":"ACTIVE"}"#,
            #"{"displayName":"Kiro re:Invent bonus credits","currentUsage":31.66,"usageLimit":10000.0,"expiresAt":1801440000.0,"status":"ACTIVE"}"#,
            #"{"displayName":"Lapsed","currentUsage":1,"usageLimit":50,"expiresAt":1797000000.0,"status":"ACTIVE"}"#,
            #"{"displayName":"Old","currentUsage":1,"usageLimit":50,"expiresAt":1801440000.0,"status":"EXPIRED"}"#
        ].joined(separator: ",") + "]"
        let usage = try KiroUsageMapper.map(Data(Self.usage(used: 992, limit: 992, bonuses: bonuses, trial: "null").utf8), now: Self.now)

        let format = ProgressFormat.count(suffix: "credits")
        XCTAssertEqual(usage.lines.dropFirst(), [
            .progress(label: "Bonus 1", used: 4000, limit: 4000, format: format, resetsAt: Date(timeIntervalSince1970: 1_798_790_400)),
            .progress(label: "Bonus 2", used: 3049.81, limit: 10000, format: format, resetsAt: Date(timeIntervalSince1970: 1_801_439_999)),
            .progress(label: "Bonus 3", used: 31.66, limit: 10000, format: format, resetsAt: Date(timeIntervalSince1970: 1_801_440_000))
        ])
        XCTAssertEqual(usage.lineTitles, [
            "Bonus 1": "kiroween-20-26", "Bonus 2": "Kiro holiday credits", "Bonus 3": "Kiro re:Invent bonus credits"
        ])
    }

    func testUsedUpPlanCreditsAreNotUsedUpWhileABonusGrantHasCreditsLeft() async throws {
        let spent = #"[{"displayName":"Spent","currentUsage":50,"usageLimit":50,"expiresAt":1801440000.0,"status":"EXHAUSTED"}]"#
        let left = #"[{"displayName":"Left","currentUsage":5,"usageLimit":50,"expiresAt":1801440000.0,"status":"ACTIVE"}]"#
        for (bonuses, backed) in [(left, true), (spent, false), ("[]", false)] {
            let (runtime, _) = try runtime { _ in .json(Self.usage(used: 1000, limit: 1000, bonuses: bonuses, trial: "null")) }
            let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults(), now: { Self.now })
            await store.refreshAll()

            let descriptor = try XCTUnwrap(runtime.widgetDescriptors.first { $0.key == "credits" })
            let credits = store.data(for: descriptor)
            XCTAssertEqual(credits.drawsOnReserve, backed, bonuses)
            XCTAssertEqual(credits.isSpent, !backed, bonuses)
            XCTAssertEqual(credits.severity, backed ? .normal : .critical, bonuses)
        }
    }

    func testAddOnPacksAreTheExtraUsageAndKeepThePlanFromCountingAsUsedUp() throws {
        func answer(addOns: String = "", legacy: String = "[]") -> Data {
            var body = Self.usage(used: 1000, limit: 1000, overageStatus: "ENABLED", bonuses: "[]", trial: "null")
            let metadata = addOns.isEmpty ? "" : #","addOnMetadata":{"addOns":\#(addOns)}"#
            body = body.replacingOccurrences(of: #""bonuses":[]"#, with: #""bonuses":[],"overageCredits":\#(legacy)\#(metadata)"#)
            return Data(body.utf8)
        }
        let packs = #"[{"currentUsageWithPrecision":125,"usageLimitWithPrecision":125,"expiresAt":1820000000},{"currentUsage":10,"usageLimit":625,"expiresAt":1810000000},{"currentUsage":1,"usageLimit":125,"expiresAt":1797000000}]"#

        let current = try KiroUsageMapper.map(answer(addOns: packs, legacy: packs), now: Self.now)
        XCTAssertEqual(current.lines.last, .progress(
            label: "Extra Credits", used: 135, limit: 750, format: .count(suffix: "credits"), resetsAt: Date(timeIntervalSince1970: 1_810_000_000)
        ), "the current list wins over the older one listing the same packs, and an expired pack is left out")
        XCTAssertEqual(current.reserveBackedLines, ["Credits"])

        let legacy = try KiroUsageMapper.map(answer(legacy: packs), now: Self.now)
        XCTAssertEqual(legacy.lines.last, current.lines.last, "the older list stands in when the current one is empty")

        let overage = try KiroUsageMapper.map(answer(), now: Self.now)
        XCTAssertEqual(overage.lines.last, .progress(label: "Extra Credits", used: 0, limit: 10000, format: .count(suffix: "credits"), resetsAt: Self.reset))
        XCTAssertEqual(overage.reserveBackedLines, [], "billed overage costs money, so the plan still counts as used up")
    }

    func testAPooledPlanWithNoLimitShowsTheCreditsUsed() throws {
        let usage = try KiroUsageMapper.map(Data(Self.usage(used: 42, limit: 0, bonuses: "[]", trial: "null").utf8))

        XCTAssertEqual(usage.lines, [.values(label: "Credits", values: [MetricValue(number: 42, kind: .count, label: "used")])])
    }

    func testAnAnswerWithoutCreditsSaysSoAndAMalformedOneIsInvalid() {
        XCTAssertThrowsError(try KiroUsageMapper.map(Data(#"{"usageBreakdownList":[{"resourceType":"VIBE"}]}"#.utf8))) {
            XCTAssertEqual($0 as? ProviderError, .unavailable("Kiro reported no credits for this account."))
        }
        for body in [#"{"usageBreakdownList":"nope"}"#, "not json", #"{"usageBreakdownList":[{"resourceType":"CREDIT","currentUsage":-1,"usageLimit":50}]}"#] {
            XCTAssertThrowsError(try KiroUsageMapper.map(Data(body.utf8)), body) {
                XCTAssertEqual($0 as? ProviderError, .invalidResponse, body)
            }
        }
    }

    func testAProfileOutsideKiroIsNeverSentTheSignIn() async throws {
        for arn in ["arn:aws:codewhisperer:evil.example.com/x:123456789012:profile/ABC", "arn:aws:iam::123456789012:role/x", "nonsense"] {
            var tokens = Self.social()
            tokens.extras[KiroLogin.profileKey] = arn
            let (runtime, http) = try runtime(tokens) { _ in .json(Self.usage()) }

            let failure = await runtime.refresh()

            XCTAssertEqual(failure.failure?.message, "Kiro sign-in expired. Sign in again to keep reading usage.", arn)
            XCTAssertTrue(http.requests.isEmpty, arn)
        }
        XCTAssertEqual(KiroUsageClient.region(ofProfile: "arn:aws:codewhisperer:eu-central-1:123456789012:profile/ABC_def-1"), "eu-central-1")
    }

    func testARefusedTokenIsRenewedAtKirosAuthServiceAndTheReadRetried() async throws {
        let (runtime, http) = try runtime { request in
            if request.url.path() == "/refreshToken" {
                return .json(#"{"accessToken":"kiro-renewed","refreshToken":"kiro-refresh-2","expiresIn":3600}"#)
            }
            return request.headers["Authorization"] == "Bearer kiro-renewed"
                ? .json(Self.usage())
                : .json(#"{"__type":"com.amazon.aws.codewhisperer#AccessDeniedException"}"#, status: 403)
        }

        _ = try await runtime.refresh().get()

        XCTAssertEqual(http.requests.map { $0.url.host() }, ["management.us-east-1.kiro.dev", "prod.us-east-1.auth.desktop.kiro.dev", "management.us-east-1.kiro.dev"])
        XCTAssertEqual(http.requests[1].jsonBody as? [String: String], ["refreshToken": "kiro-refresh"])
        guard case .oauth(let stored)? = try runtime.vault.load(runtime.account.id) else { return XCTFail("no stored sign-in") }
        XCTAssertEqual(stored.accessToken, "kiro-renewed")
        XCTAssertEqual(stored.refreshToken, "kiro-refresh-2")
        XCTAssertEqual(stored.expiresAt, Self.now.addingTimeInterval(3600))
        XCTAssertEqual(stored.extras[KiroLogin.profileKey], Self.profileARN, "a renewal keeps the profile")
    }

    func testABuilderIDSignInRenewsAtAWSUnderItsOwnClientBeforeItExpires() async throws {
        let tokens = OAuthTokens(accessToken: "aws-old", refreshToken: "aws-refresh", expiresAt: Self.now.addingTimeInterval(60), extras: [
            KiroLogin.signInKey: KiroSignIn.builderID.rawValue, KiroLogin.profileKey: KiroLogin.builderIDProfileARN,
            KiroLogin.clientIDKey: "client-1", KiroLogin.clientSecretKey: "secret-1"
        ])
        let (runtime, http) = try runtime(tokens) { request in
            request.url.host == "oidc.us-east-1.amazonaws.com"
                ? .json(#"{"accessToken":"aws-new","expiresIn":3600,"tokenType":"Bearer"}"#)
                : .json(Self.usage())
        }

        _ = try await runtime.refresh().get()

        let renewal = try XCTUnwrap(http.requests.first)
        XCTAssertEqual(renewal.url.absoluteString, "https://oidc.us-east-1.amazonaws.com/token")
        XCTAssertEqual(renewal.jsonBody as? [String: String], [
            "clientId": "client-1", "clientSecret": "secret-1", "grantType": "refresh_token", "refreshToken": "aws-refresh"
        ])
        XCTAssertEqual(http.requests.last?.headers["Authorization"], "Bearer aws-new")
        guard case .oauth(let stored)? = try runtime.vault.load(runtime.account.id) else { return XCTFail("no stored sign-in") }
        XCTAssertEqual(stored.refreshToken, "aws-refresh", "AWS keeps the refresh token when it sends none")
    }

    func testARefusedRenewalIsAnExpiredSignIn() async throws {
        let (runtime, _) = try runtime { request in
            request.url.path() == "/refreshToken"
                ? .json(#"{"message":"Bad credentials"}"#, status: 401)
                : .json(#"{"message":"The bearer token included in the request is invalid."}"#, status: 403)
        }

        let failure = await runtime.refresh()

        XCTAssertEqual(failure.failure?.message, "Kiro sign-in expired. Sign in again to keep reading usage.")
    }

    func testAGitHubSignInUsesKirosDeviceFlowAndIsNamedByTheUsageRead() async throws {
        let http = RoutingHTTPClient { request in
            switch request.url.path() {
            case "/oauth/device/authorization":
                .json(#"{"deviceCode":"device-1","userCode":"ABCD-EFGH","verificationUri":"https://app.kiro.dev/account/device","verificationUriComplete":"https://app.kiro.dev/account/device?user_code=ABCD-EFGH&login_provider=Github","expiresInMilliseconds":300000,"intervalInMilliseconds":5000}"#)
            case "/oauth/device/poll":
                .json(#"{"accessToken":"kiro-access","refreshToken":"kiro-refresh","profileArn":"\#(Self.profileARN)","status":"complete"}"#)
            default:
                .json(Self.usage())
            }
        }
        let prompts = PromptRecorder()

        let result = try await KiroLogin(signIn: .github, http: http).login(prompt: { await prompts.record($0) }, pastedCode: AsyncStream { $0.finish() })

        XCTAssertEqual(result.label, "kiro@example.com")
        XCTAssertEqual(result.credential, .oauth(OAuthTokens(accessToken: "kiro-access", refreshToken: "kiro-refresh", extras: [
            KiroLogin.signInKey: "github", KiroLogin.profileKey: Self.profileARN, OAuthTokens.identityKey: "kiro:user-123"
        ])))
        XCTAssertEqual(http.requests.first?.jsonBody as? [String: String], ["clientId": "Kiro-CLI", "loginProvider": "Github"])
        XCTAssertEqual(http.requests[1].jsonBody as? [String: String], ["clientId": "Kiro-CLI", "deviceCode": "device-1"])
        XCTAssertEqual(http.requests.last?.url.absoluteString, "https://management.us-east-1.kiro.dev/")
        XCTAssertEqual(http.requests.last?.jsonBody?["isEmailRequired"] as? Bool, true, "the sign-in asks Kiro for the email")
        guard case .deviceCode(let code, let url)? = await prompts.first else { return XCTFail("no device code shown") }
        XCTAssertEqual(code, "ABCD-EFGH")
        XCTAssertEqual(url.absoluteString, "https://app.kiro.dev/account/device?user_code=ABCD-EFGH&login_provider=Github")
    }

    func testASocialSignInWithoutAProfileTakesTheFirstOneItsAccountLists() async throws {
        let euProfile = "arn:aws:codewhisperer:eu-central-1:123456789012:profile/EUPROFILE"
        let http = Self.socialWithoutProfile(listed: #"[{"arn":"\#(euProfile)","profileName":"Work"}]"#)
        let result = try await KiroLogin(signIn: .google, http: http).login(prompt: { _ in }, pastedCode: AsyncStream { $0.finish() })

        guard case .oauth(let tokens) = result.credential else { return XCTFail("not a sign-in") }
        XCTAssertEqual(tokens.extras[KiroLogin.profileKey], euProfile)
        XCTAssertEqual(result.credential.identity, "kiro:user-123:\(euProfile)")
        XCTAssertEqual(http.requests.last?.url.absoluteString, "https://management.eu-central-1.kiro.dev/", "usage is read in the profile's region")
    }

    func testASocialSignInWithoutAnyListedProfileUsesTheDefaultProfile() async throws {
        let http = Self.socialWithoutProfile(listed: "[]")
        let result = try await KiroLogin(signIn: .google, http: http).login(prompt: { _ in }, pastedCode: AsyncStream { $0.finish() })

        XCTAssertEqual(http.requests.last?.jsonBody?["profileArn"] as? String, KiroLogin.socialProfileARN)
        XCTAssertEqual(result.credential.identity, "kiro:user-123:\(KiroLogin.socialProfileARN)")
    }

    private nonisolated static func socialWithoutProfile(listed: String) -> RoutingHTTPClient {
        RoutingHTTPClient { request in
            let listsProfiles = request.headers["X-Amz-Target"] == KiroUsageClient.profilesTarget
            switch request.url.path() {
            case "/oauth/device/authorization":
                return .json(#"{"deviceCode":"d","userCode":"U","verificationUri":"https://app.kiro.dev/account/device","expiresInMilliseconds":300000,"intervalInMilliseconds":1000}"#)
            case "/oauth/device/poll":
                return .json(#"{"accessToken":"a","refreshToken":"r","profileArn":null,"status":"complete"}"#)
            default:
                guard listsProfiles else { return .json(Self.usage()) }
                return request.url.host() == "management.eu-central-1.kiro.dev"
                    ? .json(#"{"profiles":\#(listed)}"#)
                    : .json(#"{"profiles":[]}"#)
            }
        }
    }

    func testABuilderIDSignInRegistersOpenUsageAndKeepsItsClientForRenewals() async throws {
        let http = RoutingHTTPClient { request in
            switch request.url.path() {
            case "/client/register": .json(#"{"clientId":"client-1","clientSecret":"secret-1","clientSecretExpiresAt":1806261675}"#)
            case "/device_authorization":
                .json(#"{"deviceCode":"device-1","userCode":"WXYZ-1234","verificationUri":"https://view.awsapps.com/start/#/device","verificationUriComplete":"https://view.awsapps.com/start/#/device?user_code=WXYZ-1234","expiresIn":600,"interval":1}"#)
            case "/token": .json(#"{"accessToken":"aws-access","refreshToken":"aws-refresh","expiresIn":3600,"tokenType":"Bearer"}"#)
            default: .json(Self.usage())
            }
        }

        let result = try await KiroLogin(signIn: .builderID, http: http).login(prompt: { _ in }, pastedCode: AsyncStream { $0.finish() })

        let registration = try XCTUnwrap(http.requests.first?.jsonBody)
        XCTAssertEqual(registration["clientName"] as? String, "OpenUsage")
        XCTAssertEqual(registration["scopes"] as? [String], KiroLogin.scopes)
        XCTAssertEqual(http.requests[1].jsonBody as? [String: String], [
            "clientId": "client-1", "clientSecret": "secret-1", "startUrl": "https://view.awsapps.com/start"
        ])
        guard case .oauth(let tokens) = result.credential else { return XCTFail("not a sign-in") }
        XCTAssertEqual(tokens.accessToken, "aws-access")
        XCTAssertEqual(tokens.extras, [
            KiroLogin.signInKey: "builderID", KiroLogin.profileKey: KiroLogin.builderIDProfileARN,
            KiroLogin.clientIDKey: "client-1", KiroLogin.clientSecretKey: "secret-1", KiroLogin.oidcRegionKey: "us-east-1",
            OAuthTokens.identityKey: "kiro:user-123"
        ])
    }

    func testASignInWhoseUsageReadFailsIsNotAdded() async throws {
        let http = RoutingHTTPClient { request in
            switch request.url.path() {
            case "/oauth/device/authorization":
                .json(#"{"deviceCode":"d","userCode":"U","verificationUri":"https://app.kiro.dev/account/device","expiresInMilliseconds":300000,"intervalInMilliseconds":1000}"#)
            case "/oauth/device/poll": .json(#"{"accessToken":"a","refreshToken":"r","profileArn":"\#(Self.profileARN)"}"#)
            default: .json(#"{"message":"denied"}"#, status: 403)
            }
        }

        do {
            _ = try await KiroLogin(http: http).login(prompt: { _ in }, pastedCode: AsyncStream { $0.finish() })
            XCTFail("the sign-in was added")
        } catch {
            XCTAssertEqual(error.localizedDescription, LoginError.requestFailed(403).localizedDescription)
        }
    }

    func testKiroAsksHowToSignInFirstAndSignsInThatWay() async throws {
        let store = makeAccountStore()
        let http = RoutingHTTPClient { request in
            switch request.url.path() {
            case "/oauth/device/authorization":
                .json(#"{"deviceCode":"d","userCode":"U","verificationUri":"https://app.kiro.dev/account/device","expiresInMilliseconds":300000,"intervalInMilliseconds":1000}"#)
            case "/oauth/device/poll": .json(#"{"accessToken":"a","refreshToken":"r","profileArn":"\#(Self.profileARN)"}"#)
            default: .json(Self.usage())
            }
        }
        let flow = AddAccountFlow(store: store, openURL: { _ in }) { _, _, _, _ in KiroLogin(http: http) }

        flow.choose(.kiro)
        XCTAssertTrue(flow.isChoosingKiroSignIn)
        XCTAssertFalse(flow.isWorking, "nothing starts before the choice")

        flow.choose(KiroSignIn.github)
        try await waitUntil { flow.isFinished }

        XCTAssertEqual(http.requests.first?.jsonBody?["loginProvider"] as? String, "Github")
        XCTAssertEqual(store.accounts.map(\.label), ["kiro@example.com"])
        XCTAssertEqual(store.accounts.map(\.kind), [.kiro])
    }
}

private actor PromptRecorder {
    private(set) var prompts: [LoginPrompt] = []
    var first: LoginPrompt? { prompts.first }
    func record(_ prompt: LoginPrompt) { prompts.append(prompt) }
}
