import Foundation
import Observation

/// Keeps each connected CLIProxyAPI hub's mirrored accounts in step with its login list, and holds what
/// the hub's row in Accounts shows. A hub is re-read at launch, when Accounts opens, on Refresh, about
/// once an hour, and when the hub tells an account its login is gone.
@MainActor
@Observable
final class CLIProxyHubSync {
    enum Status: Equatable {
        case checking
        case synced(unsupported: Int)
        case failed(String)
    }

    private(set) var statuses: [UUID: Status] = [:]
    @ObservationIgnored private var syncedAt: [UUID: Date] = [:]
    @ObservationIgnored private var inFlight: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let accounts: AccountStore
    @ObservationIgnored private let client: CLIProxyHubClient

    init(accounts: AccountStore, client: CLIProxyHubClient) {
        self.accounts = accounts
        self.client = client
    }

    func status(of hubID: UUID) -> Status { statuses[hubID] ?? .checking }

    /// Connects a hub once its login list answers to the key, so a wrong URL or key saves nothing.
    func connect(url input: String, key: String) async throws {
        let key = key.trimmed
        let (url, logins) = try await logins(at: input, key: key)
        try Task.checkCancellation()
        guard !accounts.hubs.contains(where: { $0.url == url }) else { return }
        let hub = CLIProxyHub(url: url)
        try accounts.addHub(hub, key: key)
        record(logins, for: hub.id)
    }

    /// Points a hub at the address the user typed once its login list answers there to the stored key, then
    /// relinks its accounts. A hub whose address was rewritten in preferences is refused, as in `replaceKey`.
    func changeAddress(to input: String, for hubID: UUID) async throws {
        guard let hub = accounts.hubs.first(where: { $0.id == hubID }) else { return }
        let key = try accounts.hubKeys.key(for: hubID, at: hub.url)
        let (url, logins) = try await logins(at: input, key: key, movingHub: hubID)
        await client.gate.reopen(hubID)
        try checkUnchanged(hub, key: HubKey(key: key, url: hub.url))
        try accounts.moveHub(hubID, to: url, key: key)
        record(logins, for: hubID)
    }

    /// The hub address in `input` and the login list it answers with. Saves nothing.
    private func logins(at input: String, key: String, movingHub hubID: UUID? = nil) async throws -> (url: URL, logins: [HubLogin]) {
        guard let url = CLIProxyHub.baseURL(from: input) else {
            throw ProviderError.unavailable("Enter the hub’s address, like https://hub.example.com or http://192.168.1.20:8317.")
        }
        guard !key.isEmpty else { throw ProviderError.unavailable("Enter the hub’s management key.") }
        if accounts.hubs.contains(where: { $0.url == url && $0.id != hubID }) {
            throw ProviderError.unavailable("The hub at \(CLIProxyHub.host(of: url)) is already connected.")
        }
        do {
            return (url, try await client.logins(hubID: UUID(), url: url, key: key))
        } catch ProviderError.unreachable(let message, _) {
            guard let plain = await client.plainHTTPAddress(of: url) else { throw ProviderError.unreachable(message) }
            throw ProviderError.unavailable("This hub doesn’t use https. Try \(plain.absoluteString).")
        }
    }

    /// Saves a new management key only once the hub accepts it, then lets the hub be called again. The
    /// new key goes only to the address the hub's stored key was saved for.
    func replaceKey(_ key: String, for hubID: UUID) async throws {
        guard let hub = accounts.hubs.first(where: { $0.id == hubID }) else { return }
        let stored = try accounts.hubKeys.stored(hubID, at: hub.url)
        let key = key.trimmed
        let logins = try await client.logins(hubID: UUID(), url: hub.url, key: key)
        try checkUnchanged(hub, key: stored)
        try accounts.replaceHubKey(key, for: hubID)
        await client.gate.reopen(hubID)
        record(logins, for: hubID)
    }

    /// Change Address and Replace Management Key can check the hub at the same time. The one that answers last
    /// checked an address or a key the hub no longer has.
    private func checkUnchanged(_ hub: CLIProxyHub, key: HubKey?) throws {
        guard accounts.hubs.contains(hub), try accounts.hubKeys.load(hub.id) == key else {
            throw ProviderError.unavailable("This hub changed while OpenUsage was checking it. Try again.")
        }
    }

    func remove(_ hubID: UUID) throws {
        try accounts.removeHub(hubID)
        statuses[hubID] = nil
        syncedAt[hubID] = nil
        Task { [gate = client.gate] in await gate.reopen(hubID) }
    }

    /// Re-reads every hub not read within `maxAge`.
    func syncDue(maxAge: TimeInterval = RefreshSetting.secondaryReadInterval) async {
        let due = accounts.hubs.filter { hub in syncedAt[hub.id].map { Date().timeIntervalSince($0) >= maxAge } ?? true }
        await withTaskGroup(of: Void.self) { group in
            for hub in due { group.addTask { await self.relist(hub.id) } }
        }
    }

    /// Re-reads a hub at once, joining a read already under way: it is due, or one of its accounts was
    /// told by the hub that its login is gone.
    func relist(_ hubID: UUID) async {
        if let running = inFlight[hubID] { return await running.value }
        let task = Task { await self.read(hubID) }
        inFlight[hubID] = task
        defer { inFlight[hubID] = nil }
        await task.value
    }

    /// A listing that found no network path is tried again like a usage read that found none, and the hub
    /// isn't flagged until the last try fails. A failed listing is due again at the next pass. An answer from
    /// an address the hub has since left is dropped.
    private func read(_ hubID: UUID) async {
        var retries = RefreshSetting.offlineRetryDelays[...]
        while let hub = accounts.hubs.first(where: { $0.id == hubID }) {
            syncedAt[hubID] = Date()
            do {
                let key = try accounts.hubKeys.key(for: hubID, at: hub.url)
                let logins = try await client.logins(hubID: hubID, url: hub.url, key: key)
                guard accounts.hubs.contains(hub) else { return }
                return record(logins, for: hubID)
            } catch {
                guard accounts.hubs.contains(hub) else { return }
                guard case ProviderError.unreachable(_, offline: true) = error, let delay = retries.popFirst() else {
                    syncedAt[hubID] = nil
                    statuses[hubID] = .failed(error.localizedDescription)
                    return
                }
                AppLog.warn(LogTag.auth("cliproxy"), "\(CLIProxyHub.host(of: hub.url)) login list offline. Retrying in \(Int(delay))s.")
                guard (try? await Task.sleep(for: .seconds(delay))) != nil else { return }
            }
        }
    }

    /// A failed Keychain write leaves the hub unread, so the next sync tries again.
    private func record(_ logins: [HubLogin], for hubID: UUID) {
        guard accounts.hubs.contains(where: { $0.id == hubID }) else { return }
        do {
            try accounts.mirror(logins, from: hubID)
        } catch {
            syncedAt[hubID] = nil
            statuses[hubID] = .failed(error.localizedDescription)
            return
        }
        syncedAt[hubID] = Date()
        statuses[hubID] = .synced(unsupported: logins.count(where: \.isUnsupported))
    }
}
