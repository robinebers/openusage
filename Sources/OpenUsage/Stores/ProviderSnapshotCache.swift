import Foundation

struct ProviderSnapshotCache {
    private struct Payload: Codable {
        var snapshots: [String: ProviderSnapshot]
    }

    private static let storageKey = "openusage.providerSnapshots.v12"

    let userDefaults: UserDefaults

    func load(for providers: [Provider]) -> [String: ProviderSnapshot] {
        let snapshots = load()
        return providers.reduce(into: [:]) { result, provider in
            guard !provider.needsAntigravitySignIn, let snapshot = snapshots[provider.id],
                  snapshot.antigravityProfileID == provider.antigravityProfileID else { return }
            result[provider.id] = snapshot
        }
    }

    func load() -> [String: ProviderSnapshot] {
        guard let data = userDefaults.data(forKey: Self.storageKey) else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(Payload.self, from: data).snapshots
        } catch {
            AppLog.warn(.cache, "cache decode failed, dropping stored snapshots: \(error.logDescription)")
            return [:]
        }
    }

    func save(_ snapshots: [String: ProviderSnapshot]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            userDefaults.set(try encoder.encode(Payload(snapshots: snapshots)), forKey: Self.storageKey)
        } catch {
            AppLog.warn(.cache, "encode failed, snapshot not persisted: \(error.logDescription)")
        }
    }
}
