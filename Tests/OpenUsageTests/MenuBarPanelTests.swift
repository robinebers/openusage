import AppKit
import SwiftUI
import XCTest
@testable import OpenUsage

private final class LevelResettingMenuBarPanel: MenuBarPanel {
    private(set) var didResetLevel = false

    override var canBecomeKey: Bool { false }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        super.order(place, relativeTo: otherWin)
        guard place == .above else { return }
        level = .normal
        didResetLevel = true
    }
}

@MainActor
final class MenuBarPanelTests: QuietWindowTestCase {
    func testOpeningRestoresThePanelLevelIfAppKitResetsIt() {
        let screens = NSScreen.screens.map(\.frame)
        let panel = LevelResettingMenuBarPanel(contentRect: NSRect(x: 0, y: 0, width: PanelMetrics.width, height: 300))
        panel.alphaValue = 0
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.setFrameOrigin(NSPoint(
            x: (screens.map(\.maxX).max() ?? 0) + 1_000,
            y: (screens.map(\.maxY).max() ?? 0) + 1_000
        ))
        defer { panel.orderOut(nil) }

        panel.makeKeyAndOrderFront(nil)

        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(panel.didResetLevel)
        XCTAssertEqual(panel.level, .popUpMenu)
    }

    func testTheHostingViewFillsTheContentViewAndIsNeverTheContentViewItself() {
        let panel = QuietMenuBarPanel(contentRect: NSRect(x: 0, y: 0, width: PanelMetrics.width, height: 300))
        let hosting = NSHostingView(rootView: Color.clear)
        panel.host(hosting)
        XCTAssertFalse(panel.contentView === hosting)
        XCTAssertTrue(hosting.superview === panel.contentView)
        panel.setContentSize(NSSize(width: PanelMetrics.width, height: 500))
        XCTAssertEqual(hosting.frame, panel.contentView?.bounds)
    }
}
