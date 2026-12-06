import Foundation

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
    static let restUsageURL = URL(string: "https://cursor.com/api/usage")!
    static let usageSummaryURL = URL(string: "https://cursor.com/api/usage-summary")!
    static let stripeURL = URL(string: "https://cursor.com/api/auth/stripe")!
    static let profileURL = URL(string: "https://cursor.com/api/auth/me")!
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
    func connectPost(_ url: URL) async throws -> HTTPResponse {
        try await http.send(HTTPRequest(
            method: "POST",
            url: url,
            headers: [
                "Authorization": "Bearer \(accessToken)",
                "Content-Type": "application/json",
                "Connect-Protocol-Version": "1"
            ],
            body: Data("{}".utf8),
            timeout: 10
        ))
    }

    /// A cursor.com page's own read, signed with the session cookie. Nil when the access token names no user.
    func sessionGet(_ url: URL) async throws -> HTTPResponse? {
        guard let session else { return nil }
        return try await http.send(HTTPRequest(method: "GET", url: url, headers: ["Cookie": session.cookie], timeout: 10))
    }

    func requestBasedUsage() async throws -> HTTPResponse? {
        guard let session else { return nil }
        return try await sessionGet(Self.restUsageURL.appending(queryItems: [URLQueryItem(name: "user", value: session.userID)]))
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
        return try await http.send(HTTPRequest(
            method: "POST",
            url: Self.usageEventsURL,
            headers: ["Cookie": session.cookie, "Content-Type": "application/json", "Origin": "https://cursor.com"],
            body: try JSONSerialization.data(withJSONObject: body)
        ))
    }

    private static func session(from accessToken: String) -> (userID: String, cookie: String)? {
        guard let subject = ProviderParse.jwtPayload(accessToken)?["sub"] as? String else { return nil }
        let trimmedSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSubject.isEmpty else { return nil }
        let parts = trimmedSubject.split(separator: "|", omittingEmptySubsequences: false)
        let userID = String(parts.count > 1 ? parts[1] : parts[0])
        guard !userID.isEmpty else { return nil }
        return (userID, "WorkosCursorSessionToken=\(userID)%3A%3A\(accessToken)")
    }
}
