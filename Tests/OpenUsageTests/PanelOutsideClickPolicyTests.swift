import XCTest
@testable import OpenUsage

final class PanelOutsideClickPolicyTests: XCTestCase {
    func testOnlyThePanelsOwnClicksAndClicksInMenusOrPopoversKeepItOpen() {
        let clicks: [(isOwnClick: Bool, windowTypeName: String?, keepsOpen: Bool)] = [
            (true, nil, true),
            (true, "NSWindow", true),
            (false, "NSMenuWindow", true),
            (false, "_NSPopoverWindow", true),
            (false, "privateMENUwindow", true),
            (false, "myPOPOVERwindow", true),
            (false, nil, false),
            (false, "NSWindow", false)
        ]
        for click in clicks {
            XCTAssertEqual(
                PanelOutsideClickPolicy.keepsOpen(isOwnClick: click.isOwnClick, windowTypeName: click.windowTypeName),
                click.keepsOpen,
                "\(click)"
            )
        }
    }

    /// A button frame a few points shorter than its menu bar, the way AppKit lays it out: the
    /// screen tops out at y=1000 but the 24pt button frame ends at y=996.
    private let buttonFrame = NSRect(x: 100, y: 972, width: 40, height: 24)
    private let screenTop: CGFloat = 1000

    func testAClickOnTheButtonOrInTheStripAboveItHits() {
        let hits: [(name: String, point: NSPoint, frame: NSRect, screenTop: CGFloat?)] = [
            ("the top of the screen, with geometry captured live",
             NSPoint(x: 4122.98046875, y: 1555), NSRect(x: 4061, y: 1529, width: 242.5, height: 22), 1555),
            ("inside the button", NSPoint(x: 120, y: 984), buttonFrame, screenTop),
            ("the button's top edge, without a screen", NSPoint(x: 120, y: buttonFrame.maxY), buttonFrame, nil)
        ]
        for hit in hits {
            XCTAssertTrue(PanelOutsideClickPolicy.pointHitsStatusButton(hit.point, buttonFrame: hit.frame, screenTop: hit.screenTop), hit.name)
        }
    }

    func testAClickOutsideTheButtonsEdgesAndTopStripOrOnAnEmptyFrameMisses() {
        let misses: [(point: NSPoint, frame: NSRect, screenTop: CGFloat?)] = [
            (NSPoint(x: 99, y: 984), buttonFrame, screenTop),
            (NSPoint(x: 141, y: 984), buttonFrame, screenTop),
            (NSPoint(x: 150, y: screenTop), buttonFrame, screenTop),
            (NSPoint(x: 120, y: 971), buttonFrame, screenTop),
            (.zero, .zero, nil)
        ]
        for miss in misses {
            XCTAssertFalse(PanelOutsideClickPolicy.pointHitsStatusButton(miss.point, buttonFrame: miss.frame, screenTop: miss.screenTop), "\(miss.point)")
        }
    }
}
