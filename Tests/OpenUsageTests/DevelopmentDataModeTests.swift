#if OPENUSAGE_DEVELOPMENT
import Foundation
import XCTest
@testable import OpenUsage

@MainActor
final class DevelopmentDataModeTests: XCTestCase {
    private let appDirectory = URL(fileURLWithPath: "/private/tmp/openusage-dev-fixture/dist", isDirectory: true)
    private let normal = DevelopmentDataMode.normalBundleID
    private let demo = DevelopmentDataMode.demoBundleID

    private var launches: [URL] = []
    private var terminations = 0

    /// A mode running as `source` from `bundle`, beside an app that identifies as `destination`. It counts
    /// what it opens and whether it quits, and `open` stands in for the launch itself.
    private func makeMode(
        from source: String? = DevelopmentDataMode.normalBundleID,
        to destination: String? = DevelopmentDataMode.demoBundleID,
        bundle: String = "OpenUsage.app",
        open: @escaping @MainActor () async throws -> Void = {}
    ) -> DevelopmentDataMode {
        DevelopmentDataMode(
            bundleIdentifier: source,
            bundleURL: appDirectory.appendingPathComponent(bundle, isDirectory: true),
            identifierOfBundle: { _ in destination },
            openApplication: { url in
                self.launches.append(url)
                try await open()
            },
            terminate: { self.terminations += 1 }
        )
    }

    func testSwitchingToSampleDataOpensTheDemoBeforeTerminatingTheCurrentApp() async {
        let held = HeldResponse()
        let mode = makeMode(open: { await held.hold() })

        XCTAssertTrue(mode.isAvailable)
        XCTAssertFalse(mode.isOn)
        let pending = Task { await mode.switchToSampleData(true) }
        await held.waitUntilHeld()

        XCTAssertTrue(mode.isSwitching)
        XCTAssertEqual(launches, [appDirectory.appendingPathComponent("OpenUsage Demo.app", isDirectory: true)])
        XCTAssertEqual(terminations, 0, "the current app must survive until its replacement opens")

        await held.release()
        await pending.value
        XCTAssertEqual(terminations, 1)
        XCTAssertFalse(mode.isSwitching)
        XCTAssertFalse(mode.isOn, "the source identity stays normal until the replacement app takes over")
        XCTAssertNil(mode.errorMessage)
    }

    func testSwitchingOffReturnsToTheNormalDevelopmentAppWithoutADemoArgument() async {
        let mode = makeMode(from: demo, to: normal, bundle: "OpenUsage Demo.app")

        XCTAssertTrue(mode.isOn)
        await mode.switchToSampleData(false)

        XCTAssertEqual(launches, [appDirectory.appendingPathComponent("OpenUsage.app", isDirectory: true)])
        XCTAssertEqual(terminations, 1)
        XCTAssertNil(mode.errorMessage)
    }

    func testARequestThatCannotOrNeedNotSwitchOpensAndQuitsNothing() async {
        let production = "com.robinebers.openusage"
        let cases: [(name: String, source: String?, destination: String?, sampleData: Bool, isAvailable: Bool, reportsAnError: Bool)] = [
            ("no app at the destination", normal, nil, true, true, true),
            ("the production app at the destination", normal, production, true, true, true),
            ("this app at the destination", normal, normal, true, true, true),
            ("running with no identity", nil, demo, true, false, true),
            ("running as the production app", production, demo, true, false, true),
            ("running as another app", "org.example.other", demo, true, false, true),
            ("already on real data", normal, nil, false, true, false),
            ("already on sample data", demo, nil, true, true, false)
        ]
        for item in cases {
            launches = []
            terminations = 0
            let mode = makeMode(from: item.source, to: item.destination)

            XCTAssertEqual(mode.isAvailable, item.isAvailable, item.name)
            await mode.switchToSampleData(item.sampleData)

            XCTAssertEqual(launches, [], "\(item.name): the source and destination identifiers must be checked before launch")
            XCTAssertEqual(terminations, 0, item.name)
            XCTAssertFalse(mode.isSwitching, item.name)
            XCTAssertEqual(mode.errorMessage != nil, item.reportsAnError, item.name)
        }
    }

    func testAFailedLaunchKeepsTheSourceAppOpenAndShowsAnError() async {
        let mode = makeMode(open: { throw LaunchFailure.refused })

        await mode.switchToSampleData(true)

        XCTAssertEqual(launches.count, 1)
        XCTAssertEqual(terminations, 0)
        XCTAssertFalse(mode.isSwitching)
        XCTAssertFalse(mode.isOn)
        XCTAssertNotNil(mode.errorMessage)
    }

    func testASecondRequestCannotStartAnotherLaunchWhileTheFirstIsPending() async {
        let held = HeldResponse()
        let mode = makeMode(open: { await held.hold() })

        let first = Task { await mode.switchToSampleData(true) }
        await held.waitUntilHeld()
        await mode.switchToSampleData(true)
        await mode.switchToSampleData(false)
        XCTAssertEqual(launches.count, 1)
        XCTAssertEqual(terminations, 0)

        await held.release()
        await first.value
        XCTAssertEqual(terminations, 1)
    }

    func testTheSettingsBindingStartsTheValidatedSwitch() async throws {
        let mode = makeMode()

        mode.setSampleData(true)
        try await waitUntil { self.terminations == 1 }

        XCTAssertEqual(launches.count, 1)
        XCTAssertNil(mode.errorMessage)
    }

    private enum LaunchFailure: Error {
        case refused
    }
}
#endif
