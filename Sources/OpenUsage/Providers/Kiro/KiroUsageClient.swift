import Foundation

/// Kiro's management service, the one the Kiro CLI reads `/usage` from. It speaks AWS JSON 1.0: every call
/// is a POST to the region's host, named by `X-Amz-Target`. A call goes to the region of the account's
/// profile, so the host is always a `kiro.dev` one.
struct KiroUsageClient: Sendable {
    static let usageTarget = "AmazonCodeWhispererService.GetUsageLimits"
    static let profilesTarget = "AmazonCodeWhispererService.ListAvailableProfiles"
    /// The regions Kiro keeps profiles in, where a sign-in looks for its profile when it names none.
    static let profileRegions = ["us-east-1", "eu-central-1"]

    var http: any HTTPClient

    static func managementURL(region: String) -> URL? {
        guard isRegion(region) else { return nil }
        return URL(string: "https://management.\(region).kiro.dev/")
    }

    /// The region of a profile ARN such as `arn:aws:codewhisperer:us-east-1:123456789012:profile/ABC`, or nil
    /// for anything else.
    static func region(ofProfile arn: String) -> String? {
        let parts = arn.split(separator: ":", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 6, parts[0] == "arn", parts[1] == "aws", parts[2] == "codewhisperer",
              isRegion(parts[3]), parts[4].count == 12, parts[4].allSatisfy(\.isASCIIDigit),
              parts[5].hasPrefix("profile/"),
              parts[5].dropFirst("profile/".count).allSatisfy({ $0.isASCIILetterOrDigit || $0 == "-" || $0 == "_" }),
              parts[5].count > "profile/".count
        else { return nil }
        return parts[3]
    }

    private static func isRegion(_ value: String) -> Bool {
        value.wholeMatch(of: #/[a-z]{2}(-[a-z]+)+-[0-9]/#) != nil
    }

    /// `withEmail` asks Kiro to name the account's email, as `kiro-cli whoami` does; only the sign-in needs it.
    func fetchUsageLimits(accessToken: String, profileARN: String, withEmail: Bool = false) async throws -> HTTPResponse {
        guard let region = Self.region(ofProfile: profileARN) else { throw ProviderError.invalidResponse }
        var body: [String: Any] = ["origin": "KIRO_CLI", "profileArn": profileARN, "resourceType": "AGENTIC_REQUEST"]
        if withEmail { body["isEmailRequired"] = true }
        return try await call(Self.usageTarget, region: region, accessToken: accessToken, body: body)
    }

    func listProfiles(accessToken: String, region: String, nextToken: String? = nil) async throws -> HTTPResponse {
        try await call(Self.profilesTarget, region: region, accessToken: accessToken, body: nextToken.map { ["nextToken": $0] } ?? [:])
    }

    private func call(_ target: String, region: String, accessToken: String, body: [String: Any]) async throws -> HTTPResponse {
        guard let url = Self.managementURL(region: region) else { throw ProviderError.invalidResponse }
        return try await http.send(HTTPRequest(
            method: "POST",
            url: url,
            headers: [
                "Content-Type": "application/x-amz-json-1.0",
                "X-Amz-Target": target,
                "Authorization": "Bearer \(accessToken)",
                "Accept": "application/json",
                "User-Agent": "OpenUsage",
                // Asks Kiro not to use what this account sends to improve its service; OpenUsage sends no content.
                "x-amzn-codewhisperer-optout": "true"
            ],
            body: try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        ))
    }
}

extension AccountProviderRuntime {
    func refreshKiro(_ credential: AccountCredential) async throws -> ProviderUsage {
        guard case .oauth(let saved) = credential else { throw ProviderError.invalidResponse }
        guard let profileARN = saved.extras[KiroLogin.profileKey], KiroUsageClient.region(ofProfile: profileARN) != nil else {
            AppLog.error(LogTag.auth("kiro"), "\(account.cardID) has no usable Kiro profile; not sending its sign-in")
            throw ProviderError.signInExpired(.kiro)
        }
        let extras = saved.extras
        let client = KiroUsageClient(http: http)
        // Kiro refuses an expired or revoked token with 403 AccessDeniedException.
        let (_, response) = try await authorizedRead(
            credential,
            grant: { refreshToken, http, now in try await KiroLogin.refresh(refreshToken, extras: extras, http: http, now: now) },
            renewsOn: ProviderError.isAuthFailure
        ) { tokens in
            try await client.fetchUsageLimits(accessToken: tokens.accessToken, profileARN: profileARN)
        }
        try ProviderError.requireSuccess(response, kind: .kiro)
        return try KiroUsageMapper.map(response.body, now: now())
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
    var isASCIILetterOrDigit: Bool { isASCII && (isLetter || isNumber) }
}
