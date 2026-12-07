import AppKit
import XCTest
@testable import OpenUsage

@MainActor
final class UpdaterControllerTests: XCTestCase {
    /// Finishing a session makes the app an accessory again, which the test undoes: left that way, the test
    /// process could be activated by every window test after this one.
    func testFinishingUpdateSessionClearsIndicator() {
        QuietTestProcess.install()
        let updater = UpdaterController()
        updater.availableUpdateVersion = "0.8.1"

        updater.standardUserDriverWillFinishUpdateSession()
        if !QuietTestProcess.focusTestsRequested { NSApp.setActivationPolicy(.prohibited) }

        XCTAssertNil(updater.availableUpdateVersion)
    }
}
