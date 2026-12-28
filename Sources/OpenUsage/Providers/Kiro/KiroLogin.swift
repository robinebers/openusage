import Foundation

/// How a Kiro account signs in.
enum KiroSignIn: String, CaseIterable, Hashable, Sendable {
    case google
    case github
    case builderID
    /// A company's AWS IAM Identity Center.
    case identityCenter
}

/// Kiro's device sign-ins. Google and GitHub go through Kiro's own auth service, under the Kiro CLI's public
/// client, with the device flow `kiro-cli login --use-device-flow` runs. AWS Builder ID and a company's IAM
/// Identity Center go through AWS's SSO OIDC device flow, under a client OpenUsage registers for itself, so
/// the consent page names OpenUsage. No sign-in returns the account's email, so the sign-in reads usage once:
/// that proves the token reads it, and the answer names the account.
struct KiroLogin: ProviderLogin {
    static let socialURL = URL(string: "https://prod.us-east-1.auth.desktop.kiro.dev")!
    static let socialClientID = "Kiro-CLI"
    /// The profile the Kiro CLI gives a Google or GitHub account that lists none.
    static let socialProfileARN = "arn:aws:codewhisperer:us-east-1:699475941385:profile/EHGA3GRVQMUK"

    /// Where the sign-in keeps what each read and renewal needs.
    static let signInKey = "kiro_sign_in"
    static let profileKey = "profile_arn"
    static let clientIDKey = "client_id"
    static let clientSecretKey = "client_secret"
    /// The AWS region whose SSO OIDC service renews the sign-in. Builder ID's is us-east-1.
    static let oidcRegionKey = "oidc_region"
    /// An organization sign-in's start URL, so signing in again can fill it in.
    static let startURLKey = "start_url"

    var signIn = KiroSignIn.google
    /// Where an organization signs in; nil for every other sign-in.
    var organization: KiroOrganization?
    var http: any HTTPClient = URLSessionHTTPClient()

    func login(prompt: @Sendable (LoginPrompt) async -> Void, pastedCode: AsyncStream<String>) async throws -> (label: String, credential: AccountCredential) {
        var tokens: OAuthTokens
        switch signIn {
        case .google: tokens = try await social(provider: "Google", prompt: prompt)
        case .github: tokens = try await social(provider: "Github", prompt: prompt)
        case .builderID: tokens = try await awsDevice(.builderID, prompt: prompt, pastedCode: pastedCode)
        case .identityCenter:
            guard let organization else { throw LoginError.invalidResponse }
            tokens = try await awsDevice(organization, prompt: prompt, pastedCode: pastedCode)
        }
        guard let profileARN = tokens.extras[Self.profileKey] else { throw LoginError.invalidResponse }
        let usage = try await KiroUsageClient(http: http).fetchUsageLimits(accessToken: tokens.accessToken, profileARN: profileARN, withEmail: true)
        guard usage.isSuccess else {
            AppLog.warn(LogTag.auth("kiro"), "usage read after sign-in failed with HTTP \(usage.statusCode)")
            throw LoginError.requestFailed(usage.statusCode)
        }
        _ = try KiroUsageMapper.map(usage.body)
        let account = KiroUsageMapper.account(usage.body)
        if let id = account.userID ?? account.email?.lowercased() {
            tokens.extras[OAuthTokens.identityKey] = "kiro:\(id)"
        }
        return (account.email ?? ProviderKind.kiro.displayName, .oauth(tokens))
    }

    /// Google or GitHub, through Kiro's device sign-in. Its poll answers 200 with the state in `status`.
    private func social(provider: String, prompt: @Sendable (LoginPrompt) async -> Void) async throws -> OAuthTokens {
        let device = try await http.post(
            Self.socialURL.appending(path: "oauth/device/authorization"),
            json: ["clientId": Self.socialClientID, "loginProvider": provider],
            headers: ["User-Agent": "OpenUsage"]
        ).decoded(SocialDeviceCode.self)
        guard let url = Self.verificationURL(device.verificationURIComplete ?? device.verificationURI) else {
            throw LoginError.invalidResponse
        }
        await prompt(.deviceCode(userCode: device.userCode, verificationURL: url))
        let token: KiroToken = try await DeviceCodePoller.poll(interval: device.interval / 1000, expiresIn: device.expiresIn / 1000) { [http] in
            let response = try await http.post(
                Self.socialURL.appending(path: "oauth/device/poll"),
                json: ["clientId": Self.socialClientID, "deviceCode": device.deviceCode],
                headers: ["User-Agent": "OpenUsage"]
            )
            guard response.isSuccess else { return .failed("Kiro device sign-in failed.") }
            if let token = try? JSONDecoder().decode(KiroToken.self, from: response.body) { return .complete(token) }
            switch ProviderParse.jsonObject(response.body)?["status"] as? String {
            case "authorization_pending": return .pending
            case "slow_down": return .slowDown
            case "expired_token": return .failed("Kiro device sign-in expired.")
            case "access_denied": return .failed("Kiro device sign-in was denied.")
            default: return .failed("Kiro device sign-in failed.")
            }
        }
        let profileARN: String
        if let named = token.profileARN, KiroUsageClient.region(ofProfile: named) != nil {
            profileARN = named
        } else {
            profileARN = try await listedProfiles(accessToken: token.accessToken).first?.arn ?? Self.socialProfileARN
        }
        return token.tokens(now: Date(), extras: [Self.signInKey: signIn.rawValue, Self.profileKey: profileARN])
    }

    /// Every Kiro profile the token reaches, across Kiro's regions, in the order Kiro lists them. An empty list
    /// counts only when every region answered.
    func listedProfiles(accessToken: String) async throws -> [(arn: String, name: String?)] {
        let client = KiroUsageClient(http: http)
        var profiles: [(arn: String, name: String?)] = []
        var unanswered = 0
        for region in KiroUsageClient.profileRegions {
            var nextToken: String?
            var pages = 0
            repeat {
                let response = try await client.listProfiles(accessToken: accessToken, region: region, nextToken: nextToken)
                guard response.isSuccess else {
                    AppLog.warn(LogTag.auth("kiro"), "profile list in \(region) failed with HTTP \(response.statusCode)")
                    unanswered += 1
                    break
                }
                let page = ProviderParse.jsonObject(response.body)
                for entry in (page?["profiles"] as? [Any] ?? []).compactMap({ $0 as? [String: Any] }) {
                    guard let arn = entry["arn"] as? String, KiroUsageClient.region(ofProfile: arn) != nil,
                          !profiles.contains(where: { $0.arn == arn }) else { continue }
                    profiles.append((arn, ProviderParse.text(entry["profileName"])))
                }
                nextToken = ProviderParse.text(page?["nextToken"])
                pages += 1
            } while nextToken != nil && pages < 10
        }
        guard !profiles.isEmpty || unanswered == 0 else {
            throw LoginError.failed("OpenUsage couldn’t find this account’s Kiro profile. Click Try Again.")
        }
        return profiles
    }

    static func verificationURL(_ value: String?) -> URL? {
        guard let url = value.flatMap(URL.init(string:)), url.scheme == "https", url.host?.isEmpty == false else { return nil }
        return url
    }

    /// Renews a sign-in: a Builder ID or organization one at AWS under the client it registered, a Google or
    /// GitHub one at Kiro's auth service. Only a refusal of the refresh token or its client is an expired sign-in.
    static func refresh(_ refreshToken: String, extras: [String: String], http: any HTTPClient, now: Date) async throws -> OAuthGrant {
        let response: HTTPResponse
        let refused: Bool
        if [KiroSignIn.builderID.rawValue, KiroSignIn.identityCenter.rawValue].contains(extras[signInKey]) {
            guard let clientID = extras[clientIDKey], let clientSecret = extras[clientSecretKey],
                  let oidcURL = KiroOrganization.oidcURL(region: extras[oidcRegionKey] ?? KiroOrganization.builderID.region) else {
                AppLog.error(LogTag.auth("kiro"), "AWS sign-in has no saved client or region; it can't be renewed")
                throw ProviderError.signInExpired(.kiro)
            }
            response = try await http.post(oidcURL.appending(path: "token"), json: [
                "clientId": clientID,
                "clientSecret": clientSecret,
                "grantType": "refresh_token",
                "refreshToken": refreshToken
            ])
            let code = OAuthTokenResponse.errorCode(response.body)
                ?? (ProviderParse.jsonObject(response.body)?["__type"] as? String)?.components(separatedBy: "#").last
            refused = [400, 401].contains(response.statusCode) && [
                "invalid_grant", "expired_token", "invalid_client", "unauthorized_client",
                "InvalidGrantException", "ExpiredTokenException", "InvalidClientException", "UnauthorizedClientException"
            ].contains(code ?? "")
        } else {
            response = try await http.post(
                socialURL.appending(path: "refreshToken"), json: ["refreshToken": refreshToken], headers: ["User-Agent": "OpenUsage"]
            )
            refused = [400, 401, 403].contains(response.statusCode)
        }
        if refused {
            AppLog.warn(.auth, "kiro sign-in renewal refused with HTTP \(response.statusCode)")
            throw ProviderError.signInExpired(.kiro)
        }
        guard response.isSuccess else { throw ProviderError.failed(response) }
        guard let token = try? JSONDecoder().decode(KiroToken.self, from: response.body) else { throw ProviderError.invalidResponse }
        return token.grant(now: now)
    }
}

/// A token from any sign-in, or from a renewal, which may leave out the refresh token. Kiro's service may
/// leave out the lifetime; the token is then renewed when Kiro refuses it.
struct KiroToken: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Double?
    let profileARN: String?

    enum CodingKeys: String, CodingKey {
        case accessToken, refreshToken, expiresIn
        case profileARN = "profileArn"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        guard !accessToken.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .accessToken, in: container, debugDescription: "empty access token")
        }
        refreshToken = try container.decodeIfPresent(String.self, forKey: .refreshToken)
        expiresIn = try container.decodeIfPresent(Double.self, forKey: .expiresIn)
        profileARN = try container.decodeIfPresent(String.self, forKey: .profileARN)
    }

    func grant(now: Date) -> OAuthGrant {
        OAuthGrant(accessToken: accessToken, refreshToken: refreshToken, expiresAt: expiresIn.flatMap { $0 > 0 ? now.addingTimeInterval($0) : nil })
    }

    func tokens(now: Date, extras: [String: String]) -> OAuthTokens {
        let grant = grant(now: now)
        return OAuthTokens(accessToken: grant.accessToken, refreshToken: grant.refreshToken, expiresAt: grant.expiresAt, extras: extras)
    }
}

private struct SocialDeviceCode: Decodable {
    let deviceCode: String
    let userCode: String
    let verificationURI: String?
    let verificationURIComplete: String?
    /// Milliseconds, unlike RFC 8628.
    let expiresIn: TimeInterval
    let interval: TimeInterval

    enum CodingKeys: String, CodingKey {
        case deviceCode, userCode
        case verificationURI = "verificationUri"
        case verificationURIComplete = "verificationUriComplete"
        case expiresIn = "expiresInMilliseconds"
        case interval = "intervalInMilliseconds"
    }
}
