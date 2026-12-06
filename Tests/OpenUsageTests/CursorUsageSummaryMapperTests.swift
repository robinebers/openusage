import XCTest
@testable import OpenUsage

final class CursorUsageSummaryMapperTests: XCTestCase {
    func testRejectsResponseWithoutUsableMetrics() {
        XCTAssertThrowsError(try CursorUsageSummaryMapper.map(
            summary: ["individualUsage": ["plan": ["limit": 0]]],
            requestUsage: nil,
            planName: nil,
            unavailableMessage: "unavailable"
        ))
    }
}
