import XCTest
@testable import OpenUsage

@MainActor
final class MenuBarPreferencesTests: XCTestCase {
    func testAccountLimitPreservesProductionCountsAndRemembersAll() {
        let defaults = isolatedDefaults()
        func store() -> LayoutStore { LayoutStore(registry: .mock, defaults: defaults) }
        XCTAssertEqual(LayoutStore(registry: .mock, defaults: isolatedDefaults()).menuBarLimit, .upToThree)
        XCTAssertEqual(MenuBarLimit.allCases.map(\.count), [1, 2, 3, 4, 5, nil])
        defaults.set("upToFour", forKey: "menuBarLimit")
        let layout = store()
        XCTAssertEqual(layout.menuBarLimit, .upToFour)
        layout.menuBarLimit = .upToOne
        XCTAssertEqual(store().menuBarLimit, .upToOne)
        layout.menuBarLimit = .all
        XCTAssertEqual(store().menuBarLimit, .all)
        XCTAssertEqual(defaults.string(forKey: "menuBarLimit"), "upToFour")
    }

    func testAccountLimitSkipsUncheckedAndNonPriorityAccountsWithoutChangingSelections() {
        let defaults = isolatedDefaults()
        let layout = LayoutStore(registry: .mock, defaults: defaults)
        let data = WidgetDataStore.forTesting([], registry: .mock, defaults: defaults)
        data.snapshots["claude"] = ProviderSnapshot(provider: MockData.claude, plan: nil, lines: [.percent("Session", 10)])
        data.snapshots["codex"] = ProviderSnapshot(provider: MockData.codex, plan: nil, lines: [.percent("Session", 80), .percent("Weekly", 90)])
        data.snapshots["cursor"] = ProviderSnapshot(provider: MockData.cursor, plan: nil, lines: [.percent("Usage", 95)])
        let cards = data.accounts(in: layout.displayGroups)
        layout.setMenuBar(["codex.weekly"], shown: true, in: cards)
        let choices = layout.state.menuBarSelections
        func ids() -> [String] { data.menuBarItems(using: layout).map(\.id) }

        layout.menuBarLimit = .upToOne
        XCTAssertEqual(ids(), ["claude.session"])
        layout.menuBarPriorityOnly = true
        XCTAssertEqual(ids(), ["codex.session", "codex.weekly"])
        layout.menuBarLimit = .upToTwo
        XCTAssertEqual(ids(), ["codex.session", "codex.weekly", "cursor.usage"])
        XCTAssertEqual(layout.state.menuBarSelections, choices)
        layout.setMenuBar(["codex.session", "codex.weekly"], shown: false, in: cards)
        layout.menuBarLimit = .upToOne
        XCTAssertEqual(ids(), ["cursor.usage"])
    }

    func testPriorityOnlyUsesTheSameWarningThresholdWithoutAddingUncheckedReadings() {
        let defaults = isolatedDefaults()
        let initial = LayoutStore(registry: .mock, defaults: defaults)
        let data = WidgetDataStore.forTesting([], registry: .mock, defaults: defaults)
        data.snapshots["claude"] = ProviderSnapshot(provider: MockData.claude, plan: nil, lines: [.percent("Session", 70), .percent("Weekly", 96)])
        data.snapshots["codex"] = ProviderSnapshot(provider: MockData.codex, plan: nil, lines: [.percent("Session", 10)])
        XCTAssertTrue(initial.setMenuBar(["claude.weekly"], shown: false, in: data.accounts(in: initial.displayGroups)))
        let layout = LayoutStore(registry: .mock, defaults: defaults)
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.id), ["claude.session", "codex.session"])
        layout.menuBarPriorityOnly = true
        let restored = LayoutStore(registry: .mock, defaults: defaults)
        XCTAssertTrue(restored.menuBarPriorityOnly)
        XCTAssertEqual(data.menuBarItems(using: restored).map(\.id), ["claude.session"])
        data.priorityLimits.warning = 25
        XCTAssertTrue(data.menuBarItems(using: restored).isEmpty)
        XCTAssertEqual(data.priorityBoard(in: layout.displayGroups, now: Date()).attention.map(\.id), ["claude.weekly"])
        XCTAssertTrue(layout.undo())
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.id), ["claude.session", "codex.session"])
    }

    func testPriorityOnlyKeepsDashboardOrderAcrossSpentAndTimeBasedReadings() {
        let defaults = isolatedDefaults()
        let layout = LayoutStore(registry: .mock, defaults: defaults)
        let data = WidgetDataStore.forTesting([], registry: .mock, defaults: defaults)
        let now = Date()
        data.snapshots["claude"] = ProviderSnapshot(provider: MockData.claude, plan: nil, lines: [
            .percent("Session", 100),
            .progress(label: "Weekly", used: 15, limit: 100, format: .percent,
                      resetsAt: now.addingTimeInterval(25 * 3600), periodDurationMs: MetricPeriod.weekMs)
        ])
        data.snapshots["codex"] = ProviderSnapshot(provider: MockData.codex, plan: nil, lines: [.percent("Session", 91)])
        layout.setMenuBar(["claude.weekly"], shown: true, in: data.accounts(in: layout.displayGroups))
        layout.menuBarPriorityOnly = true
        func ids(_ offset: TimeInterval) -> [String] {
            data.menuBarItems(using: layout, now: now.addingTimeInterval(offset)).map(\.id)
        }
        XCTAssertEqual(ids(0), ["claude.session", "codex.session"])
        XCTAssertEqual(ids(7200), ["claude.session", "claude.weekly", "codex.session"])
        data.showsUseItOrLoseIt = false
        XCTAssertEqual(ids(7200), ["claude.session", "codex.session"])
    }

    func testHidingAReadingKeepsItsMenuBarChoiceForUndoAndUnhide() {
        let defaults = isolatedDefaults()
        let layout = LayoutStore(registry: .mock, defaults: defaults)
        let data = WidgetDataStore.forTesting([], registry: .mock, defaults: defaults)
        data.snapshots["claude"] = ProviderSnapshot(provider: MockData.claude, plan: nil, lines: [.percent("Session", 20), .percent("Weekly", 25)])
        let cards = data.accounts(in: layout.displayGroups)
        layout.setMenuBar(["claude.weekly"], shown: true, in: cards)
        layout.setMenuBar(["claude.session"], shown: false, in: cards)
        layout.setMetric("claude.weekly", shown: false)
        XCTAssertFalse(layout.setMenuBar(["claude.weekly"], shown: true, in: cards))
        XCTAssertTrue(data.menuBarItems(using: layout).isEmpty)
        XCTAssertTrue(layout.undo())
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.id), ["claude.weekly"])
        layout.setMetric("claude.weekly", shown: false)
        let restored = LayoutStore(registry: .mock, defaults: defaults)
        XCTAssertTrue(data.menuBarItems(using: restored).isEmpty)
        restored.setMetric("claude.weekly", shown: true)
        XCTAssertEqual(data.menuBarItems(using: restored).map(\.id), ["claude.weekly"])
    }

    func testMigratingPinsDoesNotRequireASavedOrder() {
        let defaults = isolatedDefaults()
        let saved = #"{"priorityPinIDs":["claude.weekly"],"providerOrder":[],"metricOrderByProvider":{},"seededProviderIDs":[]}"#
        defaults.set(Data(saved.utf8), forKey: LayoutPersistence.previousKey)
        let layout = LayoutStore(registry: .mock, defaults: defaults)
        XCTAssertEqual(layout.state.menuBarSelections["claude"], ["claude.weekly"])
    }

    func testMissingChoiceKeepsADashAndCanStillBeUnchecked() throws {
        let defaults = isolatedDefaults()
        let layout = LayoutStore(registry: .mock, defaults: defaults)
        let data = WidgetDataStore.forTesting([], registry: .mock, defaults: defaults)
        data.snapshots["claude"] = ProviderSnapshot(provider: MockData.claude, plan: nil, lines: [.percent("Session", 20), .percent("Weekly", 25)])
        layout.setMenuBar(["claude.weekly"], shown: true, in: data.accounts(in: layout.displayGroups))
        data.snapshots["claude"] = nil
        let accounts = data.menuBarFamilies(using: layout).flatMap(\.accounts)
        let line = try XCTUnwrap(accounts.flatMap(\.lines).first { $0.id == "claude.weekly" })
        XCTAssertFalse(line.data.hasData)
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.value), ["—", "—"])
        XCTAssertFalse(data.accounts(in: layout.displayGroups).flatMap(\.lines).contains { $0.id == line.id })
        XCTAssertTrue(layout.setMenuBar(line.metricIDs, shown: false, in: accounts))
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.id), ["claude.session"])
    }
}
