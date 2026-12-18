import AppKit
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

    func testCrowdedBarStopsAlternatingAfterAnExpansionFailsAndRecoversWithMoreRoom() throws {
        let button = Button()
        var gate = StatusItemController.StripGate()
        var content = crowdedStrip
        content.availableWidth = gate.measuredWidth
        gate.show(content, on: button)
        let wide = sixColumnBudget
        let narrow = wide - 8
        gate.place(wide, on: button)
        gate.place(wide, on: button)
        let six = try XCTUnwrap(button.image).size.width
        gate.place(narrow, on: button)
        let five = try XCTUnwrap(button.image).size.width
        XCTAssertLessThan(five, six)

        gate.place(wide, on: button)
        gate.place(narrow, on: button)
        let writes = button.writes
        for width in [wide, narrow, wide, wide] { gate.place(width, on: button) }
        XCTAssertEqual(button.writes, writes)
        XCTAssertEqual(button.image?.size.width, five)
        gate.place(700, on: button)
        XCTAssertGreaterThan(try XCTUnwrap(button.image).size.width, six)
    }

    func testOffscreenAfterExpansionRestoresTheLastFitEvenAcrossRefreshes() throws {
        let button = Button()
        var gate = StatusItemController.StripGate()
        var content = crowdedStrip
        let wide = sixColumnBudget
        content.availableWidth = wide - 8
        gate.place(content.availableWidth, on: button)
        gate.show(content, on: button)
        let five = try XCTUnwrap(button.image).size.width
        gate.place(wide, on: button)
        XCTAssertGreaterThan(try XCTUnwrap(button.image).size.width, five)
        content.availableWidth = gate.measuredWidth
        gate.show(content, on: button)
        gate.place(nil, on: button)
        XCTAssertEqual(button.image?.size.width, five)
        let writes = button.writes
        for width: CGFloat? in [wide, nil, wide, nil, wide] { gate.place(width, on: button) }
        gate.show(content, on: button)
        XCTAssertEqual(button.writes, writes)
        gate.place(700, on: button)
        XCTAssertGreaterThan(try XCTUnwrap(button.image).size.width, five)
    }

    func testTemporarySqueezeRecoversUpToTheLastFitWithoutForgettingARejectedExpansion() throws {
        let button = Button()
        var gate = StatusItemController.StripGate()
        var content = crowdedStrip
        content.availableWidth = gate.measuredWidth
        gate.show(content, on: button)
        let wide = sixColumnBudget
        let narrow = wide - 8
        for width in [wide, wide, narrow, wide, narrow, wide] { gate.place(width, on: button) }
        let five = try XCTUnwrap(button.image).size.width

        gate.place(60, on: button)
        let one = try XCTUnwrap(button.image).size.width
        gate.place(260, on: button)
        let four = try XCTUnwrap(button.image).size.width
        XCTAssertGreaterThan(four, one)
        XCTAssertLessThan(four, five)
        gate.place(narrow, on: button)
        gate.place(wide, on: button)
        XCTAssertEqual(button.image?.size.width, five)

        gate.place(60, on: button)
        gate.place(260, on: button)
        XCTAssertEqual(button.image?.size.width, four)
        gate.place(nil, on: button)
        XCTAssertEqual(button.image?.size.width, one)
        let writes = button.writes
        for width: CGFloat? in [260, nil, wide, nil, wide] { gate.place(width, on: button) }
        XCTAssertEqual(button.writes, writes)
        gate.place(700, on: button)
        XCTAssertGreaterThan(try XCTUnwrap(button.image).size.width, five)
    }

    func testMissingPlacementLeavesAConfirmedExpansionAlone() {
        let button = Button()
        var gate = StatusItemController.StripGate()
        var content = crowdedStrip
        content.availableWidth = gate.measuredWidth
        gate.show(content, on: button)
        gate.place(sixColumnBudget, on: button)
        gate.place(sixColumnBudget, on: button)
        let writes = button.writes
        gate.place(nil, on: button)
        gate.place(sixColumnBudget, on: button)
        XCTAssertEqual(button.writes, writes)
    }

    func testASecondMeasuredFailureAllowsRecoveryBeyondItsOwnBudget() throws {
        let button = Button()
        var gate = StatusItemController.StripGate()
        var content = crowdedStrip
        content.availableWidth = gate.measuredWidth
        gate.show(content, on: button)
        let wide = sixColumnBudget
        let narrow = wide - 8
        for width in [wide, wide, narrow, wide, narrow, wide] { gate.place(width, on: button) }
        let five = try XCTUnwrap(button.image).size.width
        let fourColumnBudget = MenuBarStripLayout.columns(for: crowdedStrip).prefix(4).reduce(1) { $0 + $1.totalWidth }
        gate.place(60, on: button)
        gate.place(fourColumnBudget, on: button)
        gate.place(fourColumnBudget - 8, on: button)
        let three = try XCTUnwrap(button.image).size.width
        XCTAssertLessThan(three, five)
        gate.place(fourColumnBudget, on: button)
        XCTAssertEqual(button.image?.size.width, three)
        gate.place(narrow, on: button)
        XCTAssertEqual(button.image?.size.width, five)
    }

    func testWiderReadingGetsOneVisibleRetryAfterTheMenuBarHides() throws {
        let button = Button()
        var gate = StatusItemController.StripGate()
        var content = crowdedStrip
        content.availableWidth = 700
        gate.place(700, on: button)
        gate.show(content, on: button)
        gate.place(700, on: button)
        let last = content.items[7]
        content.items[7] = .init(id: last.id, provider: last.provider, label: last.label, value: "100%")
        gate.show(content, on: button)
        let all = try XCTUnwrap(button.image).size.width
        gate.place(nil, on: button)
        let shorter = try XCTUnwrap(button.image).size.width
        XCTAssertLessThan(shorter, all)
        gate.show(content, on: button)
        XCTAssertEqual(button.image?.size.width, shorter)
        gate.place(700, on: button)
        XCTAssertEqual(button.image?.size.width, all)
        gate.place(nil, on: button)
        XCTAssertEqual(button.image?.size.width, shorter)
        let writes = button.writes
        for width: CGFloat? in [700, nil, 700, nil, 700] { gate.place(width, on: button) }
        XCTAssertEqual(button.writes, writes)
    }

    func testStartupFitsASmallerValidBudgetAndRetriesWhenTheReadingsChange() throws {
        let button = Button()
        var gate = StatusItemController.StripGate()
        var content = crowdedStrip
        gate.place(nil, on: button)
        content.availableWidth = gate.measuredWidth
        gate.show(content, on: button)
        let icon = try XCTUnwrap(button.image).size.width
        gate.place(sixColumnBudget, on: button)
        gate.place(sixColumnBudget - 8, on: button)
        let five = try XCTUnwrap(button.image).size.width
        XCTAssertGreaterThan(five, icon)
        let writes = button.writes
        gate.place(sixColumnBudget, on: button)
        content.availableWidth = gate.measuredWidth
        content.items[0] = .init(id: "first", provider: content.items[0].provider, label: "Renamed", value: "99%")
        gate.show(content, on: button)
        XCTAssertEqual(button.writes, writes)
        content.items[0] = .init(id: "first", provider: content.items[0].provider, label: "Renamed", value: "88%")
        gate.show(content, on: button)
        XCTAssertGreaterThan(try XCTUnwrap(button.image).size.width, five)
        content.items[0] = .init(id: "first", provider: content.items[0].provider, label: "Renamed", value: "77%")
        gate.show(content, on: button)
        gate.place(nil, on: button)
        XCTAssertEqual(button.image?.size.width, five)
        XCTAssertEqual(button.accessibilityLabel(), content.accessibilityText)
    }

    func testUnplacedWindowsAreNotMeasurementsOfZeroRoom() {
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 900)
        let frame = CGRect(x: 659, y: 876, width: 100, height: 24)
        let right = CGRect(x: 385, y: 870, width: 815, height: 30)
        XCTAssertNil(MenuBarStripLayout.availableWidth(window: frame, screen: nil, rightOfNotch: right))
        XCTAssertNil(MenuBarStripLayout.availableWidth(window: .zero, screen: screen, rightOfNotch: right))
        let parked = CGRect(x: 7, y: -23, width: 24, height: 24)
        XCTAssertNil(MenuBarStripLayout.availableWidth(window: parked, screen: screen, rightOfNotch: right))
        XCTAssertNil(MenuBarStripLayout.availableWidth(window: frame.offsetBy(dx: 541, dy: 0), screen: screen, rightOfNotch: right))
        XCTAssertEqual(MenuBarStripLayout.availableWidth(window: frame, screen: screen, rightOfNotch: right), 350)
        XCTAssertEqual(MenuBarStripLayout.availableWidth(window: frame.offsetBy(dx: -8, dy: 0), screen: screen, rightOfNotch: right), 342)
    }

    func testEquivalentPixelsOnlyUpdateVoiceOverIncludingWhenPrivacyHidesTheReadings() {
        let button = Button()
        var gate = StatusItemController.StripGate()
        var content = crowdedStrip
        content.availableWidth = sixColumnBudget
        gate.place(content.availableWidth, on: button)
        gate.show(content, on: button)
        let writes = button.writes
        gate.place(content.availableWidth + 1, on: button)
        content.availableWidth = gate.measuredWidth
        content.items[0] = .init(id: "first", provider: content.items[0].provider, label: "Renamed", value: "99%")
        content.items[7] = .init(id: "last", provider: content.items[7].provider, label: "Weekly", value: "41%")
        gate.show(content, on: button)
        XCTAssertEqual(button.writes, writes)
        XCTAssertEqual(button.image?.accessibilityDescription, content.accessibilityText)
        XCTAssertEqual(button.accessibilityLabel(), content.accessibilityText)

        gate.place(0, on: button)
        let iconWrites = button.writes
        content = MenuBarContent(availableWidth: 0)
        gate.show(content, on: button)
        XCTAssertEqual(button.writes, iconWrites)
        XCTAssertNil(button.image?.accessibilityDescription)
        XCTAssertFalse(button.accessibilityLabel()?.contains("Renamed") == true)
        content.updateAvailable = true
        gate.show(content, on: button)
        XCTAssertEqual(button.writes, iconWrites + 1)
        XCTAssertEqual(button.image?.accessibilityDescription, content.accessibilityText)
    }

    private final class Button: NSButton {
        private(set) var writes = 0
        override var image: NSImage? { didSet { writes += 1 } }
    }

    private var crowdedStrip: MenuBarContent {
        MenuBarContent(items: (0..<8).map { index in
            .init(id: "\(index).session", provider: Provider(id: "\(index)", kind: .claude), label: "Session", value: "99%")
        })
    }

    private var sixColumnBudget: CGFloat {
        MenuBarStripLayout.columns(for: crowdedStrip).prefix(6).reduce(1) { $0 + $1.totalWidth }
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
