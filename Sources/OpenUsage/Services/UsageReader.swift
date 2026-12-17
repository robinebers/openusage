import Foundation

public struct UsageReadResult: Sendable {
    public let data: Data
    public var hasSnapshots: Bool { !fetchedAt.isEmpty }
    package let fetchedAt: [String: Date]
}

public enum UsageReaderError: Error, Sendable {
    case unknownProvider(String)
}

@MainActor
public struct UsageReader {
    private let defaults: UserDefaults
    private let providers: [Provider]

    package init(_ defaults: UserDefaults, providerID: String?) throws {
        self.defaults = defaults
        providers = try Self.select(AccountStore.load(from: defaults).accounts.map(\.provider), matching: providerID)
    }

    static func select(_ providers: [Provider], matching providerID: String?) throws -> [Provider] {
        guard let token = providerID?.lowercased() else { return providers }
        let matches = providers.filter { $0.id == token || $0.kind.rawValue == token }
        guard !matches.isEmpty else { throw UsageReaderError.unknownProvider(token) }
        return matches
    }

    package var automaticIDs: [String] { providers.filter { $0.kind.refreshesAutomatically }.map(\.id) }
    package var manualOnlyIDs: [String] { providers.filter { !$0.kind.refreshesAutomatically }.map(\.id) }

    package func read() -> UsageReadResult {
        let snapshots = ProviderSnapshotCache(userDefaults: defaults).load(for: providers)
        return UsageReadResult(data: LimitsEnvelope(providers: providers, snapshots: snapshots).data, fetchedAt: snapshots.mapValues(\.refreshedAt))
    }

    public static func read(_ defaults: UserDefaults, providerID: String? = nil) throws -> UsageReadResult {
        try UsageReader(defaults, providerID: providerID).read()
    }
}
