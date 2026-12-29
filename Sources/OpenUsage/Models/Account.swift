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
    case capy
    case copilot
    case devin
    case nexus
    case grok
    case kiro
    case muse
    case ollama
    case opencodeGo = "opencode"
    case openrouter
    case vercel
    case zai

    var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "ChatGPT"
        case .cursor: "Grok Build"
        case .amp: "Amp"
        case .antigravity: "Antigravity"
        case .capy: "Capy"
        case .copilot: "Copilot"
        case .devin: "Devin"
        case .nexus: "Fireworks Nexus"
        case .grok: "Grok"
        case .kiro: "Kiro"
        case .muse: "Muse Code"
        case .ollama: "Ollama"
        case .opencodeGo: "OpenCode"
        case .openrouter: "OpenRouter"
        case .vercel: "Vercel"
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
        label == defaultAccountName || label == formerName.map { "\($0) Account" } ? "\(displayName) Account" : "\(label)"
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
        case .capy: [.init(label: "Usage Dashboard", url: URL(string: "https://capy.ai/settings/org/usage")!)]
        case .copilot: [.init(label: "Status Page", url: URL(string: "https://www.githubstatus.com/")!),
                        .init(label: "Usage Dashboard", url: URL(string: "https://github.com/settings/billing")!)]
        case .devin: [.init(label: "Usage Dashboard", url: URL(string: "https://app.devin.ai/settings/plans")!)]
        case .nexus: [.init(label: "Status Page", url: URL(string: "https://status.fireworks.ai/")!),
                      .init(label: "Usage Dashboard", url: NexusUsageClient.homePage)]
        case .grok: [.init(label: "Usage Dashboard", url: URL(string: "https://grok.com/?_s=usage")!)]
        case .kiro: [.init(label: "Usage Dashboard", url: URL(string: "https://app.kiro.dev/account/usage")!)]
        case .muse: [.init(label: "Usage Dashboard", url: URL(string: "https://dev.meta.ai/usage")!)]
        case .ollama: [.init(label: "Usage Dashboard", url: URL(string: "https://ollama.com/settings")!),
                       .init(label: "API Keys", url: URL(string: "https://ollama.com/settings/keys")!)]
        case .opencodeGo: [.init(label: "Status Page", url: URL(string: "https://status.opencode.ai/")!),
                           .init(label: "Usage Dashboard", url: URL(string: "https://opencode.ai/console")!)]
        case .openrouter: [.init(label: "Status Page", url: URL(string: "https://status.openrouter.ai/")!),
                           .init(label: "Usage Dashboard", url: URL(string: "https://openrouter.ai/activity")!),
                           .init(label: "Credits", url: URL(string: "https://openrouter.ai/settings/credits")!)]
        case .vercel: [.init(label: "Status Page", url: URL(string: "https://www.vercel-status.com/")!),
                       .init(label: "Usage Dashboard", url: VercelUsageClient.tokenPassPage)]
        case .zai: [.init(label: "Usage Dashboard", url: URL(string: "https://z.ai/manage-apikey/coding-plan/personal/my-plan")!),
                    .init(label: "API Keys", url: URL(string: "https://z.ai/manage-apikey/apikey-list")!)]
        }
    }

    var authMethods: [ProviderAuthMethod] {
        switch self {
        case .claude, .codex, .cursor, .amp, .antigravity, .devin, .grok, .kiro, .muse: [.oauth]
        case .capy: [.apiKey(keyPage: URL(string: "https://capy.ai/settings/api")!)]
        case .copilot: [.oauth, .organizationToken]
        case .nexus: [.apiKey(keyPage: NexusUsageClient.apiKeysPage)]
        case .ollama: [.apiKey(keyPage: URL(string: "https://ollama.com/settings/keys")!)]
        case .opencodeGo: [.oauth, .apiKey(keyPage: URL(string: "https://opencode.ai/console")!)]
        case .openrouter: [.apiKey(keyPage: URL(string: "https://openrouter.ai/settings/management-keys")!)]
        case .vercel: [.oauth, .apiKey(keyPage: VercelUsageClient.apiKeysPage)]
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
    /// An account mirrored from a CLIProxyAPI hub carries where its login lives there; every other
    /// account has none.
    var hub: HubLink?
    var antigravityProfile: AntigravityProfile?
    let addedAt: Date
    /// A disabled account keeps its place, name, settings, and sign-in, but isn't refreshed or shown.
    var isEnabled = true

    /// OpenCode supports switching from a key to Console sign-in. Vercel key accounts only replace the key.
    var authMethod: ProviderAuthMethod {
        organization != nil ? .organizationToken : kind.authMethods[0]
    }

    var cardID: String {
        "\(kind.rawValue)@\(id.uuidString.lowercased().prefix(8))"
    }

    init(
        id: UUID = UUID(), kind: ProviderKind, label: String, organization: String? = nil, domain: String? = nil,
        hub: HubLink? = nil, addedAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.label = label
        self.organization = organization
        self.domain = domain
        self.hub = hub
        self.addedAt = addedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, label, organization, domain, hub, antigravityProfile, addedAt, isEnabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decode(ProviderKind.self, forKey: .kind)
        label = try container.decode(String.self, forKey: .label)
        organization = try container.decodeIfPresent(String.self, forKey: .organization)
        domain = try container.decodeIfPresent(String.self, forKey: .domain)
        hub = try container.decodeIfPresent(HubLink.self, forKey: .hub)
        antigravityProfile = try container.decodeIfPresent(AntigravityProfile.self, forKey: .antigravityProfile)
        addedAt = try container.decode(Date.self, forKey: .addedAt)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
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
    case antigravity(AntigravityProfile)

    var signInIdentity: String? {
        switch self {
        case .oauth(let tokens):
            guard let identity = tokens.extras[OAuthTokens.identityKey] else { return nil }
            // Kiro already stores the user and profile separately. Combine them here so saved
            // sign-ins and new ones match for both duplicate checks and Sign In Again.
            if identity.hasPrefix("kiro:"), let profile = tokens.extras[KiroLogin.profileKey]?.nilIfEmpty {
                return "\(identity):\(profile)"
            }
            return identity
        case .antigravity(let profile): return profile.email?.lowercased()
        case .apiKey: return nil
        }
    }

    var identity: String? {
        if case .apiKey(let key) = self {
            return "key:" + SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        return signInIdentity
    }
}
