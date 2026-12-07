import XCTest
@testable import OpenUsage

final class HTTPClientRequestTests: XCTestCase {
    /// Sorted keys make a request body the same bytes on every launch.
    func testAJSONBodyIsWrittenWithSortedKeys() async throws {
        let http = RoutingHTTPClient { _ in .json("{}") }
        let json: [String: Any] = [
            "scope": "s", "grant_type": "g", "code": "c", "state": "t", "redirect_uri": "r", "verifier": "v",
            "client": ["id": 2, "app": 1]
        ]

        _ = try await http.post(XCTUnwrap(URL(string: "https://example.com/token")), json: json)

        let body = try XCTUnwrap(http.requests.first?.body)
        XCTAssertEqual(
            String(decoding: body, as: UTF8.self),
            #"{"client":{"app":1,"id":2},"code":"c","grant_type":"g","redirect_uri":"r","scope":"s","state":"t","verifier":"v"}"#
        )
    }
}
