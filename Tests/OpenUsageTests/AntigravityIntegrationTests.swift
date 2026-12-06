import Foundation
import XCTest
@testable import OpenUsage

@MainActor
final class AntigravityIntegrationTests: XCTestCase {
    private nonisolated static let usage = Data("""
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"buckets":[
      {"id":"gemini-5h","window":"5h","remaining_fraction":0.75}
    ]}]}}}
    """.utf8)

    private func container(
        _ accounts: AccountStore, _ defaults: UserDefaults, usage: @escaping @Sendable (UUID) async throws -> Data
    ) -> AppContainer {
        AppContainer(
            accounts: accounts, defaults: defaults, telemetry: RecordingTelemetrySink(), telemetryDefaults: defaults
        ) { current, existing in
            let runtimes = ProviderCatalog.make(
                accounts: current, vault: accounts.credentialVault, reusing: existing.compactMap { $0 as? AccountProviderRuntime }
            )
            for runtime in runtimes { runtime.antigravityUsage = usage }
            return runtimes
        }
    }

    private struct Login: ProviderLogin {
        let profile: AntigravityProfile
        var gate: HeldResponse?

        func login(
            prompt: @Sendable (LoginPrompt) async -> Void, pastedCode: AsyncStream<String>
        ) async throws -> (label: String, credential: AccountCredential) {
            await gate?.hold()
            return (profile.email ?? "Work", .antigravity(profile))
        }
    }

    private func signIn(_ login: Login, to account: Account? = nil, in app: AppContainer) -> AddAccountFlow {
        let flow = AddAccountFlow(
            store: app.accounts, login: { _, _, _, _ in login },
            replaceCredential: app.signInAgain(_:for:), signingInAgainTo: account
        )
        if account == nil { flow.choose(.antigravity) } else { flow.startSigningInAgain() }
        return flow
    }

    func testAddReadsOnceAndRelaunchAndScheduledPassesUseOnlyTheCache() async throws {
        XCTAssertTrue(ProviderLoginCatalog.login(for: .antigravity, method: .oauth, organization: "", domain: .github) is AntigravityLogin)
        let defaults = isolatedDefaults()
        let vault = InMemoryCredentialVault()
        var removed: [UUID] = []
        let accounts = AccountStore(defaults: defaults, vault: vault, removeProfile: { removed.append($0) })
        let reads = TestSwitch<[UUID]>([])
        let read: @Sendable (UUID) async throws -> Data = { id in
            reads.value.append(id)
            return Self.usage
        }
        let app = container(accounts, defaults, usage: read)
        let profile = AntigravityProfile(id: UUID(), email: "work@example.test")
        let flow = signIn(Login(profile: profile), in: app)
        try await waitUntil { flow.isFinished && !app.dataStore.snapshots.isEmpty }
        let account = try XCTUnwrap(accounts.accounts.first)
        XCTAssertNil(try vault.load(account.id))
        XCTAssertEqual(removed, [])
        accounts.rename(account.id, to: "Work")
        let restored = AccountStore(defaults: defaults, vault: vault, removeProfile: { removed.append($0) })
        let relaunched = container(restored, defaults, usage: read)
        XCTAssertEqual(restored.accounts.first?.antigravityProfile, profile)
        XCTAssertTrue(try UsageReader.read(defaults, providerID: "antigravity").hasSnapshots)
        XCTAssertNotNil(relaunched.dataStore.snapshots[account.cardID])
        await relaunched.dataStore.refreshAll()
        await relaunched.dataStore.refreshHourlyReads()
        XCTAssertEqual(reads.value, [profile.id])
        await relaunched.refreshNow()
        XCTAssertEqual(reads.value, [profile.id, profile.id])
        restored.remove(account.id)
        XCTAssertEqual(removed, [profile.id])
    }

    func testNoSnapshotRequestsManualRefreshAndOfflineFailureNeverRetries() async throws {
        let defaults = isolatedDefaults()
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let profile = AntigravityProfile(id: UUID(), email: nil)
        let account = accounts.add(kind: .antigravity, label: "Work", credential: .antigravity(profile))
        let runtime = AccountProviderRuntime(account: account, vault: accounts.credentialVault)
        let reads = TestSwitch(0)
        runtime.antigravityUsage = { _ in
            reads.value += 1
            throw URLError(.notConnectedToInternet)
        }
        let store = WidgetDataStore.forTesting([runtime], defaults: defaults, offlineRetryDelays: [0, 0])
        await store.refreshAll()
        XCTAssertEqual(reads.value, 0)
        XCTAssertNil(store.problem(for: account.cardID))
        XCTAssertTrue(store.stalenessHint(for: account.cardID)?.contains("Refresh") == true)
        await store.refreshAll(force: true)
        await store.refreshAll()
        XCTAssertEqual(reads.value, 1)
        XCTAssertNotNil(store.errorMessage(for: account.cardID))
    }

    func testLegacyRequiresSignInAndKeepsItsPlaceWithoutUsingOldTokensOrReadings() async throws {
        let defaults = isolatedDefaults()
        let vault = FailingVault()
        let accounts = AccountStore(defaults: defaults, vault: vault)
        let account = accounts.add(kind: .antigravity, label: "My Google", credential: .oauth(.init(accessToken: "old")))
        ProviderSnapshotCache(userDefaults: defaults).save([
            account.cardID: ProviderSnapshot(providerID: account.cardID, displayName: "Antigravity", lines: [.percent("Session", 94)])
        ])
        vault.loadError.value = ProviderError.invalidResponse
        let reads = TestSwitch<[UUID]>([])
        let app = container(accounts, defaults) { id in
            reads.value.append(id)
            return Self.usage
        }
        XCTAssertTrue(app.dataStore.problem(for: account.cardID)?.contains("Sign in again") == true)
        XCTAssertNil(app.dataStore.snapshots[account.cardID])
        XCTAssertFalse(try UsageReader.read(defaults, providerID: "antigravity").hasSnapshots)
        await app.refreshNow()
        XCTAssertTrue(app.dataStore.problem(for: account.cardID)?.contains("Sign in again") == true)
        XCTAssertEqual(reads.value, [])
        let profile = AntigravityProfile(id: UUID(), email: "work@example.test")
        let sync = accounts.didChange
        accounts.didChange = {
            sync?()
            XCTAssertEqual(try? UsageReader.read(defaults, providerID: account.cardID).hasSnapshots, false)
        }
        let flow = signIn(Login(profile: profile), to: account, in: app)
        try await waitUntil { flow.isFinished }
        XCTAssertEqual(reads.value, [profile.id])
        XCTAssertEqual(accounts.accounts.map(\.id), [account.id])
        XCTAssertEqual(accounts.accounts.first?.label, "My Google")
        XCTAssertFalse(try XCTUnwrap(app.layout.provider(id: account.cardID)).needsAntigravitySignIn)
        XCTAssertNil(app.dataStore.problem(for: account.cardID))
        XCTAssertTrue(try UsageReader.read(defaults, providerID: account.cardID).hasSnapshots)
        vault.loadError.value = nil
        XCTAssertNil(try vault.load(account.id))
    }

    func testSharedProfileRequiresBothAccountsToSignInAgain() throws {
        let defaults = isolatedDefaults()
        let profile = AntigravityProfile(id: UUID(), email: nil)
        var first = Account(kind: .antigravity, label: "First")
        var second = Account(kind: .antigravity, label: "Second")
        first.antigravityProfile = profile
        second.antigravityProfile = profile
        defaults.set(try JSONEncoder().encode([first, second]), forKey: AccountStore.storageKey)
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), removeProfile: { _ in XCTFail() })
        XCTAssertEqual(store.accounts.map(\.id), [first.id, second.id])
        XCTAssertNil(try store.credential(for: first.id))
        XCTAssertNil(try store.credential(for: second.id))
        store.remove(second.id)
        XCTAssertNil(AccountStore.load(from: defaults).accounts.first?.antigravityProfile)
    }

    func testForeignProfileFieldCannotRedirectKeychainRemoval() throws {
        let defaults = isolatedDefaults()
        let vault = InMemoryCredentialVault()
        var google = Account(kind: .antigravity, label: "Google")
        google.antigravityProfile = .init(id: UUID(), email: nil)
        var ollama = Account(kind: .ollama, label: "Ollama")
        ollama.antigravityProfile = google.antigravityProfile
        try vault.save(.apiKey("test"), for: ollama.id)
        defaults.set(try JSONEncoder().encode([google, ollama]), forKey: AccountStore.storageKey)
        let store = AccountStore(defaults: defaults, vault: vault, removeProfile: { _ in XCTFail() })
        store.remove(ollama.id)
        XCTAssertNil(try vault.load(ollama.id))
        XCTAssertEqual(store.accounts, [google])
    }

    func testRejectedDuplicateAndFailedReplacementDiscardOnlyTheCandidate() async throws {
        let defaults = isolatedDefaults()
        var removed: [UUID] = []
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), removeProfile: { removed.append($0) })
        let current = AntigravityProfile(id: UUID(), email: "work@example.test")
        let account = accounts.add(kind: .antigravity, label: "Renamed", credential: .antigravity(current))
        let failed = AntigravityProfile(id: UUID(), email: current.email)
        let app = container(accounts, defaults) { id in
            if id == failed.id { throw ProviderError.invalidResponse }
            return Self.usage
        }
        let duplicate = Login(profile: .init(id: UUID(), email: "WORK@example.test"))
        let other = Login(profile: .init(id: UUID(), email: "other@example.test"))
        let add = signIn(duplicate, in: app)
        try await waitUntil { add.errorMessage != nil }
        let wrong = signIn(other, to: account, in: app)
        try await waitUntil { wrong.errorMessage != nil }
        let invalid = signIn(Login(profile: failed), to: account, in: app)
        try await waitUntil { invalid.errorMessage != nil }
        XCTAssertEqual(accounts.accounts, [account])
        XCTAssertEqual(removed, [duplicate.profile.id, other.profile.id, failed.id])

        let valid = Login(profile: .init(id: UUID(), email: current.email))
        let replacement = signIn(valid, to: account, in: app)
        try await waitUntil { replacement.isFinished }
        XCTAssertEqual(removed.last, current.id)
        XCTAssertEqual(accounts.accounts.first?.antigravityProfile, valid.profile)
    }

    func testSlowerReplacementCannotOverwriteOrDeleteTheWinningProfile() async throws {
        let defaults = isolatedDefaults()
        var removed: [UUID] = []
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), removeProfile: { removed.append($0) })
        let original = AntigravityProfile(id: UUID(), email: nil)
        let account = accounts.add(kind: .antigravity, label: "Work", credential: .antigravity(original))
        let slow = Login(profile: .init(id: UUID(), email: nil))
        let fast = Login(profile: .init(id: UUID(), email: nil))
        let validation = HeldResponse()
        let app = container(accounts, defaults) { id in
            if id == slow.profile.id { await validation.hold() }
            return Self.usage
        }
        let first = signIn(slow, to: account, in: app)
        await validation.waitUntilHeld()
        let second = signIn(fast, to: account, in: app)
        try await waitUntil { second.isFinished }
        await validation.release()
        try await waitUntil { first.errorMessage != nil }
        XCTAssertEqual(removed, [original.id, slow.profile.id])
        XCTAssertEqual(accounts.accounts.first?.antigravityProfile, fast.profile)
        XCTAssertNotNil(app.dataStore.snapshots[account.cardID])
    }

    func testFailedRetirementKeepsTheOldProfileAndDiscardsTheCandidate() async throws {
        let defaults = isolatedDefaults()
        let old = AntigravityProfile(id: UUID(), email: nil)
        var removed: [UUID] = []
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), removeProfile: { id in
            if id == old.id { throw ProviderError.unavailable("Cannot remove the sign-in.") }
            removed.append(id)
        })
        let account = accounts.add(kind: .antigravity, label: "Work", credential: .antigravity(old))
        let app = container(accounts, defaults) { _ in Self.usage }
        let candidate = Login(profile: .init(id: UUID(), email: nil))
        let replacement = signIn(candidate, to: account, in: app)
        try await waitUntil { replacement.errorMessage != nil }
        XCTAssertEqual(removed, [candidate.profile.id])
        accounts.remove(account.id)
        XCTAssertEqual(AccountStore.load(from: defaults).accounts, [account])
        XCTAssertNotNil(accounts.lastError)
    }

    func testCancellationAfterLoginAndRemovalDuringValidationLeaveNoProfiles() async throws {
        let defaults = isolatedDefaults()
        var removed: [UUID] = []
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), removeProfile: { removed.append($0) })
        let current = AntigravityProfile(id: UUID(), email: nil)
        let account = accounts.add(kind: .antigravity, label: "Work", credential: .antigravity(current))
        let validation = HeldResponse()
        let app = container(accounts, defaults) { _ in
            await validation.hold()
            return Self.usage
        }
        let login = HeldResponse()
        let cancelled = Login(profile: .init(id: UUID(), email: nil), gate: login)
        let add = signIn(cancelled, in: app)
        await login.waitUntilHeld()
        add.cancel()
        await login.release()
        try await waitUntil { removed == [cancelled.profile.id] }

        let candidate = Login(profile: .init(id: UUID(), email: nil))
        let replacement = signIn(candidate, to: account, in: app)
        await validation.waitUntilHeld()
        accounts.remove(account.id)
        await validation.release()
        try await waitUntil { !replacement.isWorking }
        XCTAssertEqual(removed, [cancelled.profile.id, current.id, candidate.profile.id])
        XCTAssertTrue(accounts.accounts.isEmpty)
        XCTAssertTrue(app.dataStore.snapshots.isEmpty)
    }
}
