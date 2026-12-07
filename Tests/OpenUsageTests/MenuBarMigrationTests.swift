import XCTest
@testable import OpenUsage

@MainActor
final class MenuBarMigrationTests: XCTestCase {
    private let previous = Data(#"""
    {"hiddenMetricIDs":["claude.extra"],"priorityPinIDs":["claude.weekly","cursor.credits"],
     "providerOrder":["cursor","claude","codex"],"metricOrderByProvider":{"claude":["claude.weekly","claude.session"]},
     "seededProviderIDs":["claude","codex","cursor"],"unifiedProviderKinds":["claude"]}
    """#.utf8)

    func testPinsBecomeTheOnlySelectionsAndBetaEditsLeaveTheOldLayoutAndSettingsIntact() throws {
        for alwaysShow in [false, true] {
            let defaults = isolatedDefaults()
            let settings: [String: Any] = [
                "openusage.layout.v2": previous, "menuBarLimit": "upToTwo", "menuBarAlwaysShows": alwaysShow,
                "priorityWarning": 45, "priorityCritical": 15, "priorityBurningFast": false,
                "priorityUseItOrLoseIt": false, "defaultDashboardTab": "allUsage"
            ]
            for (key, value) in settings { defaults.set(value, forKey: key) }

            let layout = LayoutStore(registry: .mock, defaults: defaults)
            let data = WidgetDataStore.forTesting([], registry: .mock, defaults: defaults)
            data.snapshots["claude"] = ProviderSnapshot(provider: MockData.claude, plan: nil, lines: [
                .percent("Session", 25), .percent("Weekly", 15)
            ])
            data.snapshots["codex"] = ProviderSnapshot(provider: MockData.codex, plan: nil, lines: [.percent("Session", 60)])
            data.snapshots["cursor"] = ProviderSnapshot(provider: MockData.cursor, plan: nil, lines: [
                .values(label: "Credits", values: [MetricValue(number: 18, kind: .dollars)])
            ])
            XCTAssertFalse(layout.menuBarPriorityOnly)
            XCTAssertEqual(layout.menuBarLimit, .upToTwo)
            XCTAssertEqual(data.menuBarItems(using: layout).map(\.id), ["cursor.credits", "claude.weekly"])
            XCTAssertEqual(data.priorityBoard(in: layout.displayGroups, now: Date()).attention.map(\.id), ["codex.session"])
            XCTAssertEqual(data.priorityLimits, PriorityLimits(warning: 45, critical: 15))
            XCTAssertFalse(data.showsBurningFast)
            XCTAssertFalse(data.showsUseItOrLoseIt)
            XCTAssertEqual(DashboardTab.preferred(in: defaults), .allUsage)

            let cards = data.accounts(in: layout.displayGroups)
            XCTAssertTrue(layout.setMenuBar(["claude.weekly", "cursor.credits"], shown: false, in: cards))
            XCTAssertTrue(layout.reorderFamily(dragged: "codex", target: "cursor"))
            XCTAssertTrue(layout.setMetric("claude.extra", shown: true))
            XCTAssertTrue(layout.setUnifiesAccounts(false, of: .claude))
            XCTAssertTrue(layout.undo())
            layout.menuBarLimit = .all
            layout.menuBarPriorityOnly = true
            layout.apply(registry: .mock)
            let restored = LayoutStore(registry: .mock, defaults: defaults)
            XCTAssertEqual(restored.menuBarLimit, .all)
            XCTAssertTrue(restored.menuBarPriorityOnly)
            XCTAssertTrue(restored.isMetricShown("claude.extra"))
            XCTAssertEqual(restored.orderedProviderIDs(), ["codex", "cursor", "claude"])
            XCTAssertEqual(restored.state.menuBarSelections, ["claude": [], "codex": [], "cursor": []])
            XCTAssertTrue(data.menuBarItems(using: restored).isEmpty)

            // A downgrade reads the original bytes, even after editing, undoing and relaunching.
            for (key, value) in settings {
                let saved = try XCTUnwrap(defaults.object(forKey: key) as? NSObject)
                XCTAssertTrue(saved.isEqual(value), key)
            }
        }
    }

    func testReturningToBetaResumesItsLayoutEvenWhenTheFirstLaunchMadeNoEdits() throws {
        let defaults = isolatedDefaults()
        defaults.set(previous, forKey: "openusage.layout.v2")
        defaults.set("upToFour", forKey: "menuBarLimit")
        let first = LayoutStore(registry: .mock, defaults: defaults)
        let copy = try XCTUnwrap(defaults.data(forKey: LayoutPersistence.key))

        // Simulate changing pins and the limit in 0.8.1, then returning to the beta.
        let changed = Data(#"{"priorityPinIDs":["codex.session"],"providerOrder":[],"metricOrderByProvider":{},"seededProviderIDs":[]}"#.utf8)
        defaults.set(changed, forKey: "openusage.layout.v2")
        defaults.set("iconOnly", forKey: "menuBarLimit")
        let second = LayoutStore(registry: .mock, defaults: defaults)
        XCTAssertEqual(second.state, first.state)
        XCTAssertEqual(second.menuBarLimit, .upToFour)
        XCTAssertEqual(defaults.data(forKey: LayoutPersistence.key), copy)
        XCTAssertEqual(defaults.data(forKey: "openusage.layout.v2"), changed)
        XCTAssertEqual(defaults.string(forKey: "menuBarLimit"), "iconOnly")
    }

    func testBetaDoesNotCreateLegacyPreferencesOnAFreshInstall() {
        let defaults = isolatedDefaults()
        let layout = LayoutStore(registry: .mock, defaults: defaults)
        layout.menuBarLimit = .all
        layout.menuBarPriorityOnly = true
        XCTAssertNotNil(defaults.data(forKey: LayoutPersistence.key))
        for key in ["openusage.layout.v2", "menuBarLimit", "menuBarAlwaysShows"] {
            XCTAssertNil(defaults.object(forKey: key), key)
        }
    }

    func testIconOnlyTakesPrecedenceOverPinsAndCanBeChangedWithAnOrdinaryCheckbox() {
        let defaults = isolatedDefaults()
        defaults.set(previous, forKey: "openusage.layout.v2")
        defaults.set("iconOnly", forKey: "menuBarLimit")
        let layout = LayoutStore(registry: .mock, defaults: defaults)
        let data = WidgetDataStore.forTesting([], registry: .mock, defaults: defaults)
        data.snapshots["claude"] = ProviderSnapshot(provider: MockData.claude, plan: nil, lines: [.percent("Weekly", 90)])
        XCTAssertEqual(layout.state.menuBarSelections, ["claude": [], "codex": [], "cursor": []])
        XCTAssertTrue(data.menuBarItems(using: layout).isEmpty)
        XCTAssertTrue(layout.setMenuBar(["claude.weekly"], shown: true, in: data.accounts(in: layout.displayGroups)))
        let restored = LayoutStore(registry: .mock, defaults: defaults)
        XCTAssertEqual(data.menuBarItems(using: restored).map(\.id), ["claude.weekly"])
        XCTAssertEqual(defaults.string(forKey: "menuBarLimit"), "iconOnly")
        XCTAssertEqual(defaults.data(forKey: "openusage.layout.v2"), previous)
    }

    func testAPinLeftByARemovedAccountDoesNotSuppressPriorityOnUpgrade() {
        let defaults = isolatedDefaults()
        let saved = Data(#"""
        {"priorityPinIDs":["claude@dead0000.session"],"providerOrder":["claude","codex"],
         "metricOrderByProvider":{},"seededProviderIDs":["claude","codex","claude@dead0000"]}
        """#.utf8)
        defaults.set(saved, forKey: LayoutPersistence.previousKey)
        let layout = LayoutStore(registry: .mock, defaults: defaults)
        let data = WidgetDataStore.forTesting([], registry: .mock, defaults: defaults)
        data.snapshots["claude"] = ProviderSnapshot(provider: MockData.claude, plan: nil, lines: [.percent("Session", 97)])
        data.snapshots["codex"] = ProviderSnapshot(provider: MockData.codex, plan: nil, lines: [.percent("Weekly", 95)])
        XCTAssertTrue(layout.menuBarPriorityOnly)
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.id), ["claude.session", "codex.weekly"])
        XCTAssertEqual(defaults.data(forKey: LayoutPersistence.previousKey), saved)
    }

    func testUnpinnedCopilotOrganizationKeepsCreditsWhenPriorityOnlyIsTurnedOff() throws {
        let defaults = isolatedDefaults()
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let org = try accounts.add(kind: .copilot, label: "Acme", organization: "acme", credential: .apiKey("unused"))
        let saved = #"{"priorityPinIDs":[],"providerOrder":["\#(org.cardID)"],"metricOrderByProvider":{},"seededProviderIDs":[]}"#
        defaults.set(Data(saved.utf8), forKey: LayoutPersistence.previousKey)
        let app = AppContainer.forTesting(accounts: accounts, defaults: defaults)
        app.dataStore.snapshots[org.cardID] = ProviderSnapshot(providerID: org.cardID, displayName: "Acme", lines: [
            .values(label: "Org Credits", values: [MetricValue(number: 100, kind: .count, label: "credits")]),
            .values(label: "Org Spend", values: [MetricValue(number: 1, kind: .dollars)])
        ])
        XCTAssertTrue(app.layout.menuBarPriorityOnly)
        XCTAssertTrue(app.dataStore.menuBarItems(using: app.layout).isEmpty)
        app.layout.menuBarPriorityOnly = false
        XCTAssertEqual(app.dataStore.menuBarItems(using: app.layout).map(\.id), [org.cardID + ".orgCredits"])
    }

    func testWithoutPinsEveryReportedLimitCanQualifyUntilTheAccountIsCustomized() throws {
        let defaults = isolatedDefaults()
        let saved = Data(#"""
        {"priorityPinIDs":[],"providerOrder":["claude","cursor"],"metricOrderByProvider":{},
         "seededProviderIDs":["claude","cursor"],"hiddenMetricIDs":["cursor.usage"]}
        """#.utf8)
        defaults.set(saved, forKey: "openusage.layout.v2")
        let layout = LayoutStore(registry: .mock, defaults: defaults)
        let data = WidgetDataStore.forTesting([], registry: .mock, defaults: defaults)
        func ids() -> [String] { data.menuBarItems(using: layout).map(\.id) }
        XCTAssertTrue(layout.menuBarPriorityOnly)
        XCTAssertTrue(ids().isEmpty)
        data.snapshots["claude"] = ProviderSnapshot(provider: MockData.claude, plan: nil, lines: [.percent("Weekly", 10)])
        XCTAssertTrue(ids().isEmpty)
        let before = try XCTUnwrap(data.menuBarFamilies(using: layout).first?.accounts.first)
        XCTAssertEqual(before.lines.map(\.id), ["claude.weekly"], "an unavailable Session must not add a placeholder")
        XCTAssertEqual(layout.menuBarIDs(for: before), ["claude.weekly"])

        data.snapshots["claude"] = ProviderSnapshot(provider: MockData.claude, plan: nil, lines: [
            .percent("Session", 10), .percent("Weekly", 90),
            .values(label: "Today", values: [MetricValue(number: 10, kind: .dollars)])
        ])
        data.snapshots["cursor"] = ProviderSnapshot(provider: MockData.cursor, plan: nil, lines: [
            .percent("Usage", 99), .values(label: "Credits", values: [MetricValue(number: 0, kind: .dollars)])
        ])
        XCTAssertEqual(ids(), ["claude.weekly", "cursor.credits"])
        let cards = data.accounts(in: layout.displayGroups)
        XCTAssertTrue(layout.setMenuBar(["claude.weekly"], shown: false, in: cards))
        XCTAssertEqual(ids(), ["cursor.credits"])
        let restored = LayoutStore(registry: .mock, defaults: defaults)
        XCTAssertEqual(restored.state.menuBarSelections["claude"], ["claude.session"])
        XCTAssertEqual(data.menuBarItems(using: restored).map(\.id), ["cursor.credits"])
        XCTAssertTrue(layout.undo())
        XCTAssertEqual(ids(), ["claude.weekly", "cursor.credits"])
        XCTAssertEqual(defaults.data(forKey: "openusage.layout.v2"), saved)
    }
}
