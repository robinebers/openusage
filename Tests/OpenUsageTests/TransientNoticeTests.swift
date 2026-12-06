import Observation
import XCTest
@testable import OpenUsage

@MainActor
final class TransientNoticeTests: XCTestCase {
    func testCopyingAgainRestartsTheConfirmation() async throws {
        let timeout = Duration.milliseconds(80)
        let notice = TransientNotice(timeout: timeout)
        notice.present()
        let first = try XCTUnwrap(notice.id)
        try await Task.sleep(for: .milliseconds(40))

        let copiedAgain = ContinuousClock.now
        notice.present()
        XCTAssertNotEqual(try XCTUnwrap(notice.id), first, "a repeat shows as a new confirmation")

        let dismissed = expectation(description: "the confirmation clears after the second copy")
        withObservationTracking {
            _ = notice.id
        } onChange: {
            XCTAssertGreaterThanOrEqual(copiedAgain.duration(to: ContinuousClock.now), timeout)
            dismissed.fulfill()
        }
        await fulfillment(of: [dismissed], timeout: 2)
        XCTAssertNil(notice.id)
    }

    func testClosingDismissesTheConfirmationImmediately() {
        let popover = PopoverState()
        popover.shareNotice.present()
        popover.reset()
        XCTAssertNil(popover.shareNotice.id)
    }
}
