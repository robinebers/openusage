import Foundation

extension CursorLogin {
    /// Cursor's access token is a 60-day JWT that is also its refresh token, so the sign-in dies at that
    /// JWT's `exp`. Renewing a week early keeps the account alive when the Mac is off around expiry.
    static let renewalLead: TimeInterval = 7 * 86_400

    /// Trades the refresh token at `/oauth/token` for a new 60-day access token. Cursor answers with
    /// `access_token` and no `refresh_token`. The new JWT then works as the next refresh token, the same
    /// way the login poll pairs them. `shouldLogout` means Cursor ended the session.
    static func refresh(_ refreshToken: String, http: any HTTPClient, now: Date) async throws -> OAuthGrant {
        let response = try await http.post(CursorUsageClient.refreshURL, json: [
            "grant_type": "refresh_token",
            "client_id": CursorUsageClient.clientID,
            "refresh_token": refreshToken
        ])
        if ProviderParse.jsonObject(response.body)?["shouldLogout"] as? Bool == true { throw ProviderError.signInExpired(.cursor) }
        let token = try OAuthTokenResponse(renewal: response, kind: .cursor)
        return OAuthGrant(
            accessToken: token.accessToken, refreshToken: token.refreshToken ?? token.accessToken,
            expiresAt: ProviderParse.jwtExpiry(token.accessToken)
        )
    }
}

struct CursorUsageClient: Sendable {
    static let usageURL = URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetCurrentPeriodUsage")!
    static let grokBotUsageURL = URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetSandUsageStatus")!
    static let planURL = URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetPlanInfo")!
    static let refreshURL = URL(string: "https://api2.cursor.sh/oauth/token")!
    static let creditsURL = URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetCreditGrantsBalance")!
    /// The prepaid credit balance of an account whose Cursor, X and Grok plans are merged.
    static let complatCreditBalanceURL = URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetComplatCreditBalance")!
    /// The month's additional usage and its limit, as the dashboard's Additional usage card shows them.
    static let usageStatusURL = URL(string: "https://cursor.com/api/dashboard/v2/usage-status?scope=user")!
    /// The account's active credit grants in dollars, including those Grok Build's card shows only as a percent.
    static let activeGrantsURL = URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetUsageLimitStatusAndActiveGrants")!
    /// The grants Grok Build lists under Credit grants in Plan & Usage.
    static let visibleGrantsURL = URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetClientVisibleCreditGrants")!
    static let restUsageURL = URL(string: "https://cursor.com/api/usage")!
    static let usageSummaryURL = URL(string: "https://cursor.com/api/usage-summary")!
    static let stripeURL = URL(string: "https://cursor.com/api/auth/stripe")!
    static let profileURL = URL(string: "https://cursor.com/api/auth/me")!
    static let dailyUsageURL = URL(string: "https://cursor.com/api/dashboard/v2/query-daily-usage")!
    static let usageEventsURL = URL(string: "https://cursor.com/api/dashboard/get-filtered-usage-events")!
    static let clientID = "KbZUR41cY7W6zRSdpSUJ7I7mLYBKOCmB"

    private let http: any HTTPClient
    private let accessToken: String
    /// The user the access token's `sub` names and the session cookie cursor.com takes for them; nil when it names none.
    let session: (userID: String, cookie: String)?

    init(http: any HTTPClient, accessToken: String) {
        self.http = http
        self.accessToken = accessToken
        session = Self.session(from: accessToken)
    }

    /// A dashboard RPC, signed with the access token.
    func connectPost(_ url: URL, body: String = "{}") async throws -> HTTPResponse {
        try await http.post(url, json: Data(body.utf8), bearer: accessToken, headers: ["Connect-Protocol-Version": "1"], timeout: 10)
    }

    /// Asked for as Grok Build's own Plan & Usage asks for a personal account's grants.
    func visibleGrants() async throws -> HTTPResponse {
        try await connectPost(Self.visibleGrantsURL, body: #"{"includePersonalTeam":true}"#)
    }

    /// A cursor.com page's own read, signed with the session cookie. Nil when the access token names no user.
    func sessionGet(_ url: URL) async throws -> HTTPResponse? {
        guard let session else { return nil }
        return try await http.get(url, headers: ["Cookie": session.cookie], timeout: 10)
    }

    func requestBasedUsage() async throws -> HTTPResponse? {
        guard let session else { return nil }
        return try await sessionGet(Self.restUsageURL.appending(queryItems: [URLQueryItem(name: "user", value: session.userID)]))
    }

    /// Use the same cursor.com dashboard session and v2 routes as the unified usage status.
    func dailyUsage(start: Date, end: Date, groupBy: CursorDailyUsage.Grouping) async throws -> HTTPResponse {
        guard let session else { throw ProviderError.signInExpired(.cursor) }
        let body: [String: Any] = [
            "scope": "user", "groupBy": [groupBy.rawValue],
            "startTime": OpenUsageISO8601.string(from: start),
            "endTime": OpenUsageISO8601.string(from: end)
        ]
        return try await http.post(Self.dailyUsageURL, json: body, headers: ["Cookie": session.cookie, "Origin": "https://cursor.com"])
    }

    /// One page of the usage events between `start` and `end`, both inclusive, as the account's Usage page lists them.
    func usageEventsPage(start: Date, end: Date, page: Int, pageSize: Int) async throws -> HTTPResponse? {
        guard let session else { return nil }
        let body: [String: Any] = [
            "startDate": String(Int(start.timeIntervalSince1970 * 1000)),
            "endDate": String(Int(end.timeIntervalSince1970 * 1000)),
            "page": page,
            "pageSize": pageSize
        ]
        return try await http.post(Self.usageEventsURL, json: body, headers: ["Cookie": session.cookie, "Origin": "https://cursor.com"])
    }

    private static func session(from accessToken: String) -> (userID: String, cookie: String)? {
        guard let subject = ProviderParse.jwtPayload(accessToken)?["sub"] as? String else { return nil }
        let trimmedSubject = subject.trimmed
        guard !trimmedSubject.isEmpty else { return nil }
        let parts = trimmedSubject.split(separator: "|", omittingEmptySubsequences: false)
        let userID = String(parts.count > 1 ? parts[1] : parts[0])
        guard !userID.isEmpty else { return nil }
        return (userID, "WorkosCursorSessionToken=\(userID)%3A%3A\(accessToken)")
    }
}
