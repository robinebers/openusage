import XCTest
@testable import OpenUsageCLI

final class CLIArgumentsTests: XCTestCase {
    func testParsesNoProviderWhenNoneIsGiven() throws {
        XCTAssertNil(try CLIArguments.parse([]).providerID)
    }

    func testParsesHelpAndVersionFlags() throws {
        XCTAssertTrue(try CLIArguments.parse(["-h"]).showHelp)
        XCTAssertTrue(try CLIArguments.parse(["--help"]).showHelp)
        XCTAssertTrue(try CLIArguments.parse(["-v"]).showVersion)
        XCTAssertTrue(try CLIArguments.parse(["--version"]).showVersion)
    }

    func testAcceptsZeroSevensForceFlag() throws {
        XCTAssertEqual(try CLIArguments.parse(["--force", "Codex"]), CLIArguments(providerID: "codex", force: true))
    }

    func testRefreshIsOptInAndIndependentOfTheLegacyForceFlag() throws {
        XCTAssertFalse(try CLIArguments.parse([]).refresh)
        XCTAssertEqual(try CLIArguments.parse(["--refresh"]), CLIArguments(refresh: true))
        XCTAssertEqual(try CLIArguments.parse(["Codex", "--refresh"]), CLIArguments(providerID: "codex", refresh: true))
        XCTAssertEqual(try CLIArguments.parse(["--refresh", "--force"]), CLIArguments(force: true, refresh: true))
        XCTAssertThrowsError(try CLIArguments.parse(["--refresh", "--now"]))
    }

    func testRejectsUnknownOptionsAndMultipleProviders() {
        XCTAssertThrowsError(try CLIArguments.parse(["--json"]))
        XCTAssertThrowsError(try CLIArguments.parse(["claude", "codex"]))
    }
}
