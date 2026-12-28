import Foundation
import XCTest
@testable import OpenUsage

@MainActor
final class KiroOrganizationTests: XCTestCase {
    private nonisolated static let workProfile = "arn:aws:codewhisperer:us-east-1:123456789012:profile/WORKPROFILE"
    private nonisolated static let euProfile = "arn:aws:codewhisperer:eu-central-1:123456789012:profile/EUPROFILE"
    private nonisolated static let usage = #"{"subscriptionInfo":{"subscriptionTitle":"KIRO PRO"},"userInfo":{"email":"dev@example.com","userId":"idc-user"},"usageBreakdownList":[{"resourceType":"CREDIT","currentUsage":5,"usageLimit":1000,"nextDateReset":1798761600}]}"#

    /// An Identity Center in eu-west-1 whose account lists `profiles` in us-east-1 and none in eu-central-1.
    private nonisolated static func organization(profiles: String) -> RoutingHTTPClient {
        RoutingHTTPClient { request in
            switch (request.url.host() ?? "", request.url.path()) {
            case ("oidc.eu-west-1.amazonaws.com", "/client/register"):
                return .json(#"{"clientId":"client-1","clientSecret":"secret-1"}"#)
            case ("oidc.eu-west-1.amazonaws.com", "/device_authorization"):
                return .json(#"{"deviceCode":"device-1","userCode":"ABCD-1234","verificationUriComplete":"https://acme.awsapps.com/start/#/device?user_code=ABCD-1234","expiresIn":600,"interval":1}"#)
            case ("oidc.eu-west-1.amazonaws.com", "/token"):
                return .json(#"{"accessToken":"idc-access","refreshToken":"idc-refresh","expiresIn":3600}"#)
            case ("management.us-east-1.kiro.dev", _) where request.headers["X-Amz-Target"] == KiroUsageClient.profilesTarget:
                return .json(#"{"profiles":\#(profiles)}"#)
            case ("management.eu-central-1.kiro.dev", _) where request.headers["X-Amz-Target"] == KiroUsageClient.profilesTarget:
                return .json(#"{"profiles":[]}"#)
            default:
                return .json(usage)
            }
        }
    }

    private let acme = try! KiroOrganization.parse(startURL: "https://acme.awsapps.com/start", region: "eu-west-1")

    func testAnOrganizationSignsInAtItsOwnIdentityCenterAndKeepsWhatRenewalNeeds() async throws {
        let http = Self.organization(profiles: #"[{"arn":"\#(Self.workProfile)","profileName":"Acme"}]"#)

        let result = try await KiroLogin(signIn: .identityCenter, organization: acme, http: http)
            .login(prompt: { _ in }, pastedCode: AsyncStream { $0.finish() })

        XCTAssertEqual(result.label, "dev@example.com")
        XCTAssertEqual(http.requests[1].jsonBody as? [String: String], [
            "clientId": "client-1", "clientSecret": "secret-1", "startUrl": "https://acme.awsapps.com/start"
        ])
        guard case .oauth(let tokens) = result.credential else { return XCTFail("not a sign-in") }
        XCTAssertEqual(tokens.extras, [
            KiroLogin.signInKey: "identityCenter", KiroLogin.profileKey: Self.workProfile,
            KiroLogin.clientIDKey: "client-1", KiroLogin.clientSecretKey: "secret-1",
            KiroLogin.oidcRegionKey: "eu-west-1", KiroLogin.startURLKey: "https://acme.awsapps.com/start",
            OAuthTokens.identityKey: "kiro:idc-user"
        ], "one profile is taken without asking")
    }

    func testAnOrganizationWithSeveralProfilesAsksWhichOneToRead() async throws {
        let http = Self.organization(profiles: #"[{"arn":"\#(Self.workProfile)","profileName":"Acme"},{"arn":"\#(Self.euProfile)"}]"#)
        let shown = Shown()

        let result = try await KiroLogin(signIn: .identityCenter, organization: acme, http: http).login(
            prompt: { await shown.record($0) },
            pastedCode: AsyncStream { $0.yield("1"); $0.finish() }
        )

        let choice = await shown.prompts.last
        guard case .choice(let options)? = choice else { return XCTFail("no profile choice shown") }
        XCTAssertEqual(options, ["Acme", "EUPROFILE"], "an unnamed profile shows its id, not the company's AWS account")
        guard case .oauth(let tokens) = result.credential else { return XCTFail("not a sign-in") }
        XCTAssertEqual(tokens.extras[KiroLogin.profileKey], Self.euProfile)
        XCTAssertEqual(http.requests.last?.url.host(), "management.eu-central-1.kiro.dev", "usage is read in the chosen profile's region")
    }

    func testAnOrganizationWithoutAKiroProfileSaysSo() async throws {
        do {
            _ = try await KiroLogin(signIn: .identityCenter, organization: acme, http: Self.organization(profiles: "[]"))
                .login(prompt: { _ in }, pastedCode: AsyncStream { $0.finish() })
            XCTFail("the sign-in was added")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Your organization has no Kiro profile for this account. Ask your administrator for a Kiro subscription.")
        }
    }

    func testARefusedStartURLSaysToCheckIt() async throws {
        let http = RoutingHTTPClient { request in
            request.url.path() == "/client/register"
                ? .json(#"{"clientId":"c","clientSecret":"s"}"#)
                : .json(#"{"error":"invalid_request"}"#, status: 400)
        }
        do {
            _ = try await KiroLogin(signIn: .identityCenter, organization: acme, http: http).login(prompt: { _ in }, pastedCode: AsyncStream { $0.finish() })
            XCTFail("the sign-in was added")
        } catch {
            XCTAssertEqual(error.localizedDescription, "AWS didn’t accept that start URL and region. Check them with your administrator.")
        }
    }

    func testAnOrganizationRenewsAtItsOwnRegion() async throws {
        let http = RoutingHTTPClient { _ in .json(#"{"accessToken":"renewed","expiresIn":3600}"#) }
        let extras = [
            KiroLogin.signInKey: "identityCenter", KiroLogin.clientIDKey: "client-1",
            KiroLogin.clientSecretKey: "secret-1", KiroLogin.oidcRegionKey: "eu-west-1"
        ]

        let grant = try await KiroLogin.refresh("idc-refresh", extras: extras, http: http, now: Date(timeIntervalSince1970: 1_798_000_000))

        XCTAssertEqual(http.requests.first?.url.absoluteString, "https://oidc.eu-west-1.amazonaws.com/token")
        XCTAssertEqual(grant.accessToken, "renewed")
    }

    func testTheStartURLAndRegionAreCheckedBeforeAnythingIsSent() throws {
        XCTAssertEqual(try KiroOrganization.parse(startURL: " https://acme.awsapps.com/start ", region: " ").region, "us-east-1")
        for (url, region) in [
            ("http://acme.awsapps.com/start", "us-east-1"), ("acme", "us-east-1"), ("https://user:pw@acme.awsapps.com/start", "us-east-1"),
            ("https://acme.awsapps.com/start", "us-gov-west-1"), ("https://acme.awsapps.com/start", "cn-north-1"),
            ("https://acme.awsapps.com/start", "evil.example.com/x")
        ] {
            XCTAssertThrowsError(try KiroOrganization.parse(startURL: url, region: region), "\(url) \(region)")
        }
    }

    func testTheFlowAsksForTheOrganizationThenItsProfile() async throws {
        let store = makeAccountStore()
        let http = Self.organization(profiles: #"[{"arn":"\#(Self.workProfile)","profileName":"Acme"},{"arn":"\#(Self.euProfile)","profileName":"Acme EU"}]"#)
        let flow = AddAccountFlow(store: store, openURL: { _ in }) { _, _, _, _ in KiroLogin(http: http) }

        flow.choose(.kiro)
        flow.choose(KiroSignIn.identityCenter)
        XCTAssertTrue(flow.isEnteringKiroOrganization)
        XCTAssertFalse(flow.isWorking)

        flow.kiroStartURL = "acme"
        flow.continueToKiroOrganization()
        XCTAssertEqual(flow.errorMessage, String(localized: KiroOrganization.invalidStartURLMessage))
        XCTAssertTrue(http.requests.isEmpty, "nothing is sent for a start URL that isn't one")

        flow.kiroStartURL = "https://acme.awsapps.com/start"
        flow.kiroRegion = "eu-west-1"
        flow.continueToKiroOrganization()
        try await waitUntil { flow.isChoosingProfile }
        flow.submitChoice(1)
        try await waitUntil { flow.isFinished }

        guard case .oauth(let tokens)? = try store.credential(for: try XCTUnwrap(store.accounts.first).id) else { return XCTFail("no sign-in") }
        XCTAssertEqual(tokens.extras[KiroLogin.profileKey], Self.euProfile)
    }
}

private actor Shown {
    private(set) var prompts: [LoginPrompt] = []
    func record(_ prompt: LoginPrompt) { prompts.append(prompt) }
}
