import Foundation

enum LoginPrompt: Sendable {
    case browser(URL, acceptsPastedCode: Bool)
    case deviceCode(userCode: String, verificationURL: URL)
    /// A sign-in in a window of OpenUsage's own; `show` brings it back to the front.
    case window(show: @MainActor @Sendable () async -> Void)
}

protocol ProviderLogin: Sendable {
    func login(
        prompt: @Sendable (LoginPrompt) async -> Void,
        pastedCode: AsyncStream<String>
    ) async throws -> (label: String, credential: AccountCredential)
}
