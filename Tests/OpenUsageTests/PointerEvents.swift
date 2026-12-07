import AppKit
import XCTest

/// Pointer events for a view hosted in a quiet window: the real pointer never reaches an offscreen
/// window, so these deliver what AppKit would. A `point` is top-left based, in the host's
/// coordinates; a window point is in the window's own, bottom-left based.
@MainActor
extension QuietWindowTestCase {
    func hover(_ point: CGPoint, _ window: NSWindow, _ host: NSView) throws {
        let area = try XCTUnwrap(host.trackingAreas.first, "nothing on the section tracks the pointer")
        host.mouseEntered(with: NSEvent.enterExitEvent(
            with: .mouseEntered,
            location: NSPoint(x: point.x, y: host.bounds.height - point.y),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()),
            userData: nil
        )!)
        send(.mouseMoved, at: point, window, host)
    }

    /// Hovers `point` until `condition` holds. macOS hides the pointer while someone types, and SwiftUI takes
    /// no hover until it shows again, so on a Mac in use a hover can be lost or cut short: this hovers again
    /// each time the pointer is back, and skips the test when it stays hidden for `patience`.
    func hover(
        _ point: CGPoint, _ window: NSWindow, _ host: NSView, timeout: Duration = .seconds(2), patience: Duration = .seconds(30),
        until condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let started = ContinuousClock.now
        var hoveredAt: ContinuousClock.Instant?
        while true {
            if !Self.pointerIsShowing {
                hoveredAt = nil
                guard ContinuousClock.now - started < patience else {
                    throw XCTSkip("macOS kept the pointer hidden while someone typed, and SwiftUI takes no hover until it shows again")
                }
            } else if let hoveredAt {
                if condition() { return }
                guard ContinuousClock.now - hoveredAt < timeout else { return XCTFail("Timed out waiting", file: file, line: line) }
            } else {
                try hover(point, window, host)
                hoveredAt = .now
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// `CGCursorIsVisible`, looked up by name because the SDK marks it deprecated; showing when it is gone.
    private static var pointerIsShowing: Bool {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGCursorIsVisible") else { return true }
        return unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)() != 0
    }

    func click(_ point: CGPoint, _ window: NSWindow, _ host: NSView) {
        send(.leftMouseDown, at: point, window, host)
        send(.leftMouseUp, at: point, window, host)
    }

    func send(_ type: NSEvent.EventType, at point: CGPoint, _ window: NSWindow, _ host: NSView) {
        send(type, atWindowPoint: NSPoint(x: point.x, y: host.bounds.height - point.y), window)
    }

    func send(_ type: NSEvent.EventType, atWindowPoint point: NSPoint, _ window: NSWindow) {
        window.sendEvent(mouseEvent(type, atWindowPoint: point, window))
    }

    func mouseEvent(_ type: NSEvent.EventType, atWindowPoint point: NSPoint, _ window: NSWindow, clickCount: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: type == .mouseMoved ? 0 : clickCount,
            pressure: [.leftMouseDown, .leftMouseDragged, .rightMouseDown].contains(type) ? 1 : 0
        )!
    }
}
