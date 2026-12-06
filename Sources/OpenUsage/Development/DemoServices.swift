#if OPENUSAGE_DEVELOPMENT
import Foundation

/// A second boundary behind the disabled demo controls. This client never constructs a URLSession.
struct DemoHTTPClient: HTTPClient {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        AppLog.error(.http, "Blocked a provider request while Sample Data is on")
        throw ProviderError.unavailable("Provider connections are unavailable while Sample Data is on.")
    }
}

@MainActor
final class DemoTelemetrySink: TelemetrySink {
    func capture(_ event: String, _ properties: [String: Any]) {}
    func flush() {}
}
#endif
