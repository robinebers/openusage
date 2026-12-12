import AppKit
import SwiftUI
import XCTest
@testable import OpenUsage

@MainActor
final class DisplaySettingsTests: QuietWindowTestCase {
    /// General ends with Appearance then Updates, and Alerts opens with Thresholds above Alerts.
    func testGeneralAndAlertsListTheirHeadingsAndPickersInOrder() async throws {
        let tabs: [(SettingsTab, [String])] = [
            (.general, [DashboardTab.priority.label, "Appearance", AppearanceSetting.system.label, TimeFormatSetting.auto.label, "Updates"]),
            (.alerts, ["Thresholds", "30% left", "10% left", "Alerts"]),
        ]
        for (tab, expected) in tabs { try await assertHeadingsAndPickers(tab, expected) }
    }

    func testDisplayStartsWithUsageAndResetSettings() async throws {
        try await assertHeadingsAndPickers(.display, [
            "Usage", WidgetDisplayMode.remaining.label, ResetDisplayMode.relative.label,
            "Menu Bar", "3", "Unify Accounts",
        ])
    }

    func testEachDisplayRowExplainsItselfInAnInfoTooltipInsteadOfASecondLine() async throws {
        try await assertExplainedByInfoIcons(.display, [
            "Where usage would be at an even pace",
            "Show only limits that need attention\nbased on your set thresholds.",
            "Show usage limits as if all accounts were one",
        ])
    }

    func testEachAlertsAndAdvancedRowExplainsItselfInAnInfoTooltipInsteadOfASecondLineOrAFooterNote() async throws {
        let tabs: [(SettingsTab, [String])] = [
            (.alerts, [
                "When a limit turns into a priority", "When a limit turns critically low", "Will run out before it resets",
                "Over 50% left a day before its reset",
            ]),
            (.advanced, [
                "Hide usage and account names from screen recordings", "Share additional anonymous usage stats that tell the team where to improve.",
                "Adds a global openusage command that prints the usage the app last fetched.", "How much detail OpenUsage writes to the macOS log. Choose Debug while you reproduce a problem.",
            ]),
        ]
        for (tab, explainers) in tabs { try await assertExplainedByInfoIcons(tab, explainers) }
    }

    func testDisplayShowsTheSavedAccountLimitAndPrioritySwitch() async throws {
        let defaults = isolatedDefaults()
        defaults.set("upToTwo", forKey: "menuBarLimit")
        let (container, window, host) = showSettings(.display, defaults: defaults)
        defer { window.close() }
        func prioritySwitch() -> NSObject? {
            let all = accessibilityNodes(in: host)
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
            let all = accessibilityNodes(in: host)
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
            Dictionary(accessibilityNodes(in: host).compactMap { node in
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

    private func assertHeadingsAndPickers(_ tab: SettingsTab, _ expected: [String], line: UInt = #line) async throws {
        let (_, window, host) = showSettings(tab)
        defer { window.close() }
        try await waitUntil { self.headingsAndPickers(in: host).count >= expected.count }
        XCTAssertEqual(headingsAndPickers(in: host), expected, "\(tab)'s headings and pickers, in order", line: line)
    }

    private func assertExplainedByInfoIcons(_ tab: SettingsTab, _ explainers: [String], line: UInt = #line) async throws {
        let (_, window, host) = showSettings(tab)
        defer { window.close() }
        func tips(in view: NSView) -> [String] {
            accessibilityNodes(in: view).compactMap { $0.value(forKey: "accessibilityHelp") as? String }.filter { !$0.isEmpty }
        }
        try await waitUntil { Set(explainers).isSubset(of: tips(in: host)) }
        XCTAssertEqual(tips(in: host).filter(explainers.contains), explainers, "\(tab): each row's info icon carries what it does, in order", line: line)
        XCTAssertTrue(Set(texts(in: host)).isDisjoint(with: explainers), "\(tab): no explainer shows as a second line", line: line)
    }

    private func showSettings(
        _ tab: SettingsTab, defaults: UserDefaults? = nil, notifications: AppNotifications = .shared
    ) -> (AppContainer, NSWindow, NSView) {
        useAccessibilityTree()
        let defaults = defaults ?? isolatedDefaults()
        let container = makeContainer(defaults: defaults)
        container.popover.screen = .settings
        container.popover.settingsTab = tab
        let settings = SettingsScreen(notifications: notifications)
            .defaultAppStorage(defaults)
            .openUsageEnvironment(container, updater: UpdaterController())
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
