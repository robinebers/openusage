@testable import OpenUsage
import XCTest
@testable import OpenUsageCLI

@MainActor
final class CLIRefreshWaiterTests: XCTestCase {
    func testCompletionTimeoutCoversEveryAttemptAndOfflineRetryDelay() {
        let waiter = CLIRefreshWaiter(channel: ReplyChannel { _ in [] })
        var budget = WidgetDataStore.defaultProviderRefreshTimeout
        for delay in RefreshSetting.offlineRetryDelays {
            budget += delay + WidgetDataStore.defaultProviderRefreshTimeout
        }
        XCTAssertGreaterThan(waiter.completionTimeout, budget)
    }

    func testOtherRequestsRepliesDoNotAcknowledgeThisRequest() {
        let channel = ReplyChannel { _ in [.accepted(UUID()), .done(UUID(), [:])] }
        let waiter = CLIRefreshWaiter(channel: channel, acknowledgementTimeout: 0.01, completionTimeout: 0.01)
        XCTAssertEqual(waiter.request(providerID: nil), .unavailable)
    }

    func testAcknowledgementAloneTimesOut() {
        let channel = ReplyChannel { [.accepted($0), .done(UUID(), [:])] }
        let waiter = CLIRefreshWaiter(channel: channel, acknowledgementTimeout: 0.01, completionTimeout: 0.01)
        XCTAssertEqual(waiter.request(providerID: nil), .timedOut)
    }

    func testACompletionWithoutAcknowledgementDoesNotClaimSuccess() {
        let channel = ReplyChannel { [.done($0, [:])] }
        let waiter = CLIRefreshWaiter(channel: channel, acknowledgementTimeout: 0.01, completionTimeout: 0.01)
        XCTAssertEqual(waiter.request(providerID: nil), .unavailable)
    }

    func testCompletionUsesTheMatchingRequestEvenWhenOtherRepliesArrive() {
        let channel = ReplyChannel { [.accepted($0), .done(UUID(), [:]), .done($0, ["codex@12345678": .refreshed])] }
        let waiter = CLIRefreshWaiter(channel: channel, acknowledgementTimeout: 0.01, completionTimeout: 0.01)
        XCTAssertEqual(waiter.request(providerID: "codex"), .done(["codex@12345678": .refreshed]))
        XCTAssertEqual(channel.providerID, "codex")
    }

    func testSuccessRequiresEverySelectedReadingInTheUpdatedCache() {
        let reply = CLIRefreshWaiter.Reply.done(["a": .refreshed, "b": .cacheHit])
        let fetchedAt = ["a": Date() - 61, "b": Date() - 60.5]
        XCTAssertEqual(OpenUsageCLI.refreshWarnings(reply, ids: ["a", "b"], fetchedAt: fetchedAt), [])
        let missing = OpenUsageCLI.refreshWarnings(reply, ids: ["a", "b"], fetchedAt: ["a": Date()])
        XCTAssertEqual(missing, ["b: no recent reading in the cache"])
    }

    func testWarnsForRateLimitsAndMissingReplies() {
        let reply = CLIRefreshWaiter.Reply.done(["a": .rateLimited])
        let warnings = OpenUsageCLI.refreshWarnings(reply, ids: ["a", "b"], fetchedAt: [:])
        XCTAssertEqual(warnings.map { $0.prefix(2) }, ["a:", "b:"])
        XCTAssertTrue(warnings.contains { $0.contains("rate limit") })
    }
}

@MainActor
private final class ReplyChannel: CLIRefreshTransport {
    private let replies: (UUID) -> [CLIRefreshMessage]
    private var receive: (@MainActor (CLIRefreshMessage) -> Void)?
    private(set) var providerID: String?

    init(replies: @escaping (UUID) -> [CLIRefreshMessage]) { self.replies = replies }

    func observe(_ receive: @escaping @MainActor (CLIRefreshMessage) -> Void) { self.receive = receive }

    func post(_ message: CLIRefreshMessage) {
        guard case .request(let id, let token) = message else { return XCTFail("Expected a request") }
        providerID = token
        for reply in replies(id) { receive?(reply) }
    }
}
