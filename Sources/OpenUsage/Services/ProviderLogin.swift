import Foundation

enum LoginPrompt: Sendable {
    case browser(URL, acceptsPastedCode: Bool)
    case deviceCode(userCode: String, verificationURL: URL)
    /// A choice among `options`, answered through the pasted-code stream with the chosen index.
    case choice([String])
}

protocol ProviderLogin: Sendable {
    func login(
        prompt: @Sendable (LoginPrompt) async -> Void,
        pastedCode: AsyncStream<String>
    ) async throws -> (label: String, credential: AccountCredential)
}
