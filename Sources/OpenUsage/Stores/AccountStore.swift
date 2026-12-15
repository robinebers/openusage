import Foundation
import Observation

@MainActor
@Observable
final class AccountStore {
    static let storageKey = "accounts.v1"
    static let hubsStorageKey = "cliproxyHubs.v1"

    private(set) var accounts: [Account]
    private(set) var hubs: [CLIProxyHub]
    @ObservationIgnored var didChange: (() -> Void)?
    @ObservationIgnored private var hiddenEntries: [Any]
    private let defaults: UserDefaults
    let credentialVault: any CredentialVault
    let hubKeys: any HubKeyVault
    @ObservationIgnored private let makeID: () -> UUID
    private let removeProfile: (UUID) throws -> Void

    init(
        defaults: UserDefaults = .standard,
        vault: any CredentialVault = KeychainCredentialVault(),
        hubKeys: any HubKeyVault = KeychainHubKeyVault(),
        removeProfile: @escaping (UUID) throws -> Void = { try AntigravityCLI().remove(profile: $0) },
        makeID: @escaping () -> UUID = { UUID() }
    ) {
        self.defaults = defaults
        credentialVault = vault
        self.hubKeys = hubKeys
        self.makeID = makeID
        self.removeProfile = removeProfile
        let stored = Self.load(from: defaults)
        accounts = stored.accounts.map { account in
            var named = account
            if account.kind.formerName == nil || account.label.trimmed.isEmpty {
                named.label = Self.name(account.label, for: account.kind, zaiTeam: account.zaiTeam)
            }
            return named
        }
        hiddenEntries = stored.hiddenEntries
        hubs = defaults.data(forKey: Self.hubsStorageKey).flatMap { data in
            do {
                return try JSONDecoder().decode([CLIProxyHub].self, from: data)
            } catch {
                AppLog.error(LogTag.auth("cliproxy"), "cannot read the stored hub list: \(error)")
                return nil
            }
        } ?? []
        let renamed = zip(stored.accounts, accounts).filter { $0.label != $1.label }
        if !renamed.isEmpty {
            AppLog.info(LogTag.auth("accounts"), "named \(renamed.map(\.1.cardID).joined(separator: ", ")), which had no name the dashboard shows")
            persist()
        }
    }

    /// The dashboard leaves out a name that only repeats the provider's, so a blank name or the provider's
    /// own becomes the provider's default account name.
    static func name(_ label: String, for kind: ProviderKind, zaiTeam: ZAITeamScope? = nil) -> String {
        let name = label.trimmed
        let defaultName = zaiTeam == nil ? kind.defaultAccountName : ZAITeamScope.defaultAccountName
        return name.isEmpty || name.caseInsensitiveCompare(kind.displayName) == .orderedSame ? defaultName : name
    }

    static func load(from defaults: UserDefaults) -> (accounts: [Account], hiddenEntries: [Any]) {
        guard let data = defaults.data(forKey: storageKey) else { return ([], []) }
        guard let entries = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            AppLog.error(LogTag.auth("accounts"), "cannot read the stored account list, which is not a JSON array")
            return ([], [])
        }
        var accounts: [Account] = []
        var hiddenEntries: [Any] = []
        for (index, entry) in entries.enumerated() {
            do {
                let entryData = try JSONSerialization.data(withJSONObject: entry, options: .fragmentsAllowed)
                var account = try JSONDecoder().decode(Account.self, from: entryData)
                if account.zaiTeam != nil,
                   account.kind != .zai || account.hub != nil || account.organization != nil || account.domain != nil {
                    AppLog.error(LogTag.auth("accounts"), "invalid Z.ai Team account entry \(index), keeping it unchanged")
                    hiddenEntries.append(entry)
                    continue
                }

                if account.kind != .antigravity { account.antigravityProfile = nil }
                if account.kind == .antigravity, account.hub != nil {
                    hiddenEntries.append(entry)
                } else {
                    accounts.append(account)
                }
            } catch {
                AppLog.error(LogTag.auth("accounts"), "cannot read stored account entry \(index), keeping it unchanged: \(error)")
                hiddenEntries.append(entry)
            }
        }
        let profiles = accounts.compactMap { $0.antigravityProfile?.id }
        let counts = Dictionary(profiles.map { ($0, 1) }, uniquingKeysWith: +)
        for index in accounts.indices {
            guard let id = accounts[index].antigravityProfile?.id, counts[id] != 1 else { continue }
            AppLog.error(LogTag.auth("antigravity"), "shared profile for \(accounts[index].cardID), please sign in again")
            accounts[index].antigravityProfile = nil
        }
        return (accounts.sorted { $0.addedAt < $1.addedAt }, hiddenEntries)
    }

    @discardableResult
    func add(
        kind: ProviderKind, label: String, organization: String? = nil, domain: String? = nil,
        zaiTeam: ZAITeamScope? = nil, credential: AccountCredential
    ) throws -> Account {
        if let zaiTeam {
            guard organization == nil, domain == nil else { throw ProviderError.invalidResponse }
            try checkForDuplicate(credential, kind: kind, organization: nil, zaiTeam: zaiTeam)
        } else {
            try credential.validateZAIScope(for: kind, scope: nil)
        }

        var account = newAccount(kind: kind, label: label, organization: organization, domain: domain, zaiTeam: zaiTeam)
        if case .antigravity(let profile) = credential {
            account.antigravityProfile = profile
        } else {
            do {
                try credentialVault.save(credential, for: account.id)
            } catch {
                AppLog.error(LogTag.auth("accounts"), "could not save account: \(error.logDescription)")
                throw error
            }
        }
        accounts.append(account)
        persist()
        didChange?()
        return account
    }

    func rename(_ id: UUID, to label: String) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        let account = accounts[index]
        accounts[index].label = Self.name(label, for: account.kind, zaiTeam: account.zaiTeam)
        persist()
        didChange?()
    }

    func remove(_ id: UUID) throws {
        guard let accountIndex = accounts.firstIndex(where: { $0.id == id }) else { return }
        do {
            try removeSignIn(for: accounts[accountIndex])
        } catch {
            AppLog.error(LogTag.auth("accounts"), "could not remove account credential: \(error.logDescription)")
            throw error
        }
        accounts.remove(at: accountIndex)
        persist()
        didChange?()
    }

    /// Writes on the main actor, as `add` and `remove` do, so a removal can never fall between the
    /// check that the account is still added and the write. It saves rather than updates: a pasted key
    /// is the whole credential, so it also restores an account whose Keychain item has gone missing.
    func replaceCredential(_ credential: AccountCredential, for id: UUID) throws {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        let account = accounts[index]
        try checkForDuplicate(credential, kind: account.kind, organization: account.organization, zaiTeam: account.zaiTeam, excluding: id)
        if case .antigravity(let profile) = credential {
            if account.antigravityProfile?.id != profile.id { try removeSignIn(for: account) }
            accounts[index].antigravityProfile = profile
            persist()
            didChange?()
        } else {
            try credentialVault.save(credential, for: id)
        }
    }

    private func removeSignIn(for account: Account) throws {
        if let profile = account.antigravityProfile {
            try removeProfile(profile.id)
        } else {
            try credentialVault.delete(account.id)
        }
    }

    func finishSignIn(_ credential: AccountCredential, cli: AntigravityCLI?) {
        guard case .antigravity(let profile) = credential else { return }
        do {
            if accounts.contains(where: { $0.antigravityProfile?.id == profile.id }) {
                try cli?.accept(profile.id)
            } else {
                try removeProfile(profile.id)
            }
        } catch {
            AppLog.error(LogTag.auth("antigravity"), "could not finish sign-in")
        }
    }

    func credential(for id: UUID) throws -> AccountCredential? {
        let account = accounts.first(where: { $0.id == id })
        if let account, account.kind == .antigravity {
            return account.antigravityProfile.map(AccountCredential.antigravity)
        }

        let credential = try credentialVault.load(id)
        try credential?.validateZAIScope(for: account?.kind, scope: account?.zaiTeam)
        return credential
    }

    /// Matches a direct sign-in by organization or credential identity. A missing Keychain item
    /// cannot match, but an unreadable one cannot establish that the sign-in is distinct.
    func checkForDuplicate(
        _ credential: AccountCredential, kind: ProviderKind, organization: String?,
        zaiTeam: ZAITeamScope? = nil, excluding id: UUID? = nil
    ) throws {
        try credential.validateZAIScope(for: kind, scope: zaiTeam)
        let identity = credential.identity
        for account in accounts where account.kind == kind && account.hub == nil && account.id != id && account.zaiTeam == zaiTeam {
            if let organization {
                guard account.organization?.caseInsensitiveCompare(organization) == .orderedSame else { continue }
            } else {
                guard account.organization == nil else { continue }
                guard let identity else { return }
                do {
                    guard try self.credential(for: account.id)?.identity == identity else { continue }
                } catch {
                    AppLog.error(.auth, "\(account.cardID) could not check its Keychain item for a duplicate sign-in: \(error.logDescription)")
                    throw ProviderError.unavailable("OpenUsage couldn't check the saved sign-in for \(account.kind.accountNameResource(account.label)). Check Keychain access and try again.")
                }
            }
            throw ProviderError.unavailable("This account is already added as \(account.kind.accountNameResource(account.label)).")
        }
    }

    func account(cardID: String) -> Account? {
        accounts.first { $0.cardID == cardID }
    }

    func accounts(onHub hubID: UUID) -> [Account] {
        accounts.filter { $0.hub?.hubID == hubID }
    }

    /// Saves a newly connected hub and its management key, bound to the hub's address. Its logins arrive with `mirror`.
    func addHub(_ hub: CLIProxyHub, key: String) throws {
        try hubKeys.save(HubKey(key: key, url: hub.url), for: hub.id)
        hubs.append(hub)
        persistHubs()
    }

    func replaceHubKey(_ key: String, for hubID: UUID) throws {
        guard let hub = hubs.first(where: { $0.id == hubID }) else { return }
        try hubKeys.save(HubKey(key: key, url: hub.url), for: hubID)
    }

    /// Removes a hub together with every account mirrored from it, including those this build cannot
    /// read, and its management key.
    func removeHub(_ hubID: UUID) throws {
        let isOnHub = { (entry: Any) in ((entry as? [String: Any])?["hub"] as? [String: Any])?["hubID"] as? String == hubID.uuidString }
        let hidden = hiddenEntries.filter(isOnHub).compactMap { (($0 as? [String: Any])?["id"] as? String).flatMap(UUID.init) }
        let mirrored = Set(accounts(onHub: hubID).map(\.id) + hidden)
        do {
            for id in mirrored { try credentialVault.delete(id) }
            try hubKeys.delete(hubID)
        } catch {
            AppLog.error(LogTag.auth("cliproxy"), "could not remove a hub's credentials: \(error.logDescription)")
            throw error
        }
        accounts.removeAll { mirrored.contains($0.id) }
        hiddenEntries.removeAll(where: isOnHub)
        hubs.removeAll { $0.id == hubID }
        persistHubs()
        persist()
        didChange?()
    }

    /// Makes the hub's mirrored accounts match its login list: a new login is added at the bottom of its
    /// provider's accounts, a login disabled on or gone from the hub is removed, and a renamed one, or one
    /// switched to another ChatGPT workspace, is relinked. The same listing applied twice changes nothing the
    /// second time. Throws when a Keychain write fails, after applying the rest.
    func mirror(_ logins: [HubLogin], from hubID: UUID) throws {
        guard let hub = hubs.first(where: { $0.id == hubID }) else { return }
        let plan = HubReconciliation(hub: hub, logins: logins, accounts: accounts)
        guard !plan.isEmpty else { return }
        var failures: [any Error] = []
        var removed = Set<UUID>()
        for id in plan.removed {
            do {
                try credentialVault.delete(id)
                removed.insert(id)
            } catch {
                failures.append(error)
            }
        }
        accounts.removeAll { removed.contains($0.id) }
        for index in accounts.indices {
            guard let link = plan.relinked[accounts[index].id] else { continue }
            do {
                if link.chatGPTAccountID != accounts[index].hub?.chatGPTAccountID { try credentialVault.save(link.credential, for: accounts[index].id) }
                accounts[index].hub = link
            } catch {
                failures.append(error)
            }
        }
        for (kind, label, link) in plan.added {
            let account = newAccount(kind: kind, label: label, hub: link)
            do {
                try credentialVault.save(link.credential, for: account.id)
                accounts.append(account)
            } catch {
                failures.append(error)
            }
        }
        AppLog.info(LogTag.auth("cliproxy"), "\(hub.host): \(plan.added.count) added, \(removed.count) removed, \(plan.relinked.count) relinked")
        persist()
        didChange?()
        if let failure = failures.first {
            AppLog.error(LogTag.auth("cliproxy"), "could not save \(failures.count) of \(hub.host)'s logins in the Keychain: \(failure.logDescription)")
            throw ProviderError.unavailable("OpenUsage couldn’t save this hub’s logins in the Keychain. It tries again when Accounts opens.")
        }
    }

    /// A card id keeps only the first 8 hex digits of the account's id, and two cards with one id crash
    /// the dashboard, so an id whose card id is taken is drawn again.
    private func newAccount(
        kind: ProviderKind, label: String, organization: String? = nil, domain: String? = nil, hub: HubLink? = nil, zaiTeam: ZAITeamScope? = nil
    ) -> Account {
        while true {
            let account = Account(
                id: makeID(), kind: kind, label: Self.name(label, for: kind, zaiTeam: zaiTeam),
                organization: organization, domain: domain, hub: hub, zaiTeam: zaiTeam
            )
            if self.account(cardID: account.cardID) == nil { return account }
        }
    }

    private func persistHubs() {
        guard let data = try? JSONEncoder().encode(hubs) else {
            return AppLog.error(LogTag.auth("cliproxy"), "could not encode the hub list")
        }
        defaults.set(data, forKey: Self.hubsStorageKey)
    }

    private func persist() {
        guard let known = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(accounts)) as? [Any],
              let list = try? JSONSerialization.data(withJSONObject: known + hiddenEntries) else {
            return AppLog.error(LogTag.auth("accounts"), "could not encode the account list")
        }
        defaults.set(list, forKey: Self.storageKey)
    }
}
