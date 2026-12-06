import XCTest
@testable import OpenUsage

@MainActor
final class PanelHeightBridgeTests: XCTestCase {
    func testCoalescesBurstToNewestHeight() async {
        resetBridge()
        defer { resetBridge() }

        var applied: [CGFloat] = []
        let firstApply = expectation(description: "applies coalesced height")
        let secondApply = expectation(description: "does not replay stale heights")
        secondApply.isInverted = true

        MenuBarPopover.applyHeight = { height in
            applied.append(height)
            if applied.count == 1 {
                firstApply.fulfill()
            } else {
                secondApply.fulfill()
            }
        }

        PanelHeightBridge.push(520)
        PanelHeightBridge.push(560)
        PanelHeightBridge.push(600)

        await fulfillment(of: [firstApply], timeout: 1)
        await fulfillment(of: [secondApply], timeout: 0.05)
        XCTAssertEqual(applied, [600])
    }

    func testInvalidateDropsQueuedHeight() async {
        resetBridge()
        defer { resetBridge() }

        let droppedApply = expectation(description: "drops queued height")
        droppedApply.isInverted = true
        MenuBarPopover.applyHeight = { _ in droppedApply.fulfill() }

        PanelHeightBridge.push(600)
        PanelHeightBridge.invalidate()

        await fulfillment(of: [droppedApply], timeout: 0.05)
    }

    func testOpeningAcceptsNewHeightAfterDroppingPreviousSession() async {
        resetBridge()
        defer { resetBridge() }

        var applied: [CGFloat] = []
        let openingApply = expectation(description: "applies this opening's height")
        MenuBarPopover.applyHeight = { height in
            applied.append(height)
            openingApply.fulfill()
        }

        PanelHeightBridge.push(480)
        PanelHeightBridge.invalidate()
        PanelHeightBridge.push(760)

        await fulfillment(of: [openingApply], timeout: 1)
        XCTAssertEqual(applied, [760])
    }

    func testEffectValuePushesEstablishedHeight() async {
        resetBridge()
        defer { resetBridge() }

        var applied: [CGFloat] = []
        let firstApply = expectation(description: "applies established height")
        MenuBarPopover.applyHeight = { height in
            applied.append(height)
            firstApply.fulfill()
        }

        _ = PanelHeightModifier(from: 640, to: 640, progress: 1).effectValue(size: CGSize(width: 320, height: 640))

        await fulfillment(of: [firstApply], timeout: 1)
        XCTAssertEqual(applied, [640])
    }

    func testAReleasedControllerStopsObservingItsPanel() {
        defer { resetBridge() }
        let panel = QuietMenuBarPanel(contentRect: NSRect(x: 0, y: 0, width: PanelMetrics.width, height: 400))
        let defaults = isolatedDefaults()
        weak var observer: AnyObject?
        autoreleasepool {
            let controller = PanelHeightController(panel: panel, defaults: defaults, currentPage: { .priority })
            controller.installBridge()
            observer = (Mirror(reflecting: controller).descendant("sheetObservers") as? [AnyObject])?.first
            XCTAssertNotNil(observer)
        }
        XCTAssertNil(observer, "the notification center still calls the released controller's observers")
    }

    private func resetBridge() {
        PanelHeightBridge.invalidate()
        MenuBarPopover.applyHeight = nil
    }
}
