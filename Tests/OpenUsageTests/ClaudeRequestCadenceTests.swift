import XCTest
@testable import OpenUsage

/// Anthropic budgets its usage endpoint per account and answers frequent reset-grants reads with 429s, so
/// a pass reads the grants right behind usage at most once an hour, the profile comes in the
/// secondary-reads slot, a 429 holds every request to the login until its window ends (across a relaunch
/// too), and two cards for one login share one usage read and one grants read.
@MainActor
final class ClaudeRequestCadenceTests: XCTestCase {
    private nonisolated static let start = OpenUsageISO8601.date(from: "2026-10-09T12:00:00.000Z")!

    func testTheLaunchPassReadsUsageAndGrantsAndTheSlotReadsTheProfile() async throws {
        let clock = TestClock(Self.start)
        let http = ClaudeFixtures.anthropic()
        let runtime = try makeRuntime(http: http, clock: clock)
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults(), now: { clock.now })

        await store.refreshAll()
        XCTAssertEqual(kinds(http), ["usage", "grants"])
        XCTAssertEqual(resetsAvailable(store.snapshots[runtime.provider.id]?.lines ?? []), 1, "the launch pass shows the grants")

        clock.set(Self.start.addingTimeInterval(RefreshSetting.interval / 2))
        await store.refreshHourlyReads()
        XCTAssertEqual(kinds(http), ["usage", "grants", "profile"])
        XCTAssertEqual(store.snapshots[runtime.provider.id]?.plan, "Max")
    }

    func testTheGrantsAndTheProfileAreReadHourly() async throws {
        let clock = TestClock(Self.start)
        let http = ClaudeFixtures.anthropic()
        let runtime = try makeRuntime(http: http, clock: clock)

        for minutes in stride(from: 0, to: 60, by: 5) {
            clock.set(Self.start.addingTimeInterval(TimeInterval(minutes) * 60))
            let snapshot = try await runtime.refresh().get()
            clock.set(clock.now.addingTimeInterval(RefreshSetting.interval / 2))
            _ = await runtime.refreshHourlyReads(of: snapshot)
        }
        XCTAssertEqual(kinds(http).filter { $0 != "usage" }, ["grants", "profile"])

        clock.set(Self.start.addingTimeInterval(RefreshSetting.interval / 2 + RefreshSetting.secondaryReadInterval))
        _ = await runtime.refreshHourlyReads(of: try await runtime.refresh().get())
        XCTAssertEqual(kinds(http).filter { $0 != "usage" }, ["grants", "profile", "grants", "profile"])
    }

    func testALaunchFromTheCacheReadsThePlanInTheFirstSlotAndTheGrantsWithTheNextUsageRead() async throws {
        let clock = TestClock(Self.start)
        let http = ClaudeFixtures.anthropic()
        let runtime = try makeRuntime(http: http, clock: clock)
        let cached = ProviderSnapshot(providerID: runtime.provider.id, displayName: runtime.provider.displayName, lines: [])
        runtime.restore(cached)

        _ = await runtime.refreshHourlyReads(of: cached)
        XCTAssertEqual(kinds(http), ["profile"], "a launch served from the cache still reads the plan in the first slot")
        _ = await runtime.refresh()
        XCTAssertEqual(kinds(http), ["profile", "usage", "grants"])
    }

    func testASlotWithNothingDueLeavesTheKeychainAlone() async throws {
        let clock = TestClock(Self.start)
        let vault = StallingVault()
        let runtime = try makeRuntime(http: ClaudeFixtures.anthropic(), clock: clock, vault: vault)
        let snapshot = try await runtime.refresh().get()
        clock.set(Self.start.addingTimeInterval(RefreshSetting.interval / 2))
        _ = await runtime.refreshHourlyReads(of: snapshot)
        let loads = vault.loads

        clock.set(Self.start.addingTimeInterval(RefreshSetting.interval * 3 / 2))
        _ = await runtime.refreshHourlyReads(of: snapshot)

        XCTAssertEqual(vault.loads, loads, "a slot with no profile or grants read due must not read the Keychain item")
    }

    func testAProfileReadCutShortByTheDeadlineIsRetriedInTheNextSlot() async throws {
        let clock = TestClock(Self.start)
        let anthropic = ClaudeFixtures.anthropic()
        let http = RoutingHTTPClient { request in
            if Task.isCancelled { throw CancellationError() }
            return try await anthropic.send(request)
        }
        let runtime = try makeRuntime(http: http, clock: clock)
        let snapshot = try await runtime.refresh().get()

        let cut = Task { await runtime.refreshHourlyReads(of: snapshot) }
        cut.cancel()
        _ = await cut.value
        _ = await runtime.refreshHourlyReads(of: snapshot)

        XCTAssertEqual(kinds(http).filter { $0 == "profile" }.count, 2, "a cancelled read must not hold the plan back for an hour")
    }

    func testARetryAfterOfZeroWaitsFiveMinutesThenTen() async throws {
        let clock = TestClock(Self.start)
        let http = RoutingHTTPClient { _ in .status(429, headers: ["retry-after": "0"]) }
        let runtime = try makeRuntime(http: http, clock: clock)

        _ = await runtime.refresh()
        for (offset, sent) in [(299.0, 1), (300, 2), (899, 2), (900, 3)] {
            clock.set(Self.start.addingTimeInterval(offset))
            let snapshot = await runtime.refresh()
            XCTAssertEqual(http.requests.count, sent, "at \(Int(offset))s")
            XCTAssertNotNil(snapshot.failure, "at \(Int(offset))s")
        }
        clock.set(Self.start.addingTimeInterval(1_000))
        let third = await runtime.refresh()
        XCTAssertEqual(third.failure?.kind, .rateLimited(retryAfter: 1_100), "the third 429 waits 20 minutes")
    }

    func testA429OnTheGrantsReadHoldsEveryRequestToTheLogin() async throws {
        let clock = TestClock(Self.start)
        let http = ClaudeFixtures.anthropic(grants: { .status(429, headers: ["retry-after": "3000"]) })
        let runtime = try makeRuntime(http: http, clock: clock)

        _ = try await runtime.refresh().get()
        clock.set(Self.start.addingTimeInterval(RefreshSetting.interval))
        let gated = await runtime.refresh()

        XCTAssertEqual(kinds(http), ["usage", "grants"])
        XCTAssertEqual(gated.failure?.kind, .rateLimited(retryAfter: 3000 - RefreshSetting.interval))
    }

    func testTheWindowHoldsAcrossARelaunch() async throws {
        let clock = TestClock(Self.start)
        let defaults = isolatedDefaults()
        let http = RoutingHTTPClient { _ in .status(429, headers: ["retry-after": "1800"]) }
        let first = try makeRuntime(http: http, clock: clock, defaults: defaults)
        await WidgetDataStore.forTesting([first], defaults: defaults, now: { clock.now }).refreshAll()
        XCTAssertEqual(http.requests.count, 1)

        clock.set(Self.start.addingTimeInterval(600))
        let relaunched = relaunch(first, defaults: defaults).store
        await relaunched.refreshAll()

        XCTAssertEqual(http.requests.count, 1, "nothing goes to the login inside its window")
        let retryAt = Self.start.addingTimeInterval(1800)
        XCTAssertEqual(
            relaunched.stalenessHint(for: first.account.cardID),
            "Claude asked OpenUsage to wait. Retrying at \(Formatters.compactClock(retryAt, now: clock.now))."
        )
    }

    func testTwoCardsForOneLoginSendOneUsageRequestAndOneGrantsRequest() async throws {
        let clock = TestClock(Self.start)
        let http = RoutingHTTPClient { request in
            try await Task.sleep(for: .milliseconds(100))
            return Self.usage()
        }
        let sessions = ClaudeSessions()
        let runtimes = try ["Work", "Again"].map { label in
            let account = Account(kind: .claude, label: label)
            let vault = InMemoryCredentialVault()
            try vault.save(.oauth(OAuthTokens(accessToken: "token-\(label)", extras: [OAuthTokens.identityKey: "acct/org"])), for: account.id)
            return AccountProviderRuntime(account: account, vault: vault, http: http, now: { clock.now }, claudeSessions: sessions)
        }
        let store = WidgetDataStore.forTesting(runtimes, defaults: isolatedDefaults(), now: { clock.now })

        await store.refreshAll()

        XCTAssertEqual(http.requests.filter { !$0.isClaudeResetGrantsCheck }.count, 1)
        XCTAssertEqual(http.requests.filter(\.isClaudeResetGrantsCheck).count, 1, "the second card waits for the first card's grants read")
        for runtime in runtimes {
            XCTAssertEqual(store.snapshots[runtime.provider.id]?.line(label: "Session"), .percent("Session", 42, resetsAt: Self.farFuture, periodMs: MetricPeriod.sessionMs))
        }
    }

    func testASuccessThatStartedBeforeA429KeepsThe429sWindow() async throws {
        let sessions = ClaudeSessions()
        let session = sessions.session(for: "acct/org")
        let slowRead = HeldResponse()
        let slow = Task {
            try await session.send(at: Self.start) {
                await slowRead.hold()
                return Self.usage()
            }
        }
        await slowRead.waitUntilHeld()
        do {
            _ = try await session.send(at: Self.start) { .status(429, headers: ["retry-after": "600"]) }
            XCTFail("a 429 was accepted")
        } catch {}
        await slowRead.release()
        _ = try await slow.value

        XCTAssertEqual(session.wait(at: Self.start), 600, "a success sent before the 429 ended its window")
    }

    func testAForcedRefreshReadsTheGrantsOnlyOnceTheLastCheckIsFifteenMinutesOld() async throws {
        let clock = TestClock(Self.start)
        let http = ClaudeFixtures.anthropic()
        let runtime = try makeRuntime(http: http, clock: clock)
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults(), now: { clock.now })
        await store.refreshAll()
        await store.refreshHourlyReads()

        clock.set(Self.start.addingTimeInterval(5 * 60))
        await store.refreshAll(force: true)
        XCTAssertEqual(kinds(http), ["usage", "grants", "profile", "usage", "profile"])

        clock.set(Self.start.addingTimeInterval(RefreshSetting.forcedResetGrantsMinimumAge))
        await store.refreshAll(force: true)
        XCTAssertEqual(kinds(http).suffix(3), ["usage", "grants", "profile"])
    }

    func testAClaimRefreshesTheMetersAtOnceWithoutAGrantsRead() async throws {
        let clock = TestClock(Self.start)
        let http = ClaudeFixtures.anthropic(claim: { _ in .json(#"{"result":"reset","resets_left":0,"cleared":["five_hour"]}"#) })
        let runtime = try makeRuntime(http: http, clock: clock)
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults(), now: { clock.now })
        await store.refreshAll()
        await store.refreshHourlyReads()
        let refreshed = expectation(description: "the post-claim refresh")
        let service = try XCTUnwrap(runtime.resetClaimService {
            defer { refreshed.fulfill() }
            return await store.refresh(providerID: runtime.provider.id, force: true)
        })
        let sentBefore = http.requests.count

        let outcome = await service.claim(ResetItem(kind: .full, expiresAt: Self.start, claim: .claudeGrant("g")), requestID: "redeem-1")
        await fulfillment(of: [refreshed], timeout: 1)

        XCTAssertEqual(outcome, .success)
        XCTAssertEqual(kinds(http).dropFirst(sentBefore), ["claim", "usage"])
        XCTAssertEqual(resetsAvailable(store.snapshots[runtime.provider.id]?.lines ?? []), 0)
    }

    func testSpendingAGrantsLastResetLetsTheNextGrantBeClaimedAfterTheNextGrantsRead() async throws {
        let clock = TestClock(Self.start)
        let claimed = TestSwitch(false)
        let http = ClaudeFixtures.anthropic(
            grants: {
                let (left, next) = claimed.value ? (0, "b") : (1, "a")
                return .json(#"{"cedar_ember":{"eligible":true,"grants":[{"id":"a","resets_left":\#(left)},{"id":"b","resets_left":1}],"next_grant_id":"\#(next)"}}"#)
            },
            claim: { _ in
                claimed.value = true
                return .json(#"{"result":"reset","resets_left":0,"cleared":["five_hour"]}"#)
            }
        )
        let runtime = try makeRuntime(http: http, clock: clock)
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults(), now: { clock.now })
        await store.refreshAll()
        await store.refreshHourlyReads()
        let refreshed = expectation(description: "the post-claim refresh")
        let service = try XCTUnwrap(runtime.resetClaimService {
            defer { refreshed.fulfill() }
            return await store.refresh(providerID: runtime.provider.id, force: true)
        })
        let outcome = await service.claim(ResetItem(kind: .full, expiresAt: Self.start, claim: .claudeGrant("a")), requestID: "redeem-1")
        await fulfillment(of: [refreshed], timeout: 1)
        XCTAssertEqual(outcome, .success)

        clock.set(Self.start.addingTimeInterval(RefreshSetting.interval))
        await store.refreshAll()

        let status = runtime.claude.session?.resetGrants.check?.status
        XCTAssertNil(status?.claimableGrant("a"), "grant a's last reset is spent")
        XCTAssertNotNil(status?.claimableGrant("b"), "grant b's reset stays after the next pass's grants read")
    }

    func testTheHeldResetsRowDropsAGrantOnceItsDeadlinePasses() async throws {
        let clock = TestClock(Self.start)
        let deadline = Self.start.addingTimeInterval(10 * 60)
        let http = ClaudeFixtures.anthropic(grants: { ClaudeFixtures.grants(resetsLeft: 1, endsAt: deadline) })
        let runtime = try makeRuntime(http: http, clock: clock)

        let first = try await runtime.refresh().get()
        clock.set(Self.start.addingTimeInterval(15 * 60))
        let later = try await runtime.refresh().get()

        XCTAssertEqual(resetsAvailable(first.lines), 1)
        XCTAssertEqual(resetsAvailable(later.lines), 0)
    }

    func testAFailedGrantsReadKeepsTheLastRowForTheHour() async throws {
        let clock = TestClock(Self.start)
        let down = TestSwitch(false)
        let http = ClaudeFixtures.anthropic(grants: {
            down.value ? .status(500) : ClaudeFixtures.grants(resetsLeft: 1)
        })
        let runtime = try makeRuntime(http: http, clock: clock)
        _ = try await runtime.refresh().get()

        down.value = true
        clock.set(Self.start.addingTimeInterval(RefreshSetting.secondaryReadInterval))
        let failed = try await runtime.refresh().get()
        clock.set(clock.now.addingTimeInterval(RefreshSetting.interval))
        let next = try await runtime.refresh().get()

        XCTAssertEqual(resetsAvailable(failed.lines), 1, "the row the last good read showed stays")
        XCTAssertEqual(resetsAvailable(next.lines), 1)
        XCTAssertEqual(kinds(http).filter { $0 == "grants" }.count, 2, "a failed read waits for the next hour")
    }

    func testAGrantsReadThatFailsBeforeAnyAnswerKeepsTheCachedRowAndRetriesOnTheNextPass() async throws {
        let clock = TestClock(Self.start)
        let offline = TestSwitch(true)
        let online = ClaudeFixtures.anthropic(grants: {
            Self.weeklyGrant(resetsLeft: 1, then: #"{"id":"f","type":"full","gives_back_weekly":true,"clears":["seven_day_overage_included"],"resets_left":1,"ends_at":"2099-02-01T00:00:00Z","usable_now":true}"#)
        })
        let http = RoutingHTTPClient { request in
            if offline.value, request.isClaudeResetGrantsCheck { throw URLError(.notConnectedToInternet) }
            return try await online.send(request)
        }
        let runtime = try makeRuntime(http: http, clock: clock)
        let expiries = ["2099-01-01T00:00:00Z", "2099-02-01T00:00:00Z"].compactMap(OpenUsageISO8601.date(from:))
        let cached = ProviderSnapshot(providerID: runtime.provider.id, displayName: runtime.provider.displayName, lines: [
            .values(label: MetricLine.resetsLabel, values: [MetricValue(number: 2, kind: .count, label: "available")], expiriesAt: expiries)
        ])
        runtime.restore(cached)

        let atWake = try await runtime.refresh().get()
        offline.value = false
        clock.set(clock.now.addingTimeInterval(RefreshSetting.interval))
        _ = try await runtime.refresh().get()

        let items = runtime.resetClaimService(refreshAccount: { .refreshed })?.items ?? []
        let rows = RateLimitResetsDetail.content(count: 2, expiries: expiries, items: items).entries
        XCTAssertEqual(atWake.line(label: MetricLine.resetsLabel), cached.lines.first, "the cached row stays while the grants read can't connect")
        XCTAssertEqual(rows.map { $0.item?.kind.title }, ["Weekly Reset", "Fable Reset"], "the next pass reads the kinds")
        XCTAssertEqual(items.map(\.usable), [true, true], "and each reset can be used")
    }

    func testSavedResetKindsShowAtLaunchAndUseChecksTheGrantFreshBeforeSpending() async throws {
        let clock = TestClock(Self.start)
        let defaults = isolatedDefaults()
        let left = TestSwitch(1)
        let reachable = TestSwitch(true)
        let anthropic = ClaudeFixtures.anthropic(
            grants: { Self.weeklyGrant(resetsLeft: left.value) },
            claim: { _ in .json(#"{"result":"reset","resets_left":0}"#) }
        )
        let http = RoutingHTTPClient { request in
            guard reachable.value else { throw URLError(.notConnectedToInternet) }
            return try await anthropic.send(request)
        }
        let first = try makeRuntime(http: http, clock: clock, defaults: defaults)
        await WidgetDataStore.forTesting([first], defaults: defaults, now: { clock.now }).refreshAll()

        reachable.value = false
        let relaunched = relaunch(first, defaults: defaults).runtime
        let items = relaunched.resetClaimService(refreshAccount: { .refreshed })?.items ?? []
        XCTAssertEqual(items.map(\.kind.title), ["Weekly Reset"], "the saved kinds show before anything is read")
        XCTAssertEqual(items.map(\.usable), [true], "and so does Use")

        let offline = await relaunched.claimReset(.claudeGrant("w"), requestID: "redeem-1")
        reachable.value = true
        left.value = 0
        let spentElsewhere = await relaunched.claimReset(.claudeGrant("w"), requestID: "redeem-2")

        XCTAssertEqual(offline, .failed(.connection), "the saved answer alone spends nothing")
        XCTAssertEqual(spentElsewhere, .noCredit, "a fresh check that finds the reset gone spends nothing")
        XCTAssertFalse(kinds(http).contains("claim"))
    }

    func testSavedResetKindsStayWhenTheFirstGrantsReadAfterALaunchFails() async throws {
        let clock = TestClock(Self.start)
        let defaults = isolatedDefaults()
        let failing = TestSwitch(false)
        let http = ClaudeFixtures.anthropic(grants: {
            failing.value ? .json("{}", status: 500) : Self.weeklyGrant(resetsLeft: 1)
        })
        let first = try makeRuntime(http: http, clock: clock, defaults: defaults)
        await WidgetDataStore.forTesting([first], defaults: defaults, now: { clock.now }).refreshAll()

        failing.value = true
        clock.set(Self.start.addingTimeInterval(RefreshSetting.interval))
        let (relaunched, store) = relaunch(first, defaults: defaults)
        await store.refreshAll()

        let items = relaunched.resetClaimService(refreshAccount: { .refreshed })?.items ?? []
        XCTAssertEqual(items.map(\.kind.title), ["Weekly Reset"], "the saved kinds stay after the read fails")
        XCTAssertNotNil(store.snapshots[relaunched.provider.id]?.resetGrants, "and are saved again for the next launch")
    }

    func testEachLoginReadsItsOwnGrants() async throws {
        let clock = TestClock(Self.start)
        let http = RoutingHTTPClient { request in
            guard request.url.path == "/api/oauth/usage" else { return .status(404) }
            guard request.isClaudeResetGrantsCheck else { return Self.usage() }
            return ClaudeFixtures.grants(resetsLeft: request.headers["Authorization"] == "Bearer token-a" ? 1 : 2)
        }
        let sessions = ClaudeSessions()
        let runtimes = try ["token-a", "token-p"].map { token in
            let account = Account(kind: .claude, label: token)
            let vault = InMemoryCredentialVault()
            try vault.save(.oauth(OAuthTokens(accessToken: token)), for: account.id)
            return AccountProviderRuntime(account: account, vault: vault, http: http, now: { clock.now }, claudeSessions: sessions)
        }

        var rows: [Double?] = []
        for runtime in runtimes {
            rows.append(resetsAvailable(try await runtime.refresh().get().lines))
        }

        XCTAssertEqual(rows, [1, 2])
        XCTAssertEqual(
            http.requests.filter(\.isClaudeResetGrantsCheck).map { $0.headers["Authorization"] },
            ["Bearer token-a", "Bearer token-p"]
        )
    }

    /// #1260: an Enterprise organization is billed by what it spends, so its Extra Usage row reads Spend.
    func testAnEnterpriseOrganizationsExtraUsageReadsSpendOnceItsPlanIsRead() async throws {
        let enterprise = try await extraUsageTitles(organizationType: "claude_enterprise")
        XCTAssertEqual(enterprise, ["Extra Usage", "Spend", "Spend"], "it changes in the slot that reads the plan and stays")

        let max = try await extraUsageTitles(organizationType: "claude_max")
        XCTAssertEqual(max, ["Extra Usage", "Extra Usage", "Extra Usage"])
    }

    /// The row's title after the first usage read, after the slot that reads the plan, and after the next usage read.
    private func extraUsageTitles(organizationType: String) async throws -> [String?] {
        let clock = TestClock(Self.start)
        let http = ClaudeFixtures.anthropic(
            usage: #"{"five_hour":null,"seven_day":null,"extra_usage":{"is_enabled":true,"monthly_limit":120000,"used_credits":41800}}"#,
            organizationType: organizationType
        )
        let runtime = try makeRuntime(http: http, clock: clock)
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults(), now: { clock.now })
        func title() -> String? {
            store.accounts(in: [ProviderMetrics(provider: runtime.provider, metrics: runtime.widgetDescriptors)])
                .flatMap(\.lines).first { $0.descriptor.key == "extra" }?.data.title
        }

        await store.refreshAll()
        let first = title()
        clock.set(clock.now.addingTimeInterval(RefreshSetting.interval / 2))
        await store.refreshHourlyReads()
        let slot = title()
        clock.set(clock.now.addingTimeInterval(RefreshSetting.interval))
        await store.refreshAll()
        return [first, slot, title()]
    }

    private nonisolated static let farFuture = OpenUsageISO8601.date(from: "2099-01-01T00:00:00.000Z")!

    /// `defaults` is where the login's 429 window is kept for the next launch.
    private func makeRuntime(
        http: RoutingHTTPClient, clock: TestClock, vault: any CredentialVault = InMemoryCredentialVault(), defaults: UserDefaults? = nil
    ) throws -> AccountProviderRuntime {
        let account = Account(kind: .claude, label: "Work")
        try vault.save(.oauth(OAuthTokens(accessToken: "token-a", refreshToken: "refresh-a")), for: account.id)
        return AccountProviderRuntime(
            account: account, vault: vault, http: http, now: { clock.now }, claudeSessions: ClaudeSessions(defaults: defaults)
        )
    }

    /// The app launched again: a new runtime and store over the first launch's Keychain item, requests, and clock.
    private func relaunch(_ first: AccountProviderRuntime, defaults: UserDefaults) -> (runtime: AccountProviderRuntime, store: WidgetDataStore) {
        let runtime = AccountProviderRuntime(
            account: first.account, vault: first.vault, http: first.http, now: first.now,
            claudeSessions: ClaudeSessions(defaults: defaults)
        )
        return (runtime, .forTesting([runtime], defaults: defaults, now: first.now))
    }

    private func kinds(_ http: RoutingHTTPClient) -> [String] {
        http.requests.map { request in
            switch request.url.path {
            case "/api/oauth/usage": request.isClaudeResetGrantsCheck ? "grants" : "usage"
            case "/api/oauth/profile": "profile"
            default: request.url.path.hasSuffix("/reset_rate_limits") ? "claim" : request.url.path
            }
        }
    }

    private func resetsAvailable(_ lines: [MetricLine]) -> Double? {
        guard case .values(_, let values, _) = lines.first(where: { $0.label == MetricLine.resetsLabel }) else {
            return nil
        }
        return values.first?.number
    }

    private nonisolated static func usage() -> HTTPResponse {
        .json(ProviderFixtures.claudeUsage)
    }

    /// A reset-grants answer whose next grant is the Weekly one, `w`, followed by `others`.
    private nonisolated static func weeklyGrant(resetsLeft: Int, then others: String...) -> HTTPResponse {
        let weekly = #"{"id":"w","type":"weekly","clears":["seven_day"],"resets_left":\#(resetsLeft),"ends_at":"2099-01-01T00:00:00Z","usable_now":true}"#
        return .json(#"{"cedar_ember":{"eligible":true,"grants":[\#(([weekly] + others).joined(separator: ","))],"next_grant_id":"w"}}"#)
    }
}
