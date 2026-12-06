import Foundation

struct AntigravityLogin: ProviderLogin {
    var cli = AntigravityCLI()

    func login(
        prompt: @Sendable (LoginPrompt) async -> Void, pastedCode: AsyncStream<String>
    ) async throws -> (label: String, credential: AccountCredential) {
        let id = UUID()
        try cli.create(profile: id)
        do {
            try cli.markPending(id)
            let output = try await cli.signIn(profile: id, prompt: prompt, pastedCode: pastedCode)
            try Task.checkCancellation()
            let email = Self.email(in: output)
            return (email ?? ProviderKind.antigravity.defaultAccountName, .antigravity(.init(id: id, email: email)))
        } catch {
            if !Task.isCancelled { AppLog.error(LogTag.auth("antigravity"), "sign-in failed: \(error.logDescription)") }
            try cli.remove(profile: id)
            throw error
        }
    }

    static func authorizationURL(in output: Data) throws -> URL? {
        for line in String(decoding: output, as: UTF8.self).components(separatedBy: "\n").dropLast() {
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.contains("/o/oauth2/") else { continue }
            guard let url = URL(string: text, encodingInvalidCharacters: false),
                  url.scheme == "https", url.host == "accounts.google.com", url.port == nil,
                  url.user == nil, url.password == nil, url.fragment == nil,
                  ["/o/oauth2/auth", "/o/oauth2/v2/auth"].contains(url.path),
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  items.filter({ $0.name == "redirect_uri" }).map(\.value) == ["https://antigravity.google/oauth-callback"]
            else { throw LoginError.invalidResponse }
            return url
        }
        return nil
    }

    private static func email(in output: Data) -> String? {
        for line in String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline) {
            guard line.hasPrefix("Logged in as "), line.hasSuffix(".") else { continue }
            let address = line.dropFirst("Logged in as ".count).dropLast()
            guard address.count <= 254, !address.contains(where: \.isWhitespace),
                  address.split(separator: "@", omittingEmptySubsequences: false).count == 2,
                  !address.hasPrefix("@"), !address.hasSuffix("@") else { return nil }
            return String(address)
        }
        return nil
    }
}
