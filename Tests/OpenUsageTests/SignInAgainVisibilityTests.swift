import AppKit
import SwiftUI
import XCTest
@testable import OpenUsage

/// An account's page offers Sign In Again while Priority lists the account under Needs Attention, and always
/// for an OpenCode account still on its API key.
@MainActor
final class SignInAgainVisibilityTests: QuietWindowTestCase {
    func testAWorkingAccountsPageHasNoSignInAgain() async throws {
        let page = try await hostPage(signInExpired: false)
        XCTAssertEqual(page.needsAttention, [])
        XCTAssertFalse(page.clickingDownThePageSignsInAgain(), "A working account's page offered Sign In Again.")
    }

    func testAnExpiredSignInsPageOffersSignInAgain() async throws {
        let page = try await hostPage(signInExpired: true)
        XCTAssertEqual(page.needsAttention, [ProviderError.signInExpired(.claude).localizedDescription])
        XCTAssertTrue(page.clickingDownThePageSignsInAgain(), "An account Priority lists under Needs Attention had no Sign In Again.")
    }

    func testAWorkingOpenCodeKeyAccountOffersKeyReplacementAndConsoleSignIn() async throws {
        useAccessibilityTree()
        let page = try await hostPage(kind: .opencodeGo, credential: .apiKey("key")) { _ in
            .json(ProviderFixtures.openCodeUsage)
        }
        XCTAssertEqual(page.needsAttention, [])
        let signedInWithKey = await page.container.signsInWithKey(page.id)
        XCTAssertTrue(signedInWithKey)
        try await waitUntil { page.labels.contains("Replace API Key…") }
        XCTAssertTrue(page.clickingDownThePageSignsInAgain())
    }

    func testAVercelKeyAccountOffersKeyReplacementAndASignInDoesNot() async throws {
        useAccessibilityTree()
        let keyed = try await hostPage(kind: .vercel, credential: .apiKey("vck_key")) { _ in
            .json(#"{"balance":"1","token_pass":{"granted":"5","remaining":"5"}}"#)
        }
        let keyedSignsInWithKey = await keyed.container.signsInWithKey(keyed.id)
        XCTAssertTrue(keyedSignsInWithKey)
        try await waitUntil { keyed.labels.contains("Replace API Key…") }
        XCTAssertFalse(keyed.labels.contains("Sign In Again…"))
        let signedIn = try await hostPage(kind: .vercel, credential: .oauth(.init(accessToken: "vercel", extras: [VercelLogin.teamKey: "team_1"]))) { _ in
            .json(#"{"balance":"1","token_pass":{"granted":"5","remaining":"5"}}"#)
        }
        let signedInSignsInWithKey = await signedIn.container.signsInWithKey(signedIn.id)
        XCTAssertFalse(signedInSignsInWithKey)
    }

    func testRejectedVercelKeyOnlyOffersReplacement() async throws {
        useAccessibilityTree()
        let page = try await hostPage(kind: .vercel, credential: .apiKey("expired")) { _ in .status(401) }
        try await waitUntil { page.labels.contains("Replace API Key…") }
        XCTAssertFalse(page.labels.contains("Sign In Again…"))
        let tokens = OAuthTokens(accessToken: "new", extras: [VercelLogin.teamKey: "other"])
        do {
            try await page.container.replaceCredential(.oauth(tokens), for: page.id)
            XCTFail("replaced an API key with a different team's OAuth credential")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("saved Vercel team"))
        }
    }

    func testOpenCodeConsoleAccountDoesNotOfferKeyReplacement() async throws {
        useAccessibilityTree()
        let page = try await hostPage(kind: .opencodeGo, credential: .oauth(.init(accessToken: "console"))) { request in
            request.url == OpenCodeUsageClient.goStatusURL ? .json(#"{"product":"go"}"#) : .json(ProviderFixtures.openCodeUsage)
        }
        try await waitUntil { page.labels.contains("Remove Account…") }
        XCTAssertFalse(page.labels.contains("Replace API Key…"))
    }

    @MainActor
    private struct Page {
        let test: SignInAgainVisibilityTests
        let container: AppContainer
        let window: NSWindow
        let host: NSView
        let id: String

        var labels: [String] {
            accessibilityNodes(in: host).compactMap {
                $0.value(forKey: "accessibilityLabel") as? String ?? $0.value(forKey: "accessibilityValue") as? String
            }
        }

        var needsAttention: [String] {
            container.dataStore.priorityBoard(in: container.layout.displayGroups, now: Date()).notices.map(\.message)
        }

        /// Clicks every few points from the top of the page, stopping at the first click that starts Sign In Again.
        func clickingDownThePageSignsInAgain() -> Bool {
            for y in stride(from: 2, to: host.bounds.height, by: 4) {
                test.click(CGPoint(x: 40, y: y), window, host)
                if container.popover.signingInAgainProviderID == id { return true }
            }
            return false
        }
    }

    /// A Claude account's page after one usage read, which Claude refuses when `signInExpired`, along with the renewal.
    private func hostPage(signInExpired: Bool) async throws -> Page {
        try await hostPage(kind: .claude, credential: .oauth(.init(accessToken: "old", refreshToken: "old-r"))) { request in
            if !signInExpired {
                return .json(#"{"five_hour":{"utilization":10}}"#)
            }
            if request.url == ClaudeLogin.tokenURL {
                return .json(#"{"error":"invalid_grant"}"#, status: 400)
            }
            return .status(401)
        }
    }

    private func hostPage(
        kind: ProviderKind,
        credential: AccountCredential,
        handler: @escaping @Sendable (HTTPRequest) async throws -> HTTPResponse
    ) async throws -> Page {
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let id = try store.add(kind: kind, label: "Personal", credential: credential).cardID
        let http = RoutingHTTPClient(handler: handler)
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, http: http)
        try await waitUntil { container.layout.provider(id: id) != nil }
        container.dataStore.snapshots[id] = ProviderSnapshot(
            providerID: id, displayName: kind.displayName, plan: nil,
            lines: [.progress(label: "Session", used: 10, limit: 100, format: .percent)]
        )
        _ = await container.dataStore.refresh(providerID: id, force: true)
        let view = AccountDetailView(providerID: id, reorderLift: .constant(nil), frameStore: ReorderFrameStore())
            .openUsageEnvironment(container, updater: UpdaterController())
        let (window, host) = show(view, in: .titled, size: CGSize(width: PanelMetrics.width, height: 420))
        return Page(test: self, container: container, window: window, host: host, id: id)
    }
}
