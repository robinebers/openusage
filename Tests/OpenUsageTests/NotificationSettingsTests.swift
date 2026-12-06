import AppKit
import SwiftUI
import XCTest
@testable import OpenUsage

@MainActor
final class NotificationSettingsTests: QuietWindowTestCase {
    func testOneClickOpensTheAppsNotificationSettings() async throws {
        useAccessibilityTree()
        var opened: [URL] = []
        let settings = SettingsScreen(openURL: { opened.append($0) })
        let (window, host) = show(settings.notificationSettingsButton, size: CGSize(width: 400, height: 40))
        defer { window.close() }
        try await waitUntil { self.buttons(in: host).count == 1 }
        let button = try XCTUnwrap(buttons(in: host).first)
        let frame = try XCTUnwrap(button.value(forKey: "accessibilityFrame") as? NSValue).rectValue
        let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
        send(.leftMouseDown, atWindowPoint: point, window)
        send(.leftMouseUp, atWindowPoint: point, window)
        let expected = try XCTUnwrap(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier!)"))
        XCTAssertEqual(opened, [expected])
    }

    private func buttons(in view: NSView) -> [NSObject] {
        accessibilityNodes(in: view).filter { $0.value(forKey: "accessibilityRole") as? String == NSAccessibility.Role.button.rawValue }
    }
}
