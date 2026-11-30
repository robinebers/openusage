import XCTest
@testable import MyUsageCLI

final class CLIArgumentsTests: XCTestCase {
    func testParsesProviderAndForce() throws {
        let parsed = try CLIArguments.parse(["Codex", "--force"])
        XCTAssertEqual(parsed.providerID, "codex")
        XCTAssertTrue(parsed.force)
    }

    func testRejectsUnknownOptionsAndMultipleProviders() {
        XCTAssertThrowsError(try CLIArguments.parse(["--json"]))
        XCTAssertThrowsError(try CLIArguments.parse(["claude", "codex"]))
    }

    func testParsesMCPSubcommandAlone() throws {
        XCTAssertTrue(try CLIArguments.parse(["mcp"]).runMCP)
        XCTAssertThrowsError(try CLIArguments.parse(["mcp", "codex"]))
        XCTAssertThrowsError(try CLIArguments.parse(["mcp", "--force"]))
    }
}
