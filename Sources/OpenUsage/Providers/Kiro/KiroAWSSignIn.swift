import Foundation

/// Where an AWS sign-in goes: AWS Builder ID's public portal, or a company's IAM Identity Center, named by its
/// start URL and the region it runs in.
struct KiroOrganization: Hashable, Sendable {
    static let builderID = KiroOrganization(startURL: URL(string: "https://view.awsapps.com/start")!, region: "us-east-1")
    static let invalidStartURLMessage: LocalizedStringResource = "Enter your organization’s start URL, such as https://your-company.awsapps.com/start."
    static let invalidRegionMessage: LocalizedStringResource = "Enter the AWS region your organization signs in through, such as us-east-1."

    let startURL: URL
    let region: String

    var isBuilderID: Bool { self == Self.builderID }

    /// What the user typed. A blank region is us-east-1, Identity Center's usual home. Only commercial AWS
    /// regions sign in to Kiro, so AWS GovCloud and China are refused.
    static func parse(startURL text: String, region regionText: String) throws -> KiroOrganization {
        guard let url = URL(string: text.trimmed), url.scheme?.lowercased() == "https", let host = url.host(), !host.isEmpty,
              url.user == nil, url.password == nil else {
            throw LoginError.failed(invalidStartURLMessage)
        }
        let region = regionText.trimmed.lowercased().nilIfEmpty ?? builderID.region
        guard oidcURL(region: region) != nil else { throw LoginError.failed(invalidRegionMessage) }
        return KiroOrganization(startURL: url, region: region)
    }

    static func oidcURL(region: String) -> URL? {
        guard region.wholeMatch(of: #/[a-z]{2}(-[a-z]+)+-[0-9]/#) != nil, !region.hasPrefix("us-gov-"), !region.hasPrefix("cn-") else {
            return nil
        }
        return URL(string: "https://oidc.\(region).amazonaws.com")
    }
}

extension KiroLogin {
    /// The scopes the Kiro CLI asks for. Kiro documents no narrower set that still reads usage.
    static let scopes = ["codewhisperer:completions", "codewhisperer:analysis", "codewhisperer:conversations"]
    /// The profile every Builder ID account uses; Kiro refuses a usage read that names none.
    static let builderIDProfileARN = "arn:aws:codewhisperer:us-east-1:638616132270:profile/AAAACCCCXXXX"

    /// AWS's device sign-in: register a client, show the code, and poll; a pending poll answers 400 with an
    /// `error`. An organization's account then picks the Kiro profile it reads, asking when it has several.
    func awsDevice(
        _ organization: KiroOrganization, prompt: @Sendable (LoginPrompt) async -> Void, pastedCode: AsyncStream<String>
    ) async throws -> OAuthTokens {
        guard let oidcURL = KiroOrganization.oidcURL(region: organization.region) else { throw LoginError.failed(KiroOrganization.invalidRegionMessage) }
        let client = try await http.post(
            oidcURL.appending(path: "client/register"),
            json: ["clientName": "OpenUsage", "clientType": "public", "scopes": Self.scopes]
        ).decoded(OIDCClient.self)
        let deviceResponse = try await http.post(
            oidcURL.appending(path: "device_authorization"),
            json: ["clientId": client.clientID, "clientSecret": client.clientSecret, "startUrl": organization.startURL.absoluteString]
        )
        if !organization.isBuilderID, !deviceResponse.isSuccess {
            AppLog.warn(LogTag.auth("kiro"), "organization device sign-in start failed with HTTP \(deviceResponse.statusCode)")
            throw LoginError.failed("AWS didn’t accept that start URL and region. Check them with your administrator.")
        }
        let device = try deviceResponse.decoded(OIDCDeviceCode.self)
        guard let url = Self.verificationURL(device.verificationURIComplete ?? device.verificationURI) else {
            throw LoginError.invalidResponse
        }
        await prompt(.deviceCode(userCode: device.userCode, verificationURL: url))
        let name = organization.isBuilderID ? "AWS Builder ID" : "AWS IAM Identity Center"
        let token: KiroToken = try await DeviceCodePoller.poll(interval: device.interval ?? 5, expiresIn: device.expiresIn) { [http] in
            let response = try await http.post(oidcURL.appending(path: "token"), json: [
                "clientId": client.clientID,
                "clientSecret": client.clientSecret,
                "deviceCode": device.deviceCode,
                "grantType": "urn:ietf:params:oauth:grant-type:device_code"
            ])
            if response.isSuccess, let token = try? JSONDecoder().decode(KiroToken.self, from: response.body) {
                return .complete(token)
            }
            switch OAuthTokenResponse.errorCode(response.body) {
            case "authorization_pending": return .pending
            case "slow_down": return .slowDown
            case "expired_token": return .failed("\(name) device sign-in expired.")
            case "access_denied": return .failed("\(name) device sign-in was denied.")
            default: return .failed("\(name) device sign-in failed.")
            }
        }
        var extras = [
            Self.signInKey: organization.isBuilderID ? KiroSignIn.builderID.rawValue : KiroSignIn.identityCenter.rawValue,
            Self.clientIDKey: client.clientID,
            Self.clientSecretKey: client.clientSecret,
            Self.oidcRegionKey: organization.region
        ]
        if organization.isBuilderID {
            extras[Self.profileKey] = Self.builderIDProfileARN
        } else {
            extras[Self.startURLKey] = organization.startURL.absoluteString
            extras[Self.profileKey] = try await chosenProfile(accessToken: token.accessToken, prompt: prompt, pastedCode: pastedCode)
        }
        return token.tokens(now: Date(), extras: extras)
    }

    /// The organization's one Kiro profile, or the one the user picks when it has several.
    private func chosenProfile(
        accessToken: String, prompt: @Sendable (LoginPrompt) async -> Void, pastedCode: AsyncStream<String>
    ) async throws -> String {
        let profiles = try await listedProfiles(accessToken: accessToken)
        guard let first = profiles.first else {
            throw LoginError.failed("Your organization has no Kiro profile for this account. Ask your administrator for a Kiro subscription.")
        }
        guard profiles.count > 1 else { return first.arn }
        // A profile's ARN names the company's AWS account, so a profile without a name shows only its id.
        await prompt(.choice(profiles.map { $0.name ?? String($0.arn.split(separator: "/").last ?? "") }))
        guard let index = Int(try await pastedCode.firstPasted()), profiles.indices.contains(index) else {
            throw LoginError.invalidResponse
        }
        return profiles[index].arn
    }
}

private struct OIDCClient: Decodable {
    let clientID: String
    let clientSecret: String

    enum CodingKeys: String, CodingKey {
        case clientID = "clientId"
        case clientSecret
    }
}

private struct OIDCDeviceCode: Decodable {
    let deviceCode: String
    let userCode: String
    let verificationURI: String?
    let verificationURIComplete: String?
    let expiresIn: TimeInterval
    let interval: TimeInterval?

    enum CodingKeys: String, CodingKey {
        case deviceCode, userCode, expiresIn, interval
        case verificationURI = "verificationUri"
        case verificationURIComplete = "verificationUriComplete"
    }
}
