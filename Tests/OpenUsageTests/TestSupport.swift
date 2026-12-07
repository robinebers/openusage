import AppKit
import SwiftUI
import Vision
import XCTest
import os
@testable import OpenUsage

final class RoutingHTTPClient: HTTPClient, @unchecked Sendable {
    private let requestsLock = OSAllocatedUnfairLock(initialState: [HTTPRequest]())
    var requests: [HTTPRequest] { requestsLock.withLock { $0 } }
    private let handler: @Sendable (HTTPRequest) async throws -> HTTPResponse

    init(handler: @escaping @Sendable (HTTPRequest) async throws -> HTTPResponse) {
        self.handler = handler
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requestsLock.withLock { $0.append(request) }
        return try await handler(request)
    }
}

extension HTTPResponse {
    static func json(_ text: String, status: Int = 200, headers: [String: String] = [:]) -> HTTPResponse {
        HTTPResponse(statusCode: status, headers: headers, body: Data(text.utf8))
    }

    /// A response with no body.
    static func status(_ status: Int, headers: [String: String] = [:]) -> HTTPResponse {
        HTTPResponse(statusCode: status, headers: headers, body: Data())
    }
}

/// Plays the browser's part of a loopback sign-in: calls the authorize URL's redirect with its state and a
/// fake code, and returns the status the app's callback server answered with.
func completeLoopbackCallback(_ authorizeURL: URL) async -> Int? {
    guard
        let items = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false)?.queryItems,
        let redirect = items.first(where: { $0.name == "redirect_uri" })?.value,
        let state = items.first(where: { $0.name == "state" })?.value,
        var callback = URLComponents(string: redirect)
    else { return nil }
    callback.host = "127.0.0.1"
    callback.queryItems = [
        URLQueryItem(name: "code", value: "fake-authorization-code"),
        URLQueryItem(name: "state", value: state)
    ]
    guard let url = callback.url else { return nil }
    do {
        let (_, response) = try await URLSession.shared.data(from: url)
        return (response as? HTTPURLResponse)?.statusCode
    } catch {
        return nil
    }
}

extension HTTPRequest {
    /// Claude's hourly reset-grants check, which shares the usage endpoint's path.
    var isClaudeResetGrantsCheck: Bool { url.query?.contains("cedar_ember=1") == true }

    /// The body as a JSON object, or nil when there is none or it is something else.
    var jsonBody: [String: Any]? {
        body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    /// The fields of a form-encoded body.
    var formFields: [String: String] {
        guard
            let body = body.flatMap({ String(data: $0, encoding: .utf8) }),
            let items = URLComponents(string: "https://example.invalid/?\(body)")?.queryItems
        else { return [:] }
        return Dictionary(items.compactMap { item in item.value.map { (item.name, $0) } }, uniquingKeysWith: { _, last in last })
    }
}

extension LoginPrompt {
    var browserURL: URL? {
        guard case .browser(let url, _) = self else { return nil }
        return url
    }

    var deviceCode: (userCode: String, verificationURL: URL)? {
        guard case .deviceCode(let userCode, let verificationURL) = self else { return nil }
        return (userCode, verificationURL)
    }
}

/// An unsigned JWT carrying `payload`.
func unsignedJWT(_ payload: String) -> String {
    let encoded = Data(payload.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    return "eyJhbGciOiJub25lIn0.\(encoded).signature"
}

final class TestClock: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: Date.distantPast)

    init(_ value: Date) { set(value) }

    var now: Date { lock.withLock { $0 } }

    func set(_ value: Date) { lock.withLock { $0 = value } }
}

final class TestSwitch<Value: Sendable>: @unchecked Sendable {
    private let lock: OSAllocatedUnfairLock<Value>

    init(_ value: Value) { lock = OSAllocatedUnfairLock(initialState: value) }

    var value: Value {
        get { lock.withLock { $0 } }
        set { lock.withLock { $0 = newValue } }
    }
}

@MainActor
final class StubRuntime: ProviderRuntime {
    let provider: Provider
    let widgetDescriptors: [WidgetDescriptor]
    var answer: @MainActor (Int) async -> Result<ProviderSnapshot, RefreshFailure>
    private(set) var refreshCount = 0

    init(provider: Provider, descriptors: [WidgetDescriptor], answer: @escaping @MainActor (Int) async -> Result<ProviderSnapshot, RefreshFailure>) {
        self.provider = provider
        self.widgetDescriptors = descriptors
        self.answer = answer
    }

    convenience init(provider: Provider, descriptors: [WidgetDescriptor], snapshot: ProviderSnapshot) {
        self.init(provider: provider, descriptors: descriptors) { _ in .success(snapshot) }
    }

    convenience init(provider: Provider, descriptors: [WidgetDescriptor], lines: [MetricLine]) {
        self.init(provider: provider, descriptors: descriptors, snapshot: ProviderSnapshot(provider: provider, plan: nil, lines: lines))
    }

    convenience init(provider: Provider, descriptors: [WidgetDescriptor], failure: RefreshFailure) {
        self.init(provider: provider, descriptors: descriptors) { _ in .failure(failure) }
    }

    convenience init(provider: Provider, descriptors: [WidgetDescriptor], results: [Result<ProviderSnapshot, RefreshFailure>]) {
        self.init(provider: provider, descriptors: descriptors) { results[min($0, results.count - 1)] }
    }

    func refresh() async -> Result<ProviderSnapshot, RefreshFailure> {
        defer { refreshCount += 1 }
        return await answer(refreshCount)
    }
}

extension Result where Success == ProviderSnapshot, Failure == RefreshFailure {
    var failure: RefreshFailure? {
        if case .failure(let failure) = self { failure } else { nil }
    }
}

/// A sign-in that shows `prompt`, when it has one, and then answers with `finish`.
struct StubLogin: ProviderLogin {
    var prompt: LoginPrompt?
    let finish: @Sendable (AsyncStream<String>) async throws -> (label: String, credential: AccountCredential)

    init(prompt: LoginPrompt? = nil, finish: @escaping @Sendable (AsyncStream<String>) async throws -> (label: String, credential: AccountCredential)) {
        self.prompt = prompt
        self.finish = finish
    }

    func login(prompt show: @Sendable (LoginPrompt) async -> Void, pastedCode: AsyncStream<String>) async throws -> (label: String, credential: AccountCredential) {
        if let prompt { await show(prompt) }
        return try await finish(pastedCode)
    }
}

@MainActor
final class RecordingTelemetrySink: TelemetrySink {
    var events: [(name: String, properties: [String: Any])] = []
    func capture(_ event: String, _ properties: [String: Any]) { events.append((event, properties)) }
    func flush() {}
    func events(named name: String) -> [[String: Any]] {
        events.filter { $0.name == name }.map(\.properties)
    }
}

extension AppContainer {
    static func forTesting(
        accounts: AccountStore,
        defaults: UserDefaults,
        http: any HTTPClient = URLSessionHTTPClient(),
        telemetry: RecordingTelemetrySink = RecordingTelemetrySink()
    ) -> AppContainer {
        AppContainer(
            accounts: accounts,
            defaults: defaults,
            http: http,
            telemetry: telemetry,
            telemetryDefaults: defaults
        )
    }
}

extension AccountProviderRuntime {
    /// A runtime for a new account whose credential sits in its own in-memory vault.
    static func forTesting(
        _ kind: ProviderKind,
        label: String = "Work",
        credential: AccountCredential,
        http: any HTTPClient,
        now: @escaping () -> Date = Date.init
    ) throws -> AccountProviderRuntime {
        let account = Account(kind: kind, label: label)
        let vault = InMemoryCredentialVault()
        try vault.save(credential, for: account.id)
        return AccountProviderRuntime(account: account, vault: vault, http: http, now: now)
    }
}

extension WidgetDataStore {
    static func forTesting(
        _ runtimes: [ProviderRuntime],
        registry: WidgetRegistry? = nil,
        defaults: UserDefaults,
        now: @escaping () -> Date = Date.init,
        providerRefreshTimeout: TimeInterval = WidgetDataStore.defaultProviderRefreshTimeout,
        // None by default: their waits are real time and would outlive the test, so an offline failure counts at once.
        offlineRetryDelays: [TimeInterval] = []
    ) -> WidgetDataStore {
        WidgetDataStore(
            registry: registry ?? .from(runtimes),
            providers: runtimes,
            defaults: defaults,
            now: now,
            providerRefreshTimeout: providerRefreshTimeout,
            offlineRetryDelays: offlineRetryDelays
        )
    }
}

extension XCTestCase {
    /// A store whose one account has reported `lines`.
    @MainActor
    func refreshedStore(_ provider: Provider, _ descriptors: [WidgetDescriptor], lines: [MetricLine]) async -> WidgetDataStore {
        let runtime = StubRuntime(provider: provider, descriptors: descriptors, lines: lines)
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults())
        await store.refreshAll()
        return store
    }
}

/// An in-memory vault a test can intercept: a hook runs before its operation, and may throw or block.
final class HookedVault: CredentialVault, @unchecked Sendable {
    typealias Hook = @Sendable (AccountCredential?) throws -> Void
    let onLoad = TestSwitch<Hook?>(nil)
    let onSave = TestSwitch<Hook?>(nil)
    let onUpdate = TestSwitch<Hook?>(nil)
    let onDelete = TestSwitch<Hook?>(nil)
    private let stored = InMemoryCredentialVault()

    func load(_ id: UUID) throws -> AccountCredential? {
        try onLoad.value?(nil)
        return try stored.load(id)
    }

    func save(_ credential: AccountCredential, for id: UUID) throws {
        try onSave.value?(credential)
        try stored.save(credential, for: id)
    }

    func update(_ credential: AccountCredential, for id: UUID) throws {
        try onUpdate.value?(credential)
        try stored.update(credential, for: id)
    }

    func delete(_ id: UUID) throws {
        try onDelete.value?(nil)
        try stored.delete(id)
    }
}

/// The smallest usage answers, for tests that need a read to succeed and care about nothing in it.
enum ProviderFixtures {
    static let claudeUsage = #"{"five_hour":{"utilization":42,"resets_at":"2099-01-01T00:00:00.000Z"}}"#
    static let openCodeUsage = #"{"usage":{"rolling":{"percent":12,"resetsAt":"2026-07-12T13:30:00Z"},"weekly":{"percent":8,"resetsAt":"2026-07-13T00:00:00Z"},"monthly":{"percent":40,"resetsAt":"2026-08-04T11:18:32Z"}}}"#
}

/// A stored account list with a Claude account and an entry of a kind this build does not have, with a
/// field this build does not know, as a build with another provider would save it.
enum StoredAccountList {
    static let claude = Account(
        id: UUID(uuidString: "8AD3B217-0000-4000-8000-000000000000")!,
        kind: .claude,
        label: "Work",
        addedAt: Date(timeIntervalSinceReferenceDate: 0)
    )
    static let futureEntry = #"{"id":"F00DF00D-0000-4000-8000-000000000000","kind":"future-provider","label":"Future","seats":[{"id":1}],"addedAt":1}"#
    static let data = Data((#"[{"id":"8AD3B217-0000-4000-8000-000000000000","kind":"claude","label":"Work","addedAt":0},"# + futureEntry + "]").utf8)
}

@MainActor
func scrollViews(in view: NSView) -> [NSScrollView] {
    [view as? NSScrollView].compactMap { $0 } + view.subviews.flatMap(scrollViews)
}

struct HostedPopover {
    let panel: QuietMenuBarPanel
    let host: NSView
    let popover: PopoverState
    let defaults: UserDefaults
    let dataStore: WidgetDataStore
    let accounts: AccountStore

    @MainActor
    func open() {
        popover.show(dashboardTab: .preferred(in: defaults))
        host.layoutSubtreeIfNeeded()
    }
}

extension QuietWindowTestCase {
    /// The popover as `StatusItemController` hosts it, on its dashboard, one Claude account of two rows
    /// per label, in an offscreen panel. Motion is on whatever the Mac's Reduce Motion setting (the CI
    /// runner image turns it on), since the tests watch the slide and the morph. The caller installs a
    /// height bridge on `MenuBarPopover`, cleared when the test ends, and then calls `open()`.
    func hostPopover(accounts labels: [String]) async throws -> HostedPopover {
        let defaults = isolatedDefaults()
        let container = makeContainer(defaults: defaults)
        let ids = try labels.map { try container.accounts.add(kind: .claude, label: $0, credential: .apiKey("key")).cardID }
        try await waitUntil { container.layout.displayGroups.count >= ids.count }
        XCTAssertEqual(container.layout.displayGroups.count, ids.count, "the accounts never reached the dashboard")
        for id in ids {
            container.dataStore.snapshots[id] = ProviderSnapshot(
                providerID: id, displayName: "Claude", plan: "Ultra",
                lines: ["Session", "Weekly"].map {
                    .progress(label: $0, used: 30, limit: 100, format: .percent, resetsAt: Date().addingTimeInterval(3600), periodDurationMs: 5 * 3_600_000)
                }
            )
        }
        defaults.set(DashboardTab.allUsage.rawValue, forKey: DashboardTab.defaultKey)
        let hosting = NSHostingView(rootView: AnyView(
            DashboardView()
                .defaultAppStorage(defaults)
                .environment(\.reduceAnimations, false)
                .openUsageEnvironment(container, updater: UpdaterController())
                .environment(\.colorScheme, .light)
        ))
        let panel = QuietMenuBarPanel(contentRect: NSRect(x: 0, y: 0, width: PanelMetrics.width, height: PanelHeightController.defaultHeight))
        panel.appearance = NSAppearance(named: .aqua)
        panel.host(hosting)
        addTeardownBlock {
            MenuBarPopover.applyHeight = nil
            MenuBarPopover.clampHeight = nil
        }
        QuietTestProcess.show(panel, in: self)
        return HostedPopover(panel: panel, host: hosting, popover: container.popover, defaults: defaults, dataStore: container.dataStore, accounts: container.accounts)
    }
}

/// The lines Vision reads in an image. Accurate recognition throws `nilError` on a virtual Mac, such
/// as an Amp Mac satellite, so there the tests read with fast recognition instead.
func recognizedLines(in image: CGImage, usesLanguageCorrection: Bool = true) throws -> [String] {
    func read(_ level: VNRequestTextRecognitionLevel) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = usesLanguageCorrection
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }
    do {
        return try read(.accurate)
    } catch {
        return try read(.fast)
    }
}

extension XCTestCase {
    func isolatedDefaults() -> UserDefaults {
        let suite = "\(type(of: self)).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return defaults
    }

    /// An account store on its own defaults suite, with in-memory vaults.
    @MainActor
    func makeAccountStore(vault: any CredentialVault = InMemoryCredentialVault()) -> AccountStore {
        AccountStore(defaults: isolatedDefaults(), vault: vault, hubKeys: InMemoryHubKeyVault())
    }

    /// An app container over an empty account store, both on one defaults suite.
    @MainActor
    func makeContainer(defaults: UserDefaults? = nil) -> AppContainer {
        let defaults = defaults ?? isolatedDefaults()
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        return .forTesting(accounts: accounts, defaults: defaults)
    }
}

/// A response the test holds open until it calls `release()`.
actor HeldResponse {
    private var released = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private var arrived = false
    private var arrivalWaiters: [CheckedContinuation<Void, Never>] = []

    func hold() async {
        arrived = true
        for waiter in arrivalWaiters { waiter.resume() }
        arrivalWaiters = []
        guard !released else { return }
        await withCheckedContinuation { held.append($0) }
    }

    func waitUntilHeld() async {
        guard !arrived else { return }
        await withCheckedContinuation { arrivalWaiters.append($0) }
    }

    func release() {
        released = true
        for continuation in held { continuation.resume() }
        held = []
    }
}
