import Foundation

extension Account {
    var provider: Provider {
        Provider(
            id: cardID, kind: kind, accountLabel: label, organization: organization, domain: domain,
            hubHost: hub?.host, antigravityProfileID: antigravityProfile?.id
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
    var needsAntigravitySignIn: Bool { kind == .antigravity && antigravityProfileID == nil }
    /// The account's initials on its menu bar mark. `WidgetRegistry` sets it for every account of a kind with several.
    var badge: String? = nil

    var displayName: String { kind.displayName }
    var icon: String { kind.rawValue }
    var links: [ProviderLink] { kind.links }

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
