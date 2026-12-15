import CryptoKit
import Foundation

enum ProviderAuthMethod: Sendable, Hashable {
    case oauth
    case apiKey(keyPage: URL)
    case organizationToken
}

enum ProviderKind: String, Codable, CaseIterable, Sendable {
    case claude
    case codex
    case cursor
    case amp
    case antigravity
    case copilot
    case devin
    case grok
    case muse
    case ollama
    case opencodeGo = "opencode"
    case openrouter
    case zai

    var refreshesAutomatically: Bool { self != .antigravity }

    var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "ChatGPT"
        case .cursor: "Grok Build"
        case .amp: "Amp"
        case .antigravity: "Antigravity"
        case .copilot: "Copilot"
        case .devin: "Devin"
        case .grok: "Grok"
        case .muse: "Muse Code"
        case .ollama: "Ollama"
        case .opencodeGo: "OpenCode"
        case .openrouter: "OpenRouter"
        case .zai: "Z.ai"
        }
    }

    /// The name 0.8.x showed, which a saved account name can still carry.
    var formerName: String? {
        switch self {
        case .cursor: "Cursor"
        default: nil
        }
    }

    /// Stored in English; `accountName(_:)` shows it in the app's language.
    var defaultAccountName: String { "\(displayName) Account" }

    func accountName(_ label: String) -> String {
        String(localized: accountNameResource(label))
    }

    /// For a message that also goes to the log, which then names the account in English. A default name saved
    /// under the provider's former name reads as the current one.
    func accountNameResource(_ label: String) -> LocalizedStringResource {
        if self == .zai, label == ZAITeamScope.defaultAccountName { return "Z.ai Team Account" }

        return label == defaultAccountName || label == formerName.map { "\($0) Account" } ? "\(displayName) Account" : "\(label)"
    }

    var links: [ProviderLink] {
        switch self {
        case .claude: [.init(label: "Status Page", url: URL(string: "https://status.claude.com/")!),
                       .init(label: "Usage Dashboard", url: URL(string: "https://claude.ai/settings/usage")!)]
        case .codex: [.init(label: "Status Page", url: URL(string: "https://status.openai.com/")!),
                      .init(label: "Usage Dashboard", url: URL(string: "https://chatgpt.com/settings/usage")!)]
        case .cursor: [.init(label: "Status Page", url: URL(string: "https://status.cursor.com/")!),
                       .init(label: "Usage Dashboard", url: URL(string: "https://www.cursor.com/dashboard")!)]
        case .amp: [.init(label: "Usage Dashboard", url: URL(string: "https://ampcode.com/settings")!)]
        case .antigravity: []
        case .copilot: [.init(label: "Status Page", url: URL(string: "https://www.githubstatus.com/")!),
                        .init(label: "Usage Dashboard", url: URL(string: "https://github.com/settings/billing")!)]
        case .devin: [.init(label: "Usage Dashboard", url: URL(string: "https://app.devin.ai/settings/plans")!)]
        case .grok: [.init(label: "Usage Dashboard", url: URL(string: "https://grok.com/?_s=usage")!)]
        case .muse: [.init(label: "Usage Dashboard", url: URL(string: "https://dev.meta.ai/usage")!)]
        case .ollama: [.init(label: "Usage Dashboard", url: URL(string: "https://ollama.com/settings")!),
                       .init(label: "API Keys", url: URL(string: "https://ollama.com/settings/keys")!)]
        case .opencodeGo: [.init(label: "Status Page", url: URL(string: "https://status.opencode.ai/")!),
                           .init(label: "Usage Dashboard", url: URL(string: "https://opencode.ai/console")!)]
        case .openrouter: [.init(label: "Status Page", url: URL(string: "https://status.openrouter.ai/")!),
                           .init(label: "Usage Dashboard", url: URL(string: "https://openrouter.ai/activity")!),
                           .init(label: "Credits", url: URL(string: "https://openrouter.ai/settings/credits")!)]
        case .zai: [.init(label: "Usage Dashboard", url: URL(string: "https://z.ai/manage-apikey/coding-plan/personal/my-plan")!),
                    .init(label: "API Keys", url: URL(string: "https://z.ai/manage-apikey/apikey-list")!)]
        }
    }

    var authMethods: [ProviderAuthMethod] {
        switch self {
        case .claude, .codex, .cursor, .amp, .antigravity, .devin, .grok, .muse: [.oauth]
        case .copilot: [.oauth, .organizationToken]
        case .ollama: [.apiKey(keyPage: URL(string: "https://ollama.com/settings/keys")!)]
        case .opencodeGo: [.oauth, .apiKey(keyPage: URL(string: "https://opencode.ai/console")!)]
        case .openrouter: [.apiKey(keyPage: URL(string: "https://openrouter.ai/settings/management-keys")!)]
        case .zai: [.apiKey(keyPage: URL(string: "https://z.ai/manage-apikey/apikey-list")!)]
        }
    }
}

struct Account: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let kind: ProviderKind
    var label: String
    /// A Copilot organization account carries the login whose billing its token reads; every other
    /// account has none.
    let organization: String?
    /// A Copilot account signed in on GitHub Enterprise Cloud carries its GHE.com domain; a github.com
    /// account, like every other account, has none.
    let domain: String?
    let zaiTeam: ZAITeamScope?
    /// An account mirrored from a CLIProxyAPI hub carries where its login lives there; every other
    /// account has none.
    var hub: HubLink?
    var antigravityProfile: AntigravityProfile?
    let addedAt: Date

    /// Sign In Again always uses the Console for OpenCode, even when the saved credential is a Go key.
    var authMethod: ProviderAuthMethod {
        organization != nil ? .organizationToken : kind.authMethods[0]
    }

    var cardID: String {
        "\(kind.rawValue)@\(id.uuidString.lowercased().prefix(8))"
    }

    init(
        id: UUID = UUID(), kind: ProviderKind, label: String, organization: String? = nil, domain: String? = nil,
        hub: HubLink? = nil, zaiTeam: ZAITeamScope? = nil, addedAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.label = label
        self.organization = organization
        self.domain = domain
        self.hub = hub
        self.zaiTeam = zaiTeam
        self.addedAt = addedAt
    }
}

struct ZAITeamScope: Codable, Hashable, Sendable {
    static let defaultAccountName = "Z.ai Team Account"
    static let planPage = URL(string: "https://z.ai/manage-apikey/coding-plan/team/my-plan")!

    let organizationID: String
    let projectID: String

    init?(organizationID: String, projectID: String) {
        guard let organizationID = Self.normalizedToken(organizationID, maxLength: 256),
              let projectID = Self.normalizedToken(projectID, maxLength: 256),
              !organizationID.contains(","), !projectID.contains(",") else { return nil }
        self.organizationID = organizationID
        self.projectID = projectID
    }

    private enum CodingKeys: String, CodingKey {
        case organizationID, projectID
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let organizationID = try values.decode(String.self, forKey: .organizationID)
        let projectID = try values.decode(String.self, forKey: .projectID)
        guard let scope = Self(organizationID: organizationID, projectID: projectID) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid Z.ai Team scope"))
        }

        self = scope
    }

    static func credential(forKey input: String) throws -> AccountCredential {
        guard let key = normalizedKey(input) else {
            throw ProviderError.unavailable("Enter a single-line Z.ai Team API key.")
        }

        return .zaiTeamKey(key)
    }

    private static func normalizedToken(_ input: String, maxLength: Int) -> String? {
        let token = input.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        guard !token.isEmpty, token.utf8.count <= maxLength, token.utf8.allSatisfy({ (0x21...0x7e).contains($0) }) else { return nil }
        return token
    }

    static func normalizedKey(_ input: String) -> String? {
        normalizedToken(input, maxLength: 4096)
    }
}

struct OAuthTokens: Codable, Sendable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date?
    var extras: [String: String] = [:]

    static let identityKey = "account_identity"

    static let refreshMargin: TimeInterval = 5 * 60

    func needsRefresh(at now: Date, within margin: TimeInterval) -> Bool {
        guard refreshToken != nil, let expiresAt else { return false }
        return expiresAt <= now.addingTimeInterval(margin)
    }
}

struct AntigravityProfile: Codable, Hashable, Sendable {
    let id: UUID
    let email: String?
}

enum AccountCredential: Codable, Sendable, Equatable {
    case oauth(OAuthTokens)
    case apiKey(String)
    // Отдельный тип не даёт старой версии прочитать ключ команды как персональный.
    case zaiTeamKey(String)
    case antigravity(AntigravityProfile)

    var signInIdentity: String? {
        switch self {
        case .oauth(let tokens): tokens.extras[OAuthTokens.identityKey]
        case .antigravity(let profile): profile.email?.lowercased()
        case .apiKey, .zaiTeamKey: nil
        }
    }

    var identity: String? {
        let key: String
        let prefix: String
        switch self {
        case .apiKey(let value): (key, prefix) = (value, "key:")
        case .zaiTeamKey(let value): (key, prefix) = (value, "zai-team-key:")
        default: return signInIdentity
        }

        return prefix + SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func validateZAIScope(for kind: ProviderKind?, scope: ZAITeamScope?) throws {
        if case .zaiTeamKey(let key) = self {
            if kind == .zai, scope != nil, ZAITeamScope.normalizedKey(key) == key { return }
        } else if scope == nil {
            return
        }

        throw ProviderError.unavailable("The Z.ai API key does not match this account’s plan.")
    }
}
