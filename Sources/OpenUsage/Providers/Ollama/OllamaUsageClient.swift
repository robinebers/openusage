import Foundation

struct OllamaUsageClient: Sendable {
    static let host = "https://ollama.com"
    static let balancePath = "/api/balance"
    static let accountPath = "/api/me"
    static let usagePath = "/api/usage"

    var http: any HTTPClient

    func fetchBalance(apiKey: String) async throws -> HTTPResponse {
        try await http.get(Self.url(Self.balancePath), bearer: apiKey, headers: Self.accept)
    }

    /// `range` is 7d or 30d: whole UTC days back from today, plus today so far.
    func fetchUsage(apiKey: String, range: String) async throws -> HTTPResponse {
        try await http.get(Self.url(Self.usagePath + "?range=\(range)&group_by=model"), bearer: apiKey, headers: Self.accept)
    }

    func fetchAccount(apiKey: String) async throws -> HTTPResponse {
        try await http.post(Self.url(Self.accountPath), bearer: apiKey, headers: Self.accept)
    }

    private static let accept = ["Accept": "application/json"]

    private static func url(_ path: String) -> URL { URL(string: host + path)! }
}
