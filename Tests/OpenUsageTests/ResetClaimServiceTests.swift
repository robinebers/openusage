import XCTest
@testable import OpenUsage

@MainActor
final class ResetClaimServiceTests: XCTestCase {
    @MainActor
    private final class Recorder {
        var refreshes = 0
    }

    private func makeService(
        outcome: ResetClaimOutcome,
        refresh: WidgetDataStore.RefreshOutcome = .refreshed,
        recorder: Recorder,
        refreshed: XCTestExpectation
    ) -> ResetClaimService {
        ResetClaimService(
            accountID: "codex@test",
            items: [],
            claimReset: { _, _ in outcome },
            refreshAccount: {
                defer { recorder.refreshes += 1; refreshed.fulfill() }
                return refresh
            }
        )
    }

    func testClaimRefreshesTheAccountUnlessItFailed() async {
        let outcomes: [ResetClaimOutcome] = [
            .success, .nothingToReset, .noCredit, .unconfirmed, .unavailableNow(until: nil), .failed(.connection)
        ]
        for outcome in outcomes {
            let recorder = Recorder()
            let failed = outcome == .failed(.connection)
            let refreshed = expectation(description: "the post-claim refresh after \(outcome)")
            refreshed.isInverted = failed
            let service = makeService(outcome: outcome, recorder: recorder, refreshed: refreshed)

            let result = await service.claim(Self.credit(expiringAt: Date()), requestID: "redeem-1")

            XCTAssertEqual(result, outcome)
            await fulfillment(of: [refreshed], timeout: failed ? 0.1 : 5)
            XCTAssertEqual(recorder.refreshes, failed ? 0 : 1, "\(outcome)")
        }
    }

    func testThePostClaimRefreshRunsOnceWhateverItReturns() async {
        for refresh in [WidgetDataStore.RefreshOutcome.skipped, .failed, .backedOff] {
            let recorder = Recorder()
            let refreshed = expectation(description: "the post-claim refresh answering \(refresh)")
            let service = makeService(outcome: .success, refresh: refresh, recorder: recorder, refreshed: refreshed)

            _ = await service.claim(Self.credit(expiringAt: Date()), requestID: "redeem-1")

            await fulfillment(of: [refreshed], timeout: 5)
            XCTAssertEqual(recorder.refreshes, 1, "\(refresh)")
        }
    }

    func testContainerServesTheCardsClaimAndForcesItsRefreshPastTheBackoff() async throws {
        let container = makeContainer()
        let codex = try container.accounts.add(kind: .codex, label: "Work", credential: .apiKey("key"))
        var backedOff = false
        for _ in 0..<200 where !backedOff {
            backedOff = await container.dataStore.refresh(providerID: codex.cardID) == .backedOff
            if !backedOff { try await Task.sleep(for: .milliseconds(5)) }
        }
        XCTAssertTrue(backedOff, "the account's failed refresh puts it in the failure backoff")
        XCTAssertNil(container.resetClaim(for: "codex@missing"))

        let service = try XCTUnwrap(container.resetClaim(for: codex.cardID))
        XCTAssertEqual(service.accountID, codex.cardID)
        let refresh = await service.refreshAccount()
        XCTAssertEqual(refresh, .failed, "the post-claim refresh runs despite the backoff")
    }

    func testChatGPTCreditsListAsFullResetsWhateverTheirType() {
        let runtime = AccountProviderRuntime(account: Account(kind: .codex, label: "Work"), vault: InMemoryCredentialVault())
        let expiries = [Date(timeIntervalSince1970: 1_800_000_000), Date(timeIntervalSince1970: 1_800_100_000)]
        let items = runtime.resetClaimService(expiries: expiries) { .refreshed }?.items ?? []
        XCTAssertEqual(items.map(\.kind), [.full, .full])
        XCTAssertEqual(items.map(\.claim), expiries.map(ResetClaimRef.codexCredit))
        XCTAssertTrue(items.allSatisfy(\.usable))
    }

    private static func credit(expiringAt expiry: Date) -> ResetItem {
        ResetItem(kind: .full, expiresAt: expiry, claim: .codexCredit(expiry))
    }

    func testErrorsMapToTheAdviceTheMessageGives() {
        XCTAssertEqual(ResetClaimFailure(ProviderError.signInExpired(.claude)), .signInExpired)
        XCTAssertEqual(ResetClaimFailure(ProviderError.signInExpired(.codex)), .signInExpired)
        XCTAssertEqual(ResetClaimFailure(URLError(.timedOut)), .connection)
        XCTAssertEqual(ResetClaimFailure(ProviderError.connectionFailed), .connection)
        XCTAssertEqual(ResetClaimFailure(ProviderError.unreachable("Can't reach the hub.")), .connection)
        XCTAssertEqual(ResetClaimFailure(ProviderError.requestFailed(500)), .refused)
    }

    func testAResetThatCantBeUsedNowSaysWhenToTryAgain() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let messages: [(TimeInterval?, String)] = [
            (nil, "Resets can't be used right now."),
            (4 * 60, "Resets can't be used right now. Try again soon."),
            (90 * 60, "Resets can't be used right now. Try again in 1h 30m.")
        ]
        for (wait, text) in messages {
            let outcome = ResetClaimOutcome.unavailableNow(until: wait.map(now.addingTimeInterval))
            XCTAssertEqual(outcome.message(now: now), text)
        }
    }

    /// Nothing else would notice two outcomes trading messages.
    func testEachOutcomeKeepsItsOwnMessage() {
        let messages: [(ResetClaimOutcome, String)] = [
            (.success, "Reset claimed. Enjoy!"),
            (.nothingToReset, "Your usage doesn't need a reset yet"),
            (.noCredit, "That reset is no longer available"),
            (.unconfirmed, "Your reset may still be going through. Check again in a minute."),
            (.failed(.signInExpired), "Your sign-in expired. Sign in again from the account's page."),
            (.failed(.notPermitted), "This sign-in can't use resets. Remove the account and add it again."),
            (.failed(.connection), "Couldn't connect. Check your internet connection and try again."),
            (.failed(.refused), "Couldn't reset usage. Please try again.")
        ]
        for (outcome, text) in messages {
            XCTAssertEqual(outcome.message(now: Date()), text, "\(outcome)")
        }
    }
}
