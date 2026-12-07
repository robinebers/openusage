import AppKit
import SwiftUI
import XCTest
@testable import OpenUsage

/// A CLIProxyAPI hub in Accounts is one row that opens its own page, its accounts are listed only there,
/// and any number of hubs live side by side.
@MainActor
final class CLIProxyHubNestingTests: QuietWindowTestCase {
    func testAccountsShowsEachHubAsARowAndItsAccountsOnlyOnItsPage() async throws {
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), hubKeys: InMemoryHubKeyVault())
        _ = try store.add(kind: .claude, label: "Personal", credential: .apiKey("key"))
        func logins(_ prefix: String, _ providers: [String]) -> String {
            HubFixtures.listing(providers.enumerated().map { HubFixtures.login("\(prefix)-\($0)", $1, label: "\(prefix)\($0)@example.com") })
        }
        let listings = ["mac-mini.local": logins("mini", ["claude", "codex", "cursor"]), "hub.example.com": logins("office", ["devin"])]
        let officeIsDown = TestSwitch(false)
        let http = RoutingHTTPClient { request in
            let host = request.url.host() ?? ""
            if officeIsDown.value, host == "hub.example.com" { throw URLError(.cannotConnectToHost) }
            return .json(listings[host] ?? #"{"files":[]}"#)
        }
        let container = AppContainer.forTesting(accounts: store, defaults: defaults, http: http)
        try await container.hubs.connect(url: "http://mac-mini.local:8317", key: "key-a")
        try await container.hubs.connect(url: "https://hub.example.com", key: "key-b")
        officeIsDown.value = true
        await container.hubs.syncDue(maxAge: 0)
        let (mini, office) = (store.hubs[0], store.hubs[1])
        guard case .failed = container.hubs.status(of: office.id) else { return XCTFail("the office hub's read didn't fail") }
        let miniClaude = try XCTUnwrap(store.accounts(onHub: mini.id).first).cardID
        try await waitUntil { container.layout.provider(id: miniClaude) != nil }

        container.popover.openAccounts(nil)
        let list = try await screenText(container)
        for text in ["Personal", "mac-mini.local:8317", "2 accounts", "hub.example.com", "1 account"] {
            XCTAssertTrue(ocrShows(in: list, text), "the list lacks \(text): \(list)")
        }
        XCTAssertFalse(ocrShows(in: list, "mini0@example.com"), "a hub's account is listed only on its hub's page: \(list)")
        XCTAssertFalse(ocrShows(in: list, "Remove Hub"), list)

        container.popover.customizeHubID = mini.id
        let hubPage = try await screenText(container)
        for text in ["mini0@example.com", "mini1@example.com", "1 login OpenUsage doesn", "Replace Management Key", "Remove Hub"] {
            XCTAssertTrue(ocrShows(in: hubPage, text), "the hub's page lacks \(text): \(hubPage)")
        }
        XCTAssertFalse(ocrShows(in: hubPage, "Personal"), hubPage)

        container.popover.customizeHubID = office.id
        let failed = try await screenText(container)
        XCTAssertTrue(ocrShows(in: failed, "reach the CLIProxyAP"), "the failed hub's page says why: \(failed)")
        XCTAssertTrue(ocrShows(in: failed, "office0@example.com"), "its accounts stay listed: \(failed)")

        container.popover.customizeHubID = mini.id
        container.popover.customizeProviderID = miniClaude
        let accountPage = try await screenText(container)
        XCTAssertTrue(ocrShows(in: accountPage, "Managed by mac-mini.local:8317"), accountPage)
    }

    /// Vision sometimes drops the space between words, as in "1account", and fast recognition reads a
    /// zero as a capital O, as in "miniO@example.com".
    private func ocrShows(in screen: String, _ text: String) -> Bool {
        func normalized(_ string: String) -> String {
            string.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "O", with: "0")
        }
        return normalized(screen).contains(normalized(text))
    }

    private func screenText(_ container: AppContainer) async throws -> String {
        let view = DashboardView()
            .environment(\.reduceAnimations, true)
            .openUsageEnvironment(container, updater: UpdaterController())
            .environment(\.colorScheme, .light)
        let (window, host) = show(view, in: .borderless, size: CGSize(width: PanelMetrics.width, height: 640))
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(400))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try pixels(of: host)))
        let image = try XCTUnwrap(bitmap.cgImage)
        let scale = 3
        let context = try XCTUnwrap(CGContext(
            data: nil, width: image.width * scale, height: image.height * scale, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width * scale, height: image.height * scale))
        return try recognizedLines(in: XCTUnwrap(context.makeImage()), usesLanguageCorrection: false).joined(separator: "\n")
    }
}
