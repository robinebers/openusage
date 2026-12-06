import XCTest
@testable import OpenUsage

/// What `QuotaNotificationEvaluator` posts as a limit's readings change: which alert, named for which
/// account, once per window, and only for a trigger that is switched on.
@MainActor
final class QuotaNotificationEvaluatorTests: XCTestCase {
    private let day: TimeInterval = 24 * 60 * 60
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private var reset: Date { start.addingTimeInterval(day + 3600) }

    private static let provider = Provider(id: "test", kind: .claude)

    private var posts: [(idPrefix: String, title: String, subtitle: String, body: String)] = []
    private var delivers = true
    private var on = Set(PaceMilestone.allCases)
    private lazy var evaluator = QuotaNotificationEvaluator { [unowned self] idPrefix, title, subtitle, body in
        self.posts.append((idPrefix, title, subtitle, body))
        return self.delivers
    }

    private func limit(_ title: String, used: Double, resetsAt: Date, periodMs: Int? = MetricPeriod.weekMs) -> WidgetData {
        var data = WidgetData(title: title, kind: .percent, used: used, limit: 100)
        data.resetsAt = resetsAt
        data.periodDurationMs = periodMs
        return data
    }

    /// A limit nine tenths of the way through its week at `start`.
    private func session(used: Double) -> WidgetData {
        limit("Session", used: used, resetsAt: start.addingTimeInterval(0.7 * day))
    }

    /// A weekly limit that resets just over a day after `start`.
    private func weekly(used: Double, resetsAt: Date? = nil, periodMs: Int? = MetricPeriod.weekMs) -> WidgetData {
        limit("Weekly", used: used, resetsAt: resetsAt ?? reset, periodMs: periodMs)
    }

    /// One pass over every reading, as the refresh loop makes it.
    private func evaluate(_ readings: [(provider: Provider, data: WidgetData)], at now: Date? = nil) async {
        await evaluator.evaluate(
            readings.map { WidgetDescriptor(provider: $0.provider, key: $0.data.title, metricLabel: $0.data.title, sample: $0.data) },
            data: \.sample,
            isOn: on.contains,
            now: now ?? start,
            providerName: { id in readings.first { $0.provider.id == id }?.provider.fullName ?? id }
        )
    }

    private func evaluate(_ data: WidgetData, at now: Date? = nil) async {
        await evaluate([(Self.provider, data)], at: now)
    }

    // MARK: - Levels and pace

    func testTwoAccountsOfOneProviderNameThemselvesInTheSubtitle() async {
        let providers = [("claude@aaaa", "Personal"), ("claude@bbbb", "Work")].map {
            Provider(id: $0.0, kind: .claude, accountLabel: $0.1)
        }
        await evaluate(providers.map { ($0, session(used: 40)) })
        XCTAssertTrue(posts.isEmpty, "more than half left should not fire")

        await evaluate(providers.map { ($0, session(used: 75)) })

        XCTAssertEqual(posts.map(\.subtitle), ["Claude · Personal Session", "Claude · Work Session"])
    }

    func testUnderThirtyPercentFiresOnce() async {
        await evaluate(session(used: 40))
        XCTAssertTrue(posts.isEmpty, "more than half left should not fire")

        await evaluate(session(used: 75))
        XCTAssertEqual(posts.count, 1)
        XCTAssertEqual(posts.first?.idPrefix, "test.healthyToClose")
        XCTAssertEqual(posts.first?.title, "Warning")
        XCTAssertEqual(posts.first?.body, "30% or less left for this window.")

        await evaluate(session(used: 75))
        XCTAssertEqual(posts.count, 1)
    }

    func testBurningFastFires() async {
        let cursor = Provider(id: "test", kind: .cursor)
        await evaluate([(cursor, session(used: 87))])
        XCTAssertTrue(posts.isEmpty, "first launch primes the baseline without firing")

        await evaluate([(cursor, session(used: 95))])
        XCTAssertTrue(posts.contains { $0.idPrefix == "test.closeToRunningOut" })
        XCTAssertTrue(posts.contains { $0.title == "Burning Fast" })
        XCTAssertEqual(PaceMilestone.burningFast.settingKey, "openusage.notifications.closeToRunningOut", "a saved switch keeps its key through the rename")
        XCTAssertTrue(posts.contains { $0.body == "May run out before the limit resets." })
        XCTAssertTrue(posts.contains { $0.subtitle == "Grok Build Session" })
    }

    func testAnOffTriggerDoesNotConsumeTheEdge() async {
        on = [.burningFast]
        await evaluate(session(used: 40))
        await evaluate(session(used: 75))
        XCTAssertTrue(posts.isEmpty)

        on.insert(.warning)
        await evaluate(session(used: 75))
        XCTAssertEqual(posts.map(\.idPrefix), ["test.healthyToClose"])
    }

    func testPerTriggerOffSuppressesThatMilestoneOnly() async {
        on.remove(.warning)
        await evaluate(session(used: 40))
        await evaluate(session(used: 75))
        XCTAssertFalse(posts.contains { $0.idPrefix == "test.healthyToClose" })
        await evaluate(session(used: 95))
        XCTAssertTrue(posts.contains { $0.idPrefix == "test.closeToRunningOut" })
    }

    func testOnlyEnabledHalfAlertStillFiresWhenAReadCrossesBothThresholds() async {
        on = [.warning]
        for used in [40.0, 95.0, 95.0] {
            await evaluate(WidgetData(title: "Weekly", kind: .percent, used: used, limit: 100))
        }
        XCTAssertEqual(posts.map(\.idPrefix), ["test.\(PaceMilestone.warning.rawValue)"])
    }

    /// The one test here that reads its limit from the store, which is where the meter style is applied.
    func testLowRemainingFiresInUsedDisplayMode() async {
        let descriptor = WidgetDescriptor.percent(key: "session", provider: Self.provider, title: "Session")
        let readings = [80.0, 95].map { used in
            Result<ProviderSnapshot, RefreshFailure>.success(ProviderSnapshot(provider: Self.provider, plan: nil, lines: [
                .progress(label: "Session", used: used, limit: 100, format: .percent,
                          resetsAt: start.addingTimeInterval(0.7 * day), periodDurationMs: MetricPeriod.weekMs)
            ]))
        }
        let runtime = StubRuntime(provider: Self.provider, descriptors: [descriptor], results: readings)
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults())
        store.meterStyle = .used
        for _ in readings {
            await store.refreshAll(force: true)
            await evaluate(store.data(for: descriptor))
        }
        XCTAssertTrue(
            posts.contains { $0.idPrefix == "test.underTenPercent" },
            "Critical must fire on 10% or less remaining even when the meter displays 'used'"
        )
    }

    func testFailedDeliveryRetriesNextTick() async {
        delivers = false
        await evaluate(session(used: 40))
        await evaluate(session(used: 75))
        await evaluate(session(used: 75))
        XCTAssertEqual(posts.count, 2, "failed delivery should retry on the next tick")
    }

    // MARK: - Use It or Lose It

    func testFiresAtTwentyFourHoursWithOverHalfLeft() {
        let atLead = reset.addingTimeInterval(-day)
        XCTAssertTrue(PaceNotificationLogic.isUnusedNearReset(weekly(used: 49), now: atLead))
        XCTAssertFalse(PaceNotificationLogic.isUnusedNearReset(weekly(used: 49), now: atLead.addingTimeInterval(-1)),
                       "more than 24 hours before the reset")
        XCTAssertFalse(PaceNotificationLogic.isUnusedNearReset(weekly(used: 50), now: atLead),
                       "exactly half left is not over half")
        XCTAssertFalse(PaceNotificationLogic.isUnusedNearReset(weekly(used: 49), now: reset),
                       "the window already reset")
    }

    func testSkipsSessionAndDailyWindows() {
        let soon = reset.addingTimeInterval(-3600)
        XCTAssertFalse(PaceNotificationLogic.isUnusedNearReset(weekly(used: 10, periodMs: MetricPeriod.sessionMs), now: soon))
        XCTAssertFalse(PaceNotificationLogic.isUnusedNearReset(weekly(used: 10, periodMs: MetricPeriod.dayMs), now: soon))
        XCTAssertFalse(PaceNotificationLogic.isUnusedNearReset(weekly(used: 10, periodMs: nil), now: soon))
        XCTAssertTrue(PaceNotificationLogic.isUnusedNearReset(weekly(used: 10, periodMs: MetricPeriod.monthMs), now: soon))
    }

    func testSkipsDollarSpendCaps() {
        var cap = WidgetData(title: "Key Limit", kind: .dollars, used: 20, limit: 100)
        cap.resetsAt = reset
        cap.periodDurationMs = MetricPeriod.monthMs
        XCTAssertFalse(PaceNotificationLogic.isUnusedNearReset(cap, now: reset.addingTimeInterval(-3600)))
    }

    func testFiresOncePerWindowAndReArmsOnTheNextWindow() async {
        on = [.useItOrLoseIt]
        await evaluate(weekly(used: 20))
        XCTAssertTrue(posts.isEmpty, "more than 24 hours before the reset")

        await evaluate(weekly(used: 20), at: reset.addingTimeInterval(-day))
        XCTAssertEqual(posts.map(\.idPrefix), ["test.useItOrLoseIt"])
        XCTAssertEqual(posts.first?.title, "Use It or Lose It")
        XCTAssertEqual(posts.first?.subtitle, "Claude Weekly")
        XCTAssertEqual(posts.first?.body, "Over 50% left, resets in under 24 hours.")

        await evaluate(weekly(used: 30), at: reset.addingTimeInterval(-3600))
        XCTAssertEqual(posts.count, 1, "once per reset window")

        let nextReset = reset.addingTimeInterval(7 * day)
        await evaluate(weekly(used: 0, resetsAt: nextReset), at: reset.addingTimeInterval(60))
        XCTAssertEqual(posts.count, 1)
        await evaluate(weekly(used: 40, resetsAt: nextReset), at: nextReset.addingTimeInterval(-3600))
        XCTAssertEqual(posts.count, 2, "a new window re-arms it")
    }

    func testOffSettingPostsNothing() async {
        on = []
        await evaluate(weekly(used: 20))
        await evaluate(weekly(used: 20), at: reset.addingTimeInterval(-3600))
        XCTAssertTrue(posts.isEmpty)
    }

    func testColdStartInsideTheLastDayPrimesWithoutFiring() async {
        on = [.useItOrLoseIt]
        await evaluate(weekly(used: 20), at: reset.addingTimeInterval(-3600))
        await evaluate(weekly(used: 20), at: reset.addingTimeInterval(-1800))
        XCTAssertTrue(posts.isEmpty)
    }
}
