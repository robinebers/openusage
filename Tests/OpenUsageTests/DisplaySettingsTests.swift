import AppKit
import SwiftUI
import XCTest
@testable import OpenUsage

@MainActor
final class DisplaySettingsTests: QuietWindowTestCase {
    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated { NSApplication.shared.setValue(true, forKey: "accessibilityEnhancedUserInterface") }
    }

    override func tearDown() {
        MainActor.assumeIsolated { NSApplication.shared.setValue(false, forKey: "accessibilityEnhancedUserInterface") }
        super.tearDown()
    }

    func testGeneralEndsWithAppearanceThenUpdates() async throws {
        try await assertHeadingsAndPickers(.general, [
            DashboardTab.priority.label, "Appearance", AppearanceSetting.system.label, TimeFormatSetting.auto.label, "Updates",
        ])
    }

    func testDisplayStartsWithUsageAndResetSettings() async throws {
        try await assertHeadingsAndPickers(.display, [
            "Usage", WidgetDisplayMode.remaining.label, ResetDisplayMode.relative.label,
            "Menu Bar", "3", "Unify Accounts",
        ])
    }

    func testAlertsOpensWithThresholdsAboveAlerts() async throws {
        try await assertHeadingsAndPickers(.alerts, ["Thresholds", "30% left", "10% left", "Alerts"])
    }

    func testEachDisplayRowExplainsItselfInAnInfoTooltipInsteadOfASecondLine() async throws {
        try await assertExplainedByInfoIcons(.display, [
            "Where usage would be at an even pace",
            "Show usage limits as if all accounts were one",
        ])
    }

    func testEachAlertExplainsItselfInAnInfoTooltipInsteadOfASecondLine() async throws {
        try await assertExplainedByInfoIcons(.alerts, [
            "When a limit turns into a priority", "When a limit turns critically low", "Will run out before it resets",
            "Over 50% left a day before its reset",
        ])
    }

    func testEachAdvancedRowExplainsItselfInAnInfoTooltipInsteadOfAFooterNote() async throws {
        try await assertExplainedByInfoIcons(.advanced, [
            "Hide usage and account names from screen recordings", "Share additional anonymous usage stats that tell the team where to improve.",
            "Adds a global openusage command that prints the usage the app last fetched.", "How much detail OpenUsage writes to the macOS log. Choose Debug while you reproduce a problem.",
        ])
    }

    func testDisplayShowsTheSavedAccountLimitAndPrioritySwitch() async throws {
        let defaults = isolatedDefaults()
        defaults.set("upToTwo", forKey: "menuBarLimit")
        let (container, window, host) = showSettings(.display, defaults: defaults)
        defer { window.close() }
        func prioritySwitch() -> NSObject? {
            let all = nodes(in: host)
            guard let heading = all.firstIndex(where: { $0.value(forKey: "accessibilityLabel") as? String == "Menu Bar" }) else { return nil }
            return all.dropFirst(heading + 1).first { $0.value(forKey: "accessibilityRole") as? String == NSAccessibility.Role.checkBox.rawValue }
        }
        try await waitUntil { prioritySwitch() != nil }
        XCTAssertTrue(texts(in: host).contains("Max Accounts Shown"))
        XCTAssertTrue(headingsAndPickers(in: host).contains("2"))
        XCTAssertTrue(texts(in: host).contains("Show Priority Only"))
        XCTAssertFalse(container.layout.menuBarPriorityOnly)
        try XCTUnwrap(prioritySwitch()).perform(NSSelectorFromString("accessibilityPerformPress"))
        try await waitUntil { container.layout.menuBarPriorityOnly }
        XCTAssertTrue(LayoutStore(registry: container.layout.registry, defaults: defaults).menuBarPriorityOnly)
    }

    func testUnifyAccountsHasASwitchForClaudeAndChatGPTThatTheProviderMenuSharesAndThatIsSaved() async throws {
        let defaults = isolatedDefaults()
        let (container, window, host) = showSettings(.display, defaults: defaults)
        defer { window.close() }
        func unifySwitches() -> [(label: String, isOn: Bool, node: NSObject)] {
            let all = nodes(in: host)
            guard let heading = all.firstIndex(where: { $0.value(forKey: "accessibilityLabel") as? String == "Unify Accounts" }) else { return [] }
            let rows = all[(heading + 1)...]
            return zip(rows, rows.dropFirst()).compactMap { title, control in
                guard control.value(forKey: "accessibilityRole") as? String == NSAccessibility.Role.checkBox.rawValue,
                      let label = title.value(forKey: "accessibilityValue") as? String else { return nil }
                return (label, (control.value(forKey: "accessibilityValue") as? NSNumber)?.boolValue == true, control)
            }
        }
        try await waitUntil { unifySwitches().count == 2 }
        XCTAssertEqual(unifySwitches().map(\.label), ["Claude", "ChatGPT"])
        XCTAssertEqual(unifySwitches().map(\.isOn), [false, false], "both start off")

        container.layout.setUnifiesAccounts(true, of: .claude)
        try await waitUntil { unifySwitches().map(\.isOn) == [true, false] }

        unifySwitches()[1].node.perform(NSSelectorFromString("accessibilityPerformPress"))
        try await waitUntil { container.layout.unifiesAccounts(of: .codex) }
        XCTAssertEqual(LayoutStore(registry: container.layout.registry, defaults: defaults).state.unifiedProviderKinds, [.claude, .codex],
                       "the menu and the switch save one setting")
    }

    func testEachAlertsPriorityAndNotifySwitchDrivesItsOwnSavedSetting() async throws {
        let defaults = isolatedDefaults()
        let (_, window, host) = showSettings(.alerts, defaults: defaults, notifications: AppNotifications(authorizationStatus: { .authorized }))
        defer { window.close() }
        func switches() -> [String: NSObject] {
            Dictionary(nodes(in: host).compactMap { node in
                guard node.value(forKey: "accessibilityRole") as? String == NSAccessibility.Role.checkBox.rawValue,
                      let label = node.value(forKey: "accessibilityLabel") as? String else { return nil }
                return (label, node)
            }, uniquingKeysWith: { first, _ in first })
        }
        func isOn(_ label: String) -> Bool? { (switches()[label]?.value(forKey: "accessibilityValue") as? NSNumber)?.boolValue }
        func saved() -> [Bool] {
            [defaults.object(forKey: "priorityBurningFast") as? Bool ?? true, defaults.object(forKey: "priorityUseItOrLoseIt") as? Bool ?? true]
                + [PaceMilestone.warning, .critical, .burningFast, .useItOrLoseIt].map { defaults.bool(forKey: $0.settingKey) }
        }
        let alerts = ["Warning", "Critical", "Burning Fast", "Use It or Lose It"]
        try await waitUntil { switches().count == 8 }
        XCTAssertEqual(alerts.map { isOn("\($0) in Priority") }, [true, true, true, true])
        XCTAssertEqual(alerts.map { switches()["\($0) in Priority"]?.value(forKey: "accessibilityEnabled") as? Bool }, [false, false, true, true],
                       "Warning and Critical always show in Priority")
        XCTAssertEqual(alerts.map { isOn("Notify About \($0)") }, [false, false, false, false])
        XCTAssertEqual(saved(), [true, true, false, false, false, false])

        let presses: [(String, [Bool])] = [
            ("Burning Fast in Priority", [false, true, false, false, false, false]),
            ("Use It or Lose It in Priority", [false, false, false, false, false, false]),
            ("Notify About Warning", [false, false, true, false, false, false]),
            ("Notify About Critical", [false, false, true, true, false, false]),
            ("Notify About Burning Fast", [false, false, true, true, true, false]),
            ("Notify About Use It or Lose It", [false, false, true, true, true, true]),
        ]
        func switchViews(in view: NSView) -> [NSSwitch] {
            [view as? NSSwitch].compactMap { $0 } + view.subviews.flatMap(switchViews)
        }
        for (label, expected) in presses {
            let wasOn = try XCTUnwrap(isOn(label), label)
            let frame = try XCTUnwrap(switches()[label]?.value(forKey: "accessibilityFrame") as? NSValue).rectValue
            let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
            let control = try XCTUnwrap(switchViews(in: host).first { $0.convert($0.bounds, to: nil).contains(point) }, label)
            control.performClick(nil)
            try await waitUntil { saved() == expected && isOn(label) == !wasOn }
            XCTAssertEqual(saved(), expected, "\(label) saves only its own setting")
        }
    }

    func testCustomizeOnlyAppearsOnAllUsageAndDoneKeepsItsPlace() async throws {
        let (_, host, layout, _, popover) = showDashboard()
        func frame(_ name: String) throws -> NSRect {
            try XCTUnwrap(control(name, in: host)?.value(forKey: "accessibilityFrame") as? NSValue, name).rectValue
        }
        try await waitUntil { self.control("Customize Menu Bar", in: host, role: .button) != nil }
        XCTAssertNil(control("Pin Weekly", in: host))
        XCTAssertNil(control("Show Priority Only", in: host))
        let customize = try frame("Customize Menu Bar")
        let gear = try frame("Options")
        XCTAssertLessThan(customize.maxX, gear.minX)
        XCTAssertEqual(customize.midY, gear.midY, accuracy: 1)
        try press("Customize Menu Bar", in: host, role: .button)
        try await waitUntil { self.control("Weekly", in: host, role: .checkBox) != nil && self.control("Done", in: host) != nil }
        XCTAssertTrue(popover.isCustomizingMenuBar)
        XCTAssertNil(control("Show Priority Only", in: host))
        XCTAssertEqual(popover.screen, .dashboard)
        XCTAssertEqual(try frame("Done"), customize)
        XCTAssertEqual(try frame("Options"), gear)
        XCTAssertFalse(texts(in: host).contains { $0.contains("%") || $0.contains("18.40") })
        XCTAssertFalse(nodes(in: host).contains {
            $0.value(forKey: "accessibilityRole") as? String == NSAccessibility.Role.popUpButton.rawValue
        }, "The editor only selects and orders readings.")
        try press("Done", in: host, role: .button)
        try await waitUntil { !popover.isCustomizingMenuBar && self.control("Weekly", in: host, role: .checkBox) == nil }
        XCTAssertEqual(try frame("Customize Menu Bar"), customize)
        XCTAssertEqual(popover.dashboardTab, .allUsage)

        popover.dashboardTab = .priority
        try await waitUntil { self.control("Copy Priority Screenshot", in: host) != nil }
        XCTAssertNil(control("Customize Menu Bar", in: host))
        XCTAssertNil(control("Done", in: host))
        XCTAssertLessThan(try frame("Copy Priority Screenshot").maxX, gear.minX)
        popover.dashboardTab = .allUsage
        try await waitUntil { self.control("Customize Menu Bar", in: host) != nil }
        layout.setMetrics(layout.visibleDescriptors.map(\.id), shown: false)
        try await waitUntil { self.control("Customize Menu Bar", in: host) == nil }
    }

    func testMenuBarEditsApplyImmediatelyAndCountAccountsInsteadOfReadings() async throws {
        let (window, host, layout, data, popover) = showDashboard()
        popover.isCustomizingMenuBar = true
        try await waitUntil { self.control("Weekly", in: host, role: .checkBox) != nil }
        if #available(macOS 26, *) {
            let row = try XCTUnwrap(control("Weekly", in: host, role: .checkBox))
            let frame = try XCTUnwrap(row.value(forKey: "accessibilityFrame") as? NSValue).rectValue
            let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
            click(host.convert(point, from: nil), window, host)
        } else {
            try press("Weekly", in: host)
        }
        try await waitUntil { data.menuBarItems(using: layout).contains { $0.id == "claude.weekly" } }
        layout.menuBarLimit = .upToOne
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.id), ["claude.session", "claude.weekly"])
        let credits = try XCTUnwrap(control("Credits", in: host, role: .checkBox))
        XCTAssertEqual(credits.value(forKey: "accessibilityLabel") as? String, "Credits")
        XCTAssertEqual(credits.value(forKey: "accessibilityValue") as? Bool, true)
        layout.menuBarLimit = .upToThree
        try press("Credits", in: host)
        try await waitUntil { !data.menuBarItems(using: layout).contains { $0.id == "cursor.credits" } }
        try press("Credits", in: host)
        try await waitUntil { data.menuBarItems(using: layout).contains { $0.id == "cursor.credits" } }
        XCTAssertTrue(popover.back())
        XCTAssertEqual(popover.dashboardTab, .allUsage)
        XCTAssertFalse(popover.isCustomizingMenuBar)
        try await waitUntil { self.control("Credits", in: host, role: .checkBox) == nil }
    }

    func testCustomizeCanUncheckASavedReadingBeforeItLoads() async throws {
        let (_, host, layout, data, popover) = showDashboard()
        layout.setMenuBar(["cursor.credits"], shown: true, in: data.accounts(in: layout.displayGroups))
        data.snapshots["cursor"] = nil
        XCTAssertEqual(data.menuBarItems(using: layout).last?.value, "—")
        popover.isCustomizingMenuBar = true
        try await waitUntil { self.control("Credits", in: host, role: .checkBox) != nil }
        try press("Credits", in: host)
        try await waitUntil { !data.menuBarItems(using: layout).contains { $0.id == "cursor.credits" } }
        XCTAssertTrue(layout.undo())
        XCTAssertEqual(data.menuBarItems(using: layout).last?.id, "cursor.credits")
        popover.reset()
        XCTAssertFalse(popover.isCustomizingMenuBar)
        XCTAssertEqual(popover.screen, .dashboard)
    }

    private func showDashboard() -> (NSWindow, NSView, LayoutStore, WidgetDataStore, PopoverState) {
        let defaults = isolatedDefaults()
        let container = AppContainer.forTesting(accounts: AccountStore(defaults: defaults, vault: InMemoryCredentialVault()), defaults: defaults)
        let layout = LayoutStore(registry: .mock, defaults: defaults)
        let data = WidgetDataStore.forTesting([], registry: .mock, defaults: defaults)
        for (id, used) in [("claude", 28.0), ("codex", 91.0)] {
            data.snapshots[id] = ProviderSnapshot(providerID: id, displayName: id, lines: [
                .progress(label: "Session", used: used, limit: 100, format: .percent, resetsAt: Date().addingTimeInterval(5400)),
                .progress(label: "Weekly", used: 59, limit: 100, format: .percent, resetsAt: Date().addingTimeInterval(280800))
            ])
        }
        data.snapshots["cursor"] = ProviderSnapshot(providerID: "cursor", displayName: "Cursor", lines: [
            .values(label: "Credits", values: [MetricValue(number: 18.40, kind: .dollars)])
        ])
        let popover = container.popover
        popover.dashboardTab = .allUsage
        let view = DashboardView()
            .environment(\.reduceAnimations, true)
            .defaultAppStorage(defaults)
            .environment(container).environment(layout).environment(data)
            .environment(container.renaming).environment(popover).environment(UpdaterController())
        let (window, host) = show(view, size: CGSize(width: PanelMetrics.width, height: 390))
        return (window, host, layout, data, popover)
    }

    private func control(_ name: String, in host: NSView, role: NSAccessibility.Role? = nil) -> NSObject? {
        nodes(in: host).first { node in
            if let role, node.value(forKey: "accessibilityRole") as? String != role.rawValue { return false }
            // AppKit exposes menu buttons through their attributed title.
            let title = node.value(forKey: "accessibilityTitle")
            let label = node.value(forKey: "accessibilityLabel") as? String
                ?? (title as? NSAttributedString)?.string ?? title as? String
            return label?.hasPrefix(name) == true
        }
    }

    private func press(_ name: String, in host: NSView, role: NSAccessibility.Role = .checkBox) throws {
        let target = try XCTUnwrap(control(name, in: host, role: role), name)
        XCTAssertEqual((target as AnyObject).accessibilityPerformPress?(), true, name)
    }

    private func nodes(in element: Any) -> [NSObject] {
        guard let node = element as? NSObject else { return [] }
        return [node] + children(of: node).flatMap(nodes)
    }

    private func assertHeadingsAndPickers(_ tab: SettingsTab, _ expected: [String], line: UInt = #line) async throws {
        let (_, window, host) = showSettings(tab)
        defer { window.close() }
        try await waitUntil { self.headingsAndPickers(in: host).count >= expected.count }
        XCTAssertEqual(headingsAndPickers(in: host), expected, "\(tab)'s headings and pickers, in order", line: line)
    }

    private func assertExplainedByInfoIcons(_ tab: SettingsTab, _ explainers: [String], line: UInt = #line) async throws {
        let (_, window, host) = showSettings(tab)
        defer { window.close() }
        func tips(in element: Any) -> [String] {
            guard let node = element as? NSObject else { return [] }
            let tip = node.value(forKey: "accessibilityHelp") as? String
            return [tip].compactMap { $0 }.filter { !$0.isEmpty }
                + (node.value(forKey: "accessibilityChildren") as? [Any] ?? []).flatMap(tips)
        }
        try await waitUntil { Set(explainers).isSubset(of: tips(in: host)) }
        XCTAssertEqual(tips(in: host).filter(explainers.contains), explainers, "each row's info icon carries what it does, in order", line: line)
        XCTAssertTrue(Set(texts(in: host)).isDisjoint(with: explainers), "no explainer shows as a second line", line: line)
    }

    private func showSettings(
        _ tab: SettingsTab, defaults: UserDefaults? = nil, notifications: AppNotifications = .shared
    ) -> (AppContainer, NSWindow, NSView) {
        let defaults = defaults ?? isolatedDefaults()
        let container = AppContainer.forTesting(accounts: AccountStore(defaults: defaults, vault: InMemoryCredentialVault()), defaults: defaults)
        container.popover.screen = .settings
        container.popover.settingsTab = tab
        let settings = SettingsScreen(notifications: notifications)
            .defaultAppStorage(defaults)
            .environment(container)
            .environment(container.layout)
            .environment(container.popover)
            .environment(container.dataStore)
            .environment(UpdaterController())
        let (window, host) = show(settings, size: CGSize(width: PanelMetrics.width, height: 900))
        return (container, window, host)
    }

    private func headingsAndPickers(in element: Any) -> [String] {
        guard let node = element as? NSObject else { return [] }
        let entry: String? = switch node.value(forKey: "accessibilityRole") as? String {
        case "AXHeading": node.value(forKey: "accessibilityLabel") as? String
        case NSAccessibility.Role.popUpButton.rawValue: node.value(forKey: "accessibilityValue") as? String
        default: nil
        }
        return [entry].compactMap { $0 } + children(of: node).flatMap(headingsAndPickers)
    }

    /// Skips text fields: walking into the Global Shortcut recorder's search field aborts the test process.
    private func children(of node: NSObject) -> [Any] {
        guard node.value(forKey: "accessibilityRole") as? String != NSAccessibility.Role.textField.rawValue else { return [] }
        return node.value(forKey: "accessibilityChildren") as? [Any] ?? []
    }

    private func texts(in element: Any) -> [String] {
        guard let node = element as? NSObject else { return [] }
        let text = node.value(forKey: "accessibilityRole") as? String == NSAccessibility.Role.staticText.rawValue
            ? (node.value(forKey: "accessibilityValue") as? String ?? node.value(forKey: "accessibilityLabel") as? String) : nil
        return [text].compactMap { $0 } + children(of: node).flatMap(texts)
    }
}
