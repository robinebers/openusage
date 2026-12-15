import Foundation

extension Account {
    var provider: Provider {
        Provider(
            id: cardID, kind: kind, accountLabel: label, organization: organization, domain: domain,
            hubHost: hub?.host, antigravityProfileID: antigravityProfile?.id, zaiTeam: zaiTeam
        )
    }
}

struct Provider: Identifiable, Hashable {
    let id: String
    let kind: ProviderKind
    var accountLabel: String? = nil
    var organization: String? = nil
    /// The GHE.com domain a Copilot account signs in at; github.com accounts have none.
    var domain: String? = nil
    /// The host of the CLIProxyAPI hub an account is mirrored from.
    var hubHost: String? = nil
    var antigravityProfileID: UUID?
    var zaiTeam: ZAITeamScope? = nil
    var needsAntigravitySignIn: Bool { kind == .antigravity && antigravityProfileID == nil }
    /// A short, distinct mark for each account when the provider has more than one.
    var badge: String? = nil

    var displayName: String { kind.displayName }
    var icon: String { kind.rawValue }
    var links: [ProviderLink] {
        if kind == .zai, zaiTeam != nil {
            return [.init(label: "Team Usage and API Keys", url: ZAITeamScope.planPage)]
        }

        return kind.links
    }

    var organizationBillingPage: URL? {
        organization.map { URL(string: "https://github.com/organizations")!.appending(components: $0, "settings", "billing") }
    }

    var accountName: String {
        guard let accountLabel, !accountLabel.isEmpty else { return displayName }
        return kind.accountName(accountLabel)
    }

    var fullName: String {
        guard let label = labelBesideName else { return displayName }
        return "\(displayName) · \(label)"
    }

    /// The full name as stored, whatever the app's language, for the command line's JSON.
    var storedFullName: String {
        guard let label = storedLabelBesideName else { return displayName }
        return "\(displayName) · \(kind.accountNameResource(label).english)"
    }

    var labelBesideName: String? {
        storedLabelBesideName.map(kind.accountName)
    }

    private var storedLabelBesideName: String? {
        guard let accountLabel, !accountLabel.isEmpty,
              accountLabel.caseInsensitiveCompare(displayName) != .orderedSame else { return nil }
        return accountLabel
    }
}

struct ProviderLink: Hashable {
    /// In the app's language.
    let label: String
    let url: URL

    init(label: LocalizedStringResource, url: URL) {
        self.label = String(localized: label)
        self.url = url
    }
}
