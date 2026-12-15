import Foundation

struct ZAIUsageClient: Sendable {
    static let subscriptionURL = URL(string: "https://api.z.ai/api/biz/subscription/list")!
    static let quotaURL = URL(string: "https://api.z.ai/api/monitor/usage/quota/limit")!
    static let teamQuotaURL = URL(string: "https://api.z.ai/api/monitor/usage/quota/limit?type=2")!
    static let resetListURL = URL(string: "https://api.z.ai/api/biz/customer-package-reset/list?targetType=PERSONAL")!
    static let useResetURL = URL(string: "https://api.z.ai/api/biz/customer-package-reset/use")!

    var http: any HTTPClient

    func fetchSubscription(apiKey: String) async throws -> HTTPResponse {
        try await get(Self.subscriptionURL, apiKey: apiKey)
    }

    func fetchQuota(apiKey: String) async throws -> HTTPResponse {
        try await get(Self.quotaURL, apiKey: apiKey)
    }

    func fetchTeamQuota(apiKey: String, organizationID: String, projectID: String) async throws -> HTTPResponse {
        try await http.get(Self.teamQuotaURL, bearer: apiKey, headers: [
            "Accept": "application/json",
            "Bigmodel-Organization": organizationID,
            "Bigmodel-Project": projectID
        ], allowsRedirects: false)
    }

    func fetchResets(apiKey: String) async throws -> HTTPResponse {
        try await get(Self.resetListURL, apiKey: apiKey)
    }

    func useReset(_ reset: ZAIReset, requestID: String, apiKey: String) async throws -> HTTPResponse {
        let payload: [String: Any] = [
            "targetType": "PERSONAL",
            "resetType": reset.window.rawValue,
            "recordId": reset.recordID,
            "requestId": requestID,
            "grantType": reset.grantType
        ]
        return try await http.post(Self.useResetURL, json: payload, bearer: apiKey, headers: ["Accept": "application/json"])
    }

    private func get(_ url: URL, apiKey: String) async throws -> HTTPResponse {
        try await http.get(url, bearer: apiKey, headers: ["Accept": "application/json"])
    }
}
