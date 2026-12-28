import AppKit
import Foundation
import Observation

/// A row of the provider list: a provider to sign in to, or a CLIProxyAPI hub whose logins arrive as
/// accounts of their own providers.
enum AddAccountChoice: Hashable {
    case provider(ProviderKind)
    case cliproxyHub

    static var all: [AddAccountChoice] {
        ProviderKind.allCases.map(AddAccountChoice.provider) + [.cliproxyHub]
    }
}

@MainActor
@Observable
final class AddAccountFlow {
    var selection: AddAccountChoice?
    var apiKey = "" {
        didSet { if isConnectingHub, apiKey != oldValue { errorMessage = nil } }
    }
    var accountName = ""
    var pastedCode = ""
    var organization = ""
    /// The address typed into Copilot's Domain step.
    var domain = "" {
        didSet { if isEnteringDomain, domain != oldValue { errorMessage = nil } }
    }
    var hubURL = "" {
        didSet { if hubURL != oldValue { errorMessage = nil } }
    }
    private(set) var isConnectingHub = false
    private(set) var provider: ProviderKind?
    private(set) var method: ProviderAuthMethod?
    /// Where a Copilot sign-in goes, once its Domain step is done or the account being signed in again saved it.
    private(set) var gitHubDomain: GitHubDomain?
    /// How a Kiro sign-in goes, once its choice is made. Signing in again asks again.
    private(set) var kiroSignIn: KiroSignIn?
    /// What's typed into Kiro's organization step. Signing in again to an organization account fills them in.
    var kiroStartURL = "" {
        didSet { if isEnteringKiroOrganization, kiroStartURL != oldValue { errorMessage = nil } }
    }
    var kiroRegion = "" {
        didSet { if isEnteringKiroOrganization, kiroRegion != oldValue { errorMessage = nil } }
    }
    /// Where a Kiro organization signs in, once its step is done.
    private(set) var kiroOrganization: KiroOrganization?
    private(set) var prompt: LoginPrompt?
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    private(set) var isFinished = false

    private let store: AccountStore
    private let openURL: (URL) -> Void
    private let login: (ProviderKind, ProviderAuthMethod, String, GitHubDomain) -> any ProviderLogin
    private let connectHub: @MainActor (String, String) async throws -> Void
    private let replaceCredential: @MainActor (AccountCredential, String) async throws -> Void
    private let accountSignedInAgain: Account?
    private var task: Task<Void, Never>?
    private var codeInput: AsyncStream<String>.Continuation?

    var isSigningInAgain: Bool { accountSignedInAgain != nil }

    init(
        store: AccountStore,
        openURL: @escaping (URL) -> Void = { _ = NSWorkspace.shared.open($0) },
        login: @escaping (ProviderKind, ProviderAuthMethod, String, GitHubDomain) -> any ProviderLogin = ProviderLoginCatalog.login(for:method:organization:domain:),
        connectHub: @escaping @MainActor (String, String) async throws -> Void = { _, _ in },
        replaceCredential: @escaping @MainActor (AccountCredential, String) async throws -> Void = { _, _ in },
        signingInAgainTo account: Account? = nil
    ) {
        self.store = store
        self.openURL = openURL
        self.login = login
        self.connectHub = connectHub
        self.replaceCredential = replaceCredential
        accountSignedInAgain = account
        if let account {
            selection = .provider(account.kind)
            provider = account.kind
            method = account.authMethod
            gitHubDomain = GitHubDomain(saved: account.domain)
        }
    }

    var canAddKey: Bool {
        !apiKey.trimmed.isEmpty && !isWorking && (method != .organizationToken || !organization.trimmed.isEmpty)
    }
    var canConnectHub: Bool { !hubURL.trimmed.isEmpty && !apiKey.trimmed.isEmpty && !isWorking }
    var hasPastedCode: Bool { !pastedCode.trimmed.isEmpty }
    var canSubmitCode: Bool { hasPastedCode && codeInput != nil }
    var isCodeSubmitted: Bool { isWorking && prompt != nil && codeInput == nil }
    /// Copilot's own sign-in first asks for the domain: blank for github.com, or a GHE.com address.
    var isEnteringDomain: Bool { provider == .copilot && method == .oauth && gitHubDomain == nil }
    var canChangeDomain: Bool { provider == .copilot && method == .oauth && !isSigningInAgain }
    /// Kiro's sign-in first asks for Google, GitHub, AWS Builder ID, or the user's organization.
    var isChoosingKiroSignIn: Bool { provider == .kiro && method == .oauth && kiroSignIn == nil }
    /// A sign-in is waiting for the user to pick one of its options.
    var isChoosingProfile: Bool {
        if case .choice = prompt { return codeInput != nil }
        return false
    }
    /// An organization's sign-in then asks for its start URL and region.
    var isEnteringKiroOrganization: Bool { provider == .kiro && kiroSignIn == .identityCenter && kiroOrganization == nil }

    func choose(_ kind: ProviderKind) {
        selection = .provider(kind)
        provider = kind
        if kind.authMethods.count == 1 { choose(kind.authMethods[0]) }
    }

    func choose(_ method: ProviderAuthMethod) {
        self.method = method
        if method == .oauth, !isEnteringDomain, !isChoosingKiroSignIn { signIn() }
    }

    func choose(_ kiroSignIn: KiroSignIn) {
        self.kiroSignIn = kiroSignIn
        errorMessage = nil
        if kiroSignIn == .identityCenter {
            fillInSavedKiroOrganization()
        } else {
            signIn()
        }
    }

    func continueToKiroOrganization() {
        do {
            kiroOrganization = try KiroOrganization.parse(startURL: kiroStartURL, region: kiroRegion)
        } catch {
            AppLog.warn(LogTag.auth("kiro"), "the entered organization start URL or region is not valid")
            errorMessage = error.localizedDescription
            return
        }
        errorMessage = nil
        signIn()
    }

    /// Answers a sign-in's choice, such as the Kiro profile an organization account reads.
    func submitChoice(_ index: Int) {
        guard case .choice(let options) = prompt, options.indices.contains(index), let codeInput else { return }
        codeInput.yield(String(index))
        codeInput.finish()
        self.codeInput = nil
    }

    /// Back to Kiro's sign-in choice, keeping what was typed for an organization.
    func changeKiroSignIn() {
        cancel()
        kiroSignIn = nil
        kiroOrganization = nil
        prompt = nil
        errorMessage = nil
        isWorking = false
    }

    private func fillInSavedKiroOrganization() {
        guard let account = accountSignedInAgain, kiroStartURL.isEmpty,
              case .oauth(let tokens)? = try? store.credential(for: account.id),
              tokens.extras[KiroLogin.signInKey] == KiroSignIn.identityCenter.rawValue else { return }
        kiroStartURL = tokens.extras[KiroLogin.startURLKey] ?? ""
        kiroRegion = tokens.extras[KiroLogin.oidcRegionKey] ?? ""
    }

    func continueToSignIn() {
        guard let parsed = GitHubDomain(parsing: domain) else {
            AppLog.warn(LogTag.auth("copilot"), "the entered domain is not a GHE.com address")
            errorMessage = GitHubDomain.invalidMessage
            return
        }
        errorMessage = nil
        gitHubDomain = parsed
        signIn()
    }

    /// Back to the Domain step, keeping what was typed.
    func changeDomain() {
        gitHubDomain = nil
        errorMessage = nil
    }

    func chooseHub() {
        selection = .cliproxyHub
        isConnectingHub = true
    }

    /// Connects a CLIProxyAPI hub; its logins arrive as accounts, so the sheet closes once it answers.
    func connect() {
        guard isConnectingHub, canConnectHub else { return }
        task?.cancel()
        errorMessage = nil
        isWorking = true
        let (url, key) = (hubURL, apiKey)
        task = Task {
            do {
                try await connectHub(url, key)
                guard !Task.isCancelled else { return }
                isWorking = false
                isFinished = true
            } catch {
                guard !Task.isCancelled else { return }
                fail(error.localizedDescription)
            }
        }
    }

    /// Starts once the sheet shows: creating a flow must not open a browser.
    func startSigningInAgain() {
        guard isSigningInAgain, prompt == nil, !isWorking, !isChoosingKiroSignIn else { return }
        guard !isEnteringDomain else {
            AppLog.error(LogTag.auth("copilot"), "the account's saved domain is not a GHE.com address; not signing in there")
            return fail(String(localized: GitHubDomain.invalidSavedMessage))
        }
        signIn()
    }

    func signIn() {
        guard let provider, let method else { return }
        let (input, continuation) = AsyncStream.makeStream(of: String.self)
        codeInput = continuation
        pastedCode = ""
        run(provider, method, input: input)
    }

    func openBrowser() {
        switch prompt {
        case .browser(let url, _): openURL(url)
        case .deviceCode(_, let url): openURL(url)
        case .choice, nil: break
        }
    }

    func submitCode() {
        guard canSubmitCode else { return }
        codeInput?.yield(pastedCode)
        codeInput?.finish()
        codeInput = nil
    }

    func addKey() {
        guard let provider, let method, canAddKey else { return }
        let (input, continuation) = AsyncStream.makeStream(of: String.self)
        continuation.yield(apiKey)
        continuation.finish()
        run(provider, method, input: input)
    }

    func back() {
        cancel()
        provider = nil
        isConnectingHub = false
        hubURL = ""
        method = nil
        gitHubDomain = nil
        kiroSignIn = nil
        kiroOrganization = nil
        kiroStartURL = ""
        kiroRegion = ""
        prompt = nil
        errorMessage = nil
        isWorking = false
        apiKey = ""
        accountName = ""
        organization = ""
        domain = ""
        pastedCode = ""
    }

    func cancel() {
        task?.cancel()
        task = nil
        codeInput?.finish()
        codeInput = nil
    }

    private func run(_ kind: ProviderKind, _ method: ProviderAuthMethod, input: AsyncStream<String>) {
        task?.cancel()
        prompt = nil
        errorMessage = nil
        isWorking = true
        let organization = method == .organizationToken ? self.organization.trimmed : nil
        let gitHubDomain = gitHubDomain
        let providerLogin = login(kind, method, organization ?? "", gitHubDomain ?? .github)
        task = Task {
            do {
                var login = providerLogin
                if var vercel = login as? VercelLogin, let account = accountSignedInAgain {
                    vercel.savedTeamID = try VercelLogin.savedTeam(in: store.credential(for: account.id))
                    login = vercel
                }
                if var kiro = login as? KiroLogin, let kiroSignIn {
                    kiro.signIn = kiroSignIn
                    kiro.organization = kiroOrganization
                    login = kiro
                }
                let result = try await login.login(
                    prompt: { prompt in await self.show(prompt) },
                    pastedCode: input
                )
                defer { store.finishSignIn(result.credential, cli: (login as? AntigravityLogin)?.cli) }
                guard !Task.isCancelled else { return }
                if let accountSignedInAgain {
                    try await replaceCredential(result.credential, accountSignedInAgain.cardID)
                    guard !Task.isCancelled else { return }
                    finish()
                } else {
                    try save(result, for: kind, organization: organization, domain: gitHubDomain?.saved)
                }
            } catch {
                guard !Task.isCancelled else { return }
                fail(error.localizedDescription)
            }
        }
    }

    private func show(_ prompt: LoginPrompt) {
        guard !Task.isCancelled else { return }
        self.prompt = prompt
        if provider != .antigravity, case .browser(let url, _) = prompt { openURL(url) }
    }

    private func save(
        _ result: (label: String, credential: AccountCredential), for kind: ProviderKind, organization: String?, domain: String?
    ) throws {
        try store.checkForDuplicate(result.credential, kind: kind, organization: organization)
        let name = accountName.trimmed
        try store.add(
            kind: kind, label: name.isEmpty ? result.label : name, organization: organization, domain: domain,
            credential: result.credential
        )
        finish()
    }

    private func finish() {
        codeInput?.finish()
        codeInput = nil
        isWorking = false
        isFinished = true
    }

    private func fail(_ message: String) {
        codeInput?.finish()
        codeInput = nil
        prompt = nil
        isWorking = false
        errorMessage = message
    }
}
