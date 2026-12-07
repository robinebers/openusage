import AppKit
import XCTest
@testable import OpenUsage

/// Settings' toggles are native switches and the dashboard has none, so they show whether Settings is
/// in the panel's view tree.
@MainActor
final class SettingsUnmountTests: QuietWindowTestCase {
    func testSettingsKeptAliveBehindAnotherScreenParksOutOfView() async throws {
        let hosted = try await openOnSettings()
        hosted.popover.back()
        try await Task.sleep(for: .seconds(1))
        let frames = switchFrames(in: hosted.host, of: hosted.host)
        XCTAssertFalse(frames.isEmpty, "Settings was not kept alive")
        XCTAssertTrue(frames.allSatisfy { !$0.intersects(hosted.host.bounds) }, "kept-alive Settings sits over the screen in front: \(frames)")
    }

    func testSettingsLeavesTheHierarchyWhenThePanelClosesAfterLeavingIt() async throws {
        let hosted = try await openOnSettings()
        hosted.popover.back()
        try await Task.sleep(for: .seconds(1))
        close(hosted)
        try await waitUntil { switches(in: hosted.host).isEmpty }
    }

    func testSettingsLeavesTheHierarchyWhenThePanelClosesOnIt() async throws {
        let hosted = try await openOnSettings()
        let shown = switches(in: hosted.host)
        close(hosted)
        try await waitUntil {
            let mounted = switches(in: hosted.host)
            XCTAssertTrue(mounted.isSubset(of: shown), "the closed panel built Settings again")
            return mounted.isEmpty
        }
    }

    func testSettingsLeavesTheHierarchyWhenThePanelClosesMidSlideToIt() async throws {
        let hosted = try await hostPopover(accounts: ["Work"])
        hosted.open()
        try await Task.sleep(for: .milliseconds(500))
        hosted.popover.toggle(.settings)
        try await Task.sleep(for: .milliseconds(30))
        close(hosted)
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(switches(in: hosted.host).isEmpty, "the closed panel kept Settings")
    }

    private func openOnSettings() async throws -> HostedPopover {
        let hosted = try await hostPopover(accounts: ["Work"])
        hosted.open()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(switches(in: hosted.host).isEmpty, "the dashboard has switches of its own")
        hosted.popover.toggle(.settings)
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(switches(in: hosted.host).isEmpty, "Settings never showed")
        return hosted
    }

    /// `StatusItemController.hidePanel`, as far as the view sees it.
    private func close(_ hosted: HostedPopover) {
        hosted.popover.popoverShown = false
        hosted.panel.orderOut(nil)
    }

    private func switchFrames(in view: NSView, of host: NSView) -> [NSRect] {
        let own = view is NSSwitch ? [view.convert(view.bounds, to: host)] : []
        return view.subviews.reduce(own) { $0 + switchFrames(in: $1, of: host) }
    }

    private func switches(in view: NSView) -> Set<ObjectIdentifier> {
        let own: Set = view is NSSwitch ? [ObjectIdentifier(view)] : []
        return view.subviews.map(switches).reduce(own) { $0.union($1) }
    }
}
