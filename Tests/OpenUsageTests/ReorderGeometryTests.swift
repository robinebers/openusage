import CoreGraphics
import XCTest
@testable import OpenUsage

final class ReorderGeometryTests: XCTestCase {
    func testARowIsTheTargetOnceThePointerIsAFifthOfTheWayIntoItDraggingDownOrUp() {
        let down = (order: ["dragged", "target"], frames: [
            "dragged": CGRect(x: 0, y: 0, width: 100, height: 40),
            "target": CGRect(x: 0, y: 40, width: 100, height: 40)
        ])
        let up = (order: ["above", "middle", "dragged"], frames: [
            "above": CGRect(x: 0, y: 0, width: 100, height: 40),
            "middle": CGRect(x: 0, y: 40, width: 100, height: 40),
            "dragged": CGRect(x: 0, y: 80, width: 100, height: 40)
        ])
        let cases: [(name: String, list: (order: [String], frames: [String: CGRect]), y: CGFloat, target: String?)] = [
            ("dragging down, short of the threshold", down, 44, nil),
            ("dragging down, past it", down, 48, "target"),
            ("dragging up, short of the threshold", up, 76, nil),
            ("dragging up, past it", up, 72, "middle")
        ]
        for entry in cases {
            let target = reorderTarget(at: CGPoint(x: 20, y: entry.y), in: entry.list.frames, excluding: "dragged", orderedIDs: entry.list.order)
            XCTAssertEqual(target, entry.target, entry.name)
        }
    }
}
