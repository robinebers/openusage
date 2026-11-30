import XCTest
import MyUsage
@testable import MyUsageCLI

@MainActor
final class MCPServerTests: XCTestCase {
    private func server(
        _ read: @escaping MCPServer.Reader = { _, _ in (Data(#"{"providers":{}}"#.utf8), []) }
    ) -> MCPServer {
        MCPServer(version: "test", read: read)
    }

    private func send(_ server: MCPServer, _ json: String) async throws -> [String: Any] {
        let response = await server.handle(Data(json.utf8))
        let data = try XCTUnwrap(response)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testInitializeNegotiatesProtocolAndAdvertisesTools() async throws {
        let response = try await send(server(), #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#)
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, "2025-03-26")
        XCTAssertNotNil((result["capabilities"] as? [String: Any])?["tools"])

        let unknown = try await send(server(), #"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#)
        XCTAssertEqual((unknown["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-06-18")
    }

    func testNotificationsGetNoResponse() async {
        let response = await server().handle(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8))
        XCTAssertNil(response)
    }

    func testToolsListExposesGetLimits() async throws {
        let response = try await send(server(), #"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#)
        let tools = try XCTUnwrap((response["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.map { $0["name"] as? String }, ["get_limits"])
        XCTAssertEqual(response["id"] as? String, "a")
    }

    func testGetLimitsPassesArgumentsAndReturnsEnvelope() async throws {
        var received: (String?, Bool)?
        let srv = server { provider, force in
            received = (provider, force)
            return (Data(#"{"schema":"openusage.limits.v1"}"#.utf8), ["codex: timeout"])
        }
        let response = try await send(srv, #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_limits","arguments":{"provider":"Codex","force":true}}}"#)
        XCTAssertEqual(received?.0, "codex")
        XCTAssertEqual(received?.1, true)
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        XCTAssertEqual(content.first?["text"] as? String, #"{"schema":"openusage.limits.v1"}"#)
        XCTAssertEqual(content.count, 2)
        XCTAssertEqual(result["isError"] as? Bool, false)
    }

    func testGetLimitsReportsReaderErrorsAsToolErrors() async throws {
        let srv = server { _, _ in throw UsageReaderError.unknownProvider("nope") }
        let response = try await send(srv, #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"get_limits","arguments":{"provider":"nope"}}}"#)
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        XCTAssertEqual(result["isError"] as? Bool, true)
    }

    func testInvalidInputReturnsJSONRPCErrors() async throws {
        let parse = try await send(server(), "not json")
        XCTAssertEqual((parse["error"] as? [String: Any])?["code"] as? Int, -32700)

        let method = try await send(server(), #"{"jsonrpc":"2.0","id":5,"method":"resources/list"}"#)
        XCTAssertEqual((method["error"] as? [String: Any])?["code"] as? Int, -32601)

        let tool = try await send(server(), #"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"delete_everything"}}"#)
        XCTAssertEqual((tool["error"] as? [String: Any])?["code"] as? Int, -32602)
    }
}
