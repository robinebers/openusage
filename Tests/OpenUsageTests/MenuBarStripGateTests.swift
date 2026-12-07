import XCTest
@testable import OpenUsage

@MainActor
final class MenuBarStripGateTests: XCTestCase {
    func testChangedStripIsShown() {
        var shown: [MenuBarContent] = []
        var gate = StatusItemController.StripGate()
        gate.show(makeContent(value: "42%"), using: { shown.append($0) })
        gate.show(makeContent(value: "43%"), using: { shown.append($0) })
        gate.show(makeContent(value: "43%"), using: { shown.append($0) })
        XCTAssertEqual(shown, [makeContent(value: "42%"), makeContent(value: "43%")])
    }

    func testChangesToAvailableWidthRefreshTheStrip() {
        var shown: [MenuBarContent] = []
        var gate = StatusItemController.StripGate()
        var narrow = makeContent(value: "42%")
        narrow.availableWidth = 40
        gate.show(makeContent(value: "42%"), using: { shown.append($0) })
        gate.show(narrow, using: { shown.append($0) })
        gate.show(narrow, using: { shown.append($0) })
        XCTAssertEqual(shown, [makeContent(value: "42%"), narrow])
    }

    private func makeContent(value: String) -> MenuBarContent {
        MenuBarContent(items: [MenuBarContent.Item(
            id: "claude.session",
            provider: Provider(id: "claude", kind: .claude),
            label: "Session",
            value: value
        )])
    }
}
