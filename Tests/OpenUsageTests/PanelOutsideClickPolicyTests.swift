import XCTest
@testable import OpenUsage

final class PanelOutsideClickPolicyTests: XCTestCase {
    /// A button frame a few points shorter than its menu bar, the way AppKit lays it out: the
    /// screen tops out at y=1000 but the 24pt button frame ends at y=996.
    private let buttonFrame = NSRect(x: 100, y: 972, width: 40, height: 24)
    private let screenTop: CGFloat = 1000

    func testClickAtTopOfScreenWithRealCapturedGeometryHits() {
        XCTAssertTrue(PanelOutsideClickPolicy.pointHitsStatusButton(
            NSPoint(x: 4122.98046875, y: 1555),
            buttonFrame: NSRect(x: 4061, y: 1529, width: 242.5, height: 22),
            screenTop: 1555
        ))
    }

    func testClickInsideStatusButtonHits() {
        XCTAssertTrue(PanelOutsideClickPolicy.pointHitsStatusButton(
            NSPoint(x: 120, y: 984), buttonFrame: buttonFrame, screenTop: screenTop
        ))
    }

    func testClickInsideStatusButtonHitsWithoutAScreen() {
        XCTAssertTrue(PanelOutsideClickPolicy.pointHitsStatusButton(
            NSPoint(x: 120, y: buttonFrame.maxY), buttonFrame: buttonFrame, screenTop: nil
        ))
    }

    func testClicksOutsideButtonEdgesAndTopStripMiss() {
        for point in [
            NSPoint(x: 99, y: 984),
            NSPoint(x: 141, y: 984),
            NSPoint(x: 150, y: screenTop),
            NSPoint(x: 120, y: 971)
        ] {
            XCTAssertFalse(PanelOutsideClickPolicy.pointHitsStatusButton(
                point, buttonFrame: buttonFrame, screenTop: screenTop
            ))
        }
    }

    func testEmptyButtonFrameNeverHits() {
        XCTAssertFalse(PanelOutsideClickPolicy.pointHitsStatusButton(
            .zero, buttonFrame: .zero, screenTop: nil
        ))
    }
}
