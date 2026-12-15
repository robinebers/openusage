import AppKit
import WebKit

/// capy.ai's own sign-in page in a window of OpenUsage's. Its cookies live only in this window, so the sign-in
/// never touches Safari or any other app. Once Clerk returns to capy.ai, the window hands back its client token.
@MainActor
final class CapySignInWindow: NSObject, WKNavigationDelegate, NSWindowDelegate {
    private let window: NSWindow
    private let webView: WKWebView
    private var continuation: CheckedContinuation<String, Error>?

    static func signIn(at url: URL, prompt: @escaping @Sendable (LoginPrompt) async -> Void) async throws -> String {
        let sheet = CapySignInWindow(url: url)
        await prompt(.window(show: { await sheet.show() }))
        return try await withTaskCancellationHandler {
            try await sheet.result()
        } onCancel: {
            Task { @MainActor in sheet.finish(.failure(LoginError.cancelled)) }
        }
    }

    private init(url: URL) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 640), configuration: configuration)
        window = NSWindow(contentRect: webView.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = String(localized: "Sign In with Capy")
        window.contentView = webView
        window.isReleasedWhenClosed = false
        window.delegate = self
        webView.navigationDelegate = self
        webView.load(URLRequest(url: url))
    }

    private func result() async throws -> String {
        try Task.checkCancellation()
        show()
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func show() {
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func finish(_ result: Result<String, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        window.delegate = nil
        window.close()
        continuation.resume(with: result)
    }

    func windowWillClose(_ notification: Notification) {
        finish(.failure(LoginError.cancelled))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView.url?.host() == "capy.ai" else { return }
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            guard let client = cookies.first(where: { $0.name == "__client" && $0.domain.hasSuffix("capy.ai") })?.value else { return }
            Task { @MainActor in self?.finish(.success(client)) }
        }
    }
}
