import AppKit
import Observation
import SwiftUI
import XCTest
@testable import OpenUsage

@MainActor
final class AddAccountSheetTests: QuietWindowTestCase {
    func testVercelSignInChoicesHaveEqualTopAndBottomInsets() async throws {
        let flow = AddAccountFlow(store: makeAccountStore())
        flow.choose(.vercel)
        let host = SheetHost(presentation: SheetPresentation(), flow: flow)
        let window = show(host, in: .titled, size: CGSize(width: 400, height: 700)).window
        let sheet = try await waitForSheet(on: window)

        func choiceList(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for child in view.subviews {
                if let table = choiceList(in: child) { return table }
            }
            return nil
        }

        let list = try XCTUnwrap(choiceList(in: XCTUnwrap(sheet.contentView)))
        XCTAssertEqual(list.numberOfRows, 2)
        let top = list.rect(ofRow: 0).minY - list.visibleRect.minY
        let bottom = list.visibleRect.maxY - list.rect(ofRow: 1).maxY
        XCTAssertGreaterThan(top, 0)
        XCTAssertEqual(top, bottom, accuracy: 1)
    }

    func testKeyboardSelectionOpensSignInAndEscapeReturnsToTheListThenCloses() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/authorize"))
        var opened: [URL] = []
        let flow = AddAccountFlow(store: makeAccountStore(), openURL: { opened.append($0) }) { _, _, _, _ in
            StubLogin(prompt: .browser(url, acceptsPastedCode: false)) { _ in
                try await Task.sleep(for: .seconds(30))
                return ("late", .oauth(OAuthTokens(accessToken: "access")))
            }
        }
        let presentation = SheetPresentation()
        let window = show(SheetHost(presentation: presentation, flow: flow), in: .titled, size: CGSize(width: 400, height: 700)).window
        addTeardownBlock { flow.cancel() }
        let sheet = try await waitForSheet(on: window)

        press(keyCode: 125, character: "\u{F701}", in: sheet)
        press(keyCode: 125, character: "\u{F701}", in: sheet)
        try await waitUntil { flow.selection == .provider(.codex) }
        XCTAssertNil(flow.provider, "Moving the selection must not start sign-in")

        press(keyCode: 36, character: "\r", in: sheet)
        try await waitUntil { flow.prompt != nil }
        XCTAssertEqual(opened, [url], "the browser didn't open on its own")
        try await Task.sleep(for: .milliseconds(300))
        press(keyCode: 36, character: "\r", in: sheet)
        try await waitUntil { opened.count == 2 }
        XCTAssertEqual(opened, [url, url], "Return didn't press Open Browser")

        press(keyCode: 53, character: "\u{1b}", in: sheet)
        try await waitUntil { flow.provider == nil }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(flow.selection, .provider(.codex))
        XCTAssertNil(flow.prompt)
        XCTAssertFalse(flow.isWorking)
        XCTAssertTrue(presentation.isPresented)
        XCTAssertNotNil(window.attachedSheet, "Cancel on the sign-in step closed the sheet")

        press(keyCode: 53, character: "\u{1b}", in: sheet)
        try await waitUntil { !presentation.isPresented }
        XCTAssertFalse(presentation.isPresented, "Cancel on the provider list didn't close the sheet")
    }

    func testTheHubSheetShowsTheHintOrTheErrorButNeverBoth() async throws {
        let error = "Use https for hub.example.com. OpenUsage uses http only for a hub on this Mac, your local network, or Tailscale."
        let flow = AddAccountFlow(
            store: makeAccountStore(), connectHub: { _, _ in throw ProviderError.unavailable("\(error)") }
        )
        flow.chooseHub()
        flow.hubURL = "http://hub.example.com"
        flow.apiKey = "mgmt-key"
        let host = show(AddAccountSheet(flow: flow), in: .titled, appearance: .darkAqua, size: CGSize(width: 420, height: 560)).host
        let messages = { try ["needs remote management", "unencrypted", "Use https for"].filter(self.readText(in: host).contains) }

        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(try messages(), ["needs remote management"], "an http address shows only the hint")
        flow.connect()
        try await waitUntil { flow.errorMessage != nil }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(try messages(), ["Use https for"], "the error replaces the hint")
    }

    private func readText(in host: NSView) throws -> String {
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return try recognizedLines(in: XCTUnwrap(rep.cgImage)).joined(separator: " ")
    }

    private func press(keyCode: UInt16, character: String, in sheet: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            sheet.sendEvent(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: keyCode == 125 ? [.numericPad, .function] : [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil,
                characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: keyCode
            )!)
        }
    }

    private func waitForSheet(on window: NSWindow) async throws -> NSWindow {
        try await waitUntil { window.attachedSheet != nil }
        let sheet = try XCTUnwrap(window.attachedSheet)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(QuietTestProcess.onAScreen(sheet), "the sheet shows on a screen")
        return sheet
    }
}

@MainActor
@Observable
private final class SheetPresentation {
    var isPresented = true
}

private struct SheetHost: View {
    @Bindable var presentation: SheetPresentation
    let flow: AddAccountFlow

    var body: some View {
        Color.clear
            .sheet(isPresented: $presentation.isPresented) {
                AddAccountSheet(flow: flow)
            }
    }
}
