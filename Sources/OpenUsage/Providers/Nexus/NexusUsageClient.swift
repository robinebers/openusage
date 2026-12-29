import Foundation

/// The person a Nexus key belongs to. `account` and `name` are Fireworks' resource names:
/// `accounts/{account}` and `accounts/{account}/users/{user}`.
struct NexusUser: Equatable, Sendable {
    let account: String
    let name: String
    let email: String
}

/// Reads a Nexus plan's usage as Fireworks' own Nexus CLI does. Fireworks publishes the fields of these
/// answers but not the usage and plan paths.
struct NexusUsageClient: Sendable {
    static let homePage = URL(string: "https://nexus.fireworks.ai/home")!
    static let apiKeysPage = URL(string: "https://nexus.fireworks.ai/settings/api-keys")!
    static let verifyURL = URL(string: "https://api.fireworks.ai/verifyApiKey")!
    static let apiBase = URL(string: "https://api.fireworks.ai/v1")!

    var http: any HTTPClient

    /// The user a key belongs to: the key names its account and email, and the account's user with that
    /// email is the one whose usage to read. A service account's key has no email.
    func user(apiKey: String) async throws -> NexusUser {
        let verified = try await get(Self.verifyURL, apiKey: apiKey)
        try ProviderError.requireSuccess(verified, kind: .nexus)
        guard let accountID = ProviderParse.text(verified.header("x-fireworks-account-id")) else { throw ProviderError.invalidResponse }
        guard let email = ProviderParse.text(verified.header("x-fireworks-developer-email")) else { throw Self.noPerson }
        let account = accountID.hasPrefix("accounts/") ? accountID : "accounts/\(accountID)"

        // Encoded by hand: URLQueryItem leaves the + of an address like dev+nexus@example.com, which reads as a space.
        var users = URLComponents(url: Self.apiBase.appending(path: "\(account)/users"), resolvingAgainstBaseURL: false)!
        users.percentEncodedQuery = "filter=\("email=\"\(email)\"".urlFormEncoded)&pageSize=2"
        let found = try ProviderError.requireSuccessJSON(await get(users.url!, apiKey: apiKey), kind: .nexus)
        // With two matches, neither is known to be the key's.
        guard let matches = found["users"] as? [[String: Any]], matches.count == 1,
              let name = ProviderParse.text(matches[0]["name"]), name.hasPrefix("\(account)/users/") else {
            throw Self.noPerson
        }
        return NexusUser(account: account, name: name, email: email)
    }

    func fetchUsage(of user: NexusUser, apiKey: String) async throws -> HTTPResponse {
        try await get(Self.apiBase.appending(path: "\(user.name)/nexusPlanUsage"), apiKey: apiKey)
    }

    func fetchPlans(of user: NexusUser, apiKey: String) async throws -> HTTPResponse {
        try await get(Self.apiBase.appending(path: "\(user.account)/nexusPlans"), apiKey: apiKey)
    }

    private static let noPerson = ProviderError.unavailable(
        "This key doesn’t belong to a Nexus user. Use a personal API key from Nexus settings, not a service account key."
    )

    private func get(_ url: URL, apiKey: String) async throws -> HTTPResponse {
        try await http.get(url, bearer: apiKey, headers: ["Accept": "application/json"])
    }
}
