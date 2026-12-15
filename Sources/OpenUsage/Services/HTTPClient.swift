import Foundation

struct HTTPRequest: Sendable {
    var method: String
    var url: URL
    var headers: [String: String] = [:]
    var body: Data?
    var timeout: TimeInterval = 15
    var allowsRedirects = true
}

struct HTTPResponse: Sendable {
    var statusCode: Int
    var headers: [String: String]
    var body: Data

    var isSuccess: Bool { (200..<300).contains(statusCode) }

    func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }

    var date: Date? {
        header("Date").flatMap { Self.httpDateFormatter.date(from: $0.trimmed) }
    }

    func retryAfter(now: Date) -> TimeInterval? {
        guard let value = header("Retry-After")?.trimmingCharacters(in: .whitespaces) else { return nil }
        let seconds = TimeInterval(value) ?? Self.httpDateFormatter.date(from: value).map { $0.timeIntervalSince(now) }
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        return min(seconds, RefreshSetting.failureBackoffCap)
    }

    private static let httpDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter
    }()
}

protocol HTTPClient: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// The requests every provider and sign-in sends. `bearer` adds `Authorization: Bearer …`.
extension HTTPClient {
    func get(
        _ url: URL, bearer: String? = nil, headers: [String: String] = [:],
        timeout: TimeInterval = 15, allowsRedirects: Bool = true
    ) async throws -> HTTPResponse {
        try await send(HTTPRequest(
            method: "GET", url: url, headers: Self.headers(headers, bearer: bearer),
            timeout: timeout, allowsRedirects: allowsRedirects
        ))
    }

    /// A POST of `json`: a JSON object, written with sorted keys, or JSON already encoded as `Data`. No body
    /// when nil.
    func post(
        _ url: URL, json: Any? = nil, bearer: String? = nil, headers: [String: String] = [:], timeout: TimeInterval = 15
    ) async throws -> HTTPResponse {
        var headers = Self.headers(headers, bearer: bearer)
        var body: Data?
        if let json {
            body = try json as? Data ?? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
            headers["Content-Type"] = "application/json"
        }
        return try await send(HTTPRequest(method: "POST", url: url, headers: headers, body: body, timeout: timeout))
    }

    /// A POST of form fields, sorted by name, that asks for JSON back.
    func postForm(_ url: URL, _ fields: [String: String], headers: [String: String] = [:]) async throws -> HTTPResponse {
        let body = fields.map { "\($0.key)=\($0.value.urlFormEncoded)" }.sorted().joined(separator: "&")
        let formHeaders = ["Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json"]
        return try await send(HTTPRequest(method: "POST", url: url, headers: formHeaders.merging(headers) { $1 }, body: Data(body.utf8)))
    }

    private static func headers(_ headers: [String: String], bearer: String?) -> [String: String] {
        var headers = headers
        if let bearer { headers["Authorization"] = "Bearer \(bearer)" }
        return headers
    }
}

struct URLSessionHTTPClient: HTTPClient {
    private static let session = URLSession(configuration: sessionConfiguration(proxy: ProxyConfig.load()))

    static func sessionConfiguration(proxy: ProxyConfig?) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.proxyConfigurations = proxy.map { [$0.proxyConfiguration] } ?? []
        return configuration
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url, timeoutInterval: request.timeout)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        urlRequest.allHTTPHeaderFields = request.headers

        let start = ContinuousClock.now
        let delegate = request.allowsRedirects ? nil : NoRedirects.shared
        let (data, response) = try await Self.session.data(for: urlRequest, delegate: delegate)
        guard let http = response as? HTTPURLResponse else { throw ProviderError.invalidResponse }

        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            headers[String(describing: key).lowercased()] = String(describing: value)
        }
        let result = HTTPResponse(statusCode: http.statusCode, headers: headers, body: data)
        AppLog.debug(.http, Self.diagnostic(for: request, response: result, duration: ContinuousClock.now - start))
        return result
    }

    static func diagnostic(for request: HTTPRequest, response: HTTPResponse, duration: Duration) -> String {
        let milliseconds = Int((duration / .milliseconds(1)).rounded())
        let endpoint = (request.url.host() ?? "") + request.url.path()
        return "\(request.method) \(endpoint) -> \(response.statusCode) (\(milliseconds) ms)"
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    static let shared = NoRedirects()

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
