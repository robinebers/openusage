import AppKit
import SwiftUI
import XCTest
@testable import OpenUsage

@MainActor
final class PriorityDashboardTests: QuietWindowTestCase {
    private struct Hosted {
        let window: NSWindow
        let host: NSView
        let defaults: UserDefaults
        let popover: PopoverState
        let frames: ReorderFrames
        let accounts: [String]
    }

    /// The popover with accounts tall enough to scroll, where only the last one has a limit in trouble.
    private func hostDashboard(tab: DashboardTab, pendingUpdate: String? = nil) -> Hosted {
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let accounts = ["One", "Two", "Three", "Four", "Five", "Six"].map {
            try! store.add(kind: .claude, label: $0, credential: .apiKey("key")).cardID
        }
        let container = AppContainer.forTesting(accounts: store, defaults: defaults)
        container.popover.dashboardTab = tab
        for id in accounts {
            container.dataStore.snapshots[id] = ProviderSnapshot(
                providerID: id, displayName: "Claude", plan: "Ultra",
                lines: ["Session", "Weekly"].map {
                    .progress(label: $0, used: id == accounts.last ? 95 : 10, limit: 100, format: .percent)
                }
            )
        }
        let frames = ReorderFrames()
        let updater = UpdaterController()
        updater.availableUpdateVersion = pendingUpdate
        let view = DashboardView()
            .defaultAppStorage(defaults)
            .onPreferenceChange(ReorderFramePreferenceKey.self) { frames.byID = $0 }
            .environment(\.reduceAnimations, true)
            .openUsageEnvironment(container, updater: updater)
            .environment(\.colorScheme, .light)
        let (window, host) = show(view, in: .titled, size: CGSize(width: PanelMetrics.width, height: 300))
        return Hosted(window: window, host: host, defaults: defaults, popover: container.popover, frames: frames, accounts: accounts)
    }

    func testClickingAnAmountFlipsItAndTheRowItselfDoesNothing() async throws {
        let hosted = hostDashboard(tab: .priority)
        click(CGPoint(x: hosted.host.bounds.midX, y: 90), hosted.window, hosted.host)
        XCTAssertEqual(hosted.popover.dashboardTab, .priority)
        XCTAssertNil(hosted.defaults.string(forKey: "meterStyle"))

        click(CGPoint(x: hosted.host.bounds.maxX - 40, y: 90), hosted.window, hosted.host)
        try await waitUntil { hosted.defaults.string(forKey: "meterStyle") == WidgetDisplayMode.used.rawValue }
    }

    func testCustomizingKeepsTheSameReadingInView() async throws {
        try await assertReadingStaysInView(pendingUpdate: nil)
    }

    func testCustomizingKeepsTheSameReadingInViewWithAPendingUpdate() async throws {
        try await assertReadingStaysInView(pendingUpdate: "0.8.1")
    }

    private func assertReadingStaysInView(pendingUpdate: String?) async throws {
        let hosted = hostDashboard(tab: .allUsage, pendingUpdate: pendingUpdate)
        let reading = hosted.accounts[3] + ".weekly"
        try await waitUntil { hosted.frames.byID[reading] != nil }
        let top = try XCTUnwrap(hosted.frames.byID[reading]).minY
        let scroller = try XCTUnwrap(scrollViews(in: hosted.host).first)
        scroller.contentView.scroll(to: NSPoint(x: 0, y: 120))
        scroller.reflectScrolledClipView(scroller.contentView)
        try await waitUntil { hosted.frames.byID[reading].map { $0.minY < top - 50 } == true }
        let position = try XCTUnwrap(hosted.frames.byID[reading])
        for editing in [true, false] {
            hosted.popover.isCustomizingMenuBar = editing
            try await Task.sleep(for: .milliseconds(250))
            XCTAssertEqual(hosted.frames.byID[reading], position)
        }
    }

    func testDisplaySettingsRoundTripKeepsTheScrolledReadingWithReducedMotion() async throws {
        useAccessibilityTree()
        let hosted = hostDashboard(tab: .allUsage, pendingUpdate: "0.8.1")
        let reading = hosted.accounts[3] + ".weekly"
        try await waitUntil { hosted.frames.byID[reading] != nil }
        let top = try XCTUnwrap(hosted.frames.byID[reading]).minY
        let scroller = try XCTUnwrap(scrollViews(in: hosted.host).first)
        scroller.contentView.scroll(to: NSPoint(x: 0, y: 120))
        scroller.reflectScrolledClipView(scroller.contentView)
        try await waitUntil { hosted.frames.byID[reading].map { $0.minY < top - 50 } == true }
        let position = try XCTUnwrap(hosted.frames.byID[reading])
        func button(_ label: String) -> NSObject? {
            accessibilityNodes(in: hosted.host).first {
                $0.value(forKey: "accessibilityLabel") as? String == label
                    && $0.value(forKey: "accessibilityRole") as? String == NSAccessibility.Role.button.rawValue
            }
        }
        func press(_ label: String) throws {
            let target = try XCTUnwrap(button(label), label)
            XCTAssertEqual((target as AnyObject).accessibilityPerformPress?(), true)
        }
        try press("Customize Menu Bar")
        try await waitUntil { button("Open Settings") != nil && hosted.frames.byID[reading] == position }
        try press("Open Settings")
        try await waitUntil { hosted.popover.screen == .settings && !scroller.isDescendant(of: hosted.host) }
        XCTAssertEqual(hosted.popover.settingsTab, .display)
        try await waitUntil { button("Back") != nil }
        try press("Back")
        try await waitUntil { button("Customize Menu Bar") != nil && hosted.frames.byID[reading] != nil }
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(hosted.frames.byID[reading], position)
    }

    func testPickingATabGoesBackToTheTop() async throws {
        let hosted = hostDashboard(tab: .allUsage)
        let first = try XCTUnwrap(hosted.accounts.first)
        try await waitUntil { hosted.frames.byID[first] != nil }
        let top = try XCTUnwrap(hosted.frames.byID[first]).minY
        let scroller = try XCTUnwrap(scrollViews(in: hosted.host).first)
        scroller.contentView.scroll(to: NSPoint(x: 0, y: 120))
        scroller.reflectScrolledClipView(scroller.contentView)
        try await waitUntil { hosted.frames.byID[first].map { $0.minY < top - 50 } == true }

        hosted.popover.dashboardTab = .priority
        try await waitUntil { hosted.frames.byID[first] == nil }
        hosted.popover.dashboardTab = .allUsage
        try await waitUntil { hosted.frames.byID[first].map { abs($0.minY - top) < 1 } == true }
    }

    func testFirstAccountCanBeAddedFromEitherEmptyTab() async throws {
        let defaults = isolatedDefaults()
        let registry = WidgetRegistry(providers: [], descriptors: [])
        for tab in DashboardTab.allCases {
            let popover = PopoverState()
            popover.dashboardTab = tab
            let view = DashboardContentView(reorderLift: .constant(nil), scrollPosition: .constant(ScrollPosition(edge: .top)))
                .environment(LayoutStore(registry: registry, defaults: defaults))
                .environment(popover)
                .environment(UpdaterController())
            let (window, host) = show(view, in: .titled, size: CGSize(width: PanelMetrics.width, height: 300))
            if #available(macOS 26, *) {
                // The call to action is the last control, just above the empty view's bottom padding.
                let empty = EmptyDashboardView {}.frame(width: PanelMetrics.width - 2 * PanelMetrics.margin)
                let height = NSHostingView(rootView: empty).fittingSize.height
                click(CGPoint(x: host.bounds.midX, y: DashboardContentView.barGap + height - 26 - 14), window, host)
            } else {
                // An AppKit button tracks mouse-down in a modal loop on macOS 15.
                let button = try XCTUnwrap(firstButton(in: host))
                button.performClick(nil)
            }
            try await waitUntil { popover.isAddingAccount }
        }
    }

    /// All Clear is always the small row under the Running Out header, with or without Used Up below it.
    func testRunningOutHasItsHeaderAboveAllClear() throws {
        let provider = Provider(id: "claude@1", kind: .claude, accountLabel: "Personal")
        func line(_ title: String, used: Double) -> DashboardLine {
            let data = WidgetData(title: title, kind: .percent, used: used, limit: 100)
            return DashboardLine(provider, data)
        }
        let session = line("Session", used: 10)
        func render(_ board: PriorityBoard) throws -> (rep: NSBitmapImageRep, scale: CGFloat) {
            let list = PriorityBoardList(board: board, now: Date())
                .frame(width: PanelMetrics.width - 2 * PanelMetrics.margin)
                .background(Color.white)
                .environment(\.colorScheme, .light)
            let (_, host) = show(list, in: .borderless)
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            return (rep, CGFloat(rep.pixelsWide) / host.bounds.width)
        }
        /// Whether anything is drawn in the left column, x 4 to 120 pt, between `top` and `bottom`.
        func inked(_ shot: (rep: NSBitmapImageRep, scale: CGFloat), from top: CGFloat, to bottom: CGFloat) -> Bool {
            stride(from: max(0, top), to: bottom, by: 1).contains { y in
                stride(from: CGFloat(4), to: 120, by: 1).contains { x in
                    let color = shot.rep.colorAt(x: Int(x * shot.scale), y: Int(y * shot.scale))!.usingColorSpace(.deviceRGB)!
                    return color.brightnessComponent < 0.85
                }
            }
        }
        /// The top of All Clear's green check in the left column.
        func checkTop(_ shot: (rep: NSBitmapImageRep, scale: CGFloat)) throws -> CGFloat {
            let rows = 0..<shot.rep.pixelsHigh
            let top = try XCTUnwrap(rows.first { y in
                (Int(4 * shot.scale)..<Int(40 * shot.scale)).contains { x in
                    let color = shot.rep.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                    return color.greenComponent - max(color.redComponent, color.blueComponent) > 0.3
                }
            }, "no All Clear row")
            return CGFloat(top) / shot.scale
        }

        let alone = PriorityBoard.make(accounts: [DashboardAccount(provider: provider, lines: [session])], now: Date())
        XCTAssertEqual(alone.summary, .allClear)
        let aloneShot = try render(alone)
        XCTAssertTrue(inked(aloneShot, from: 0, to: 14), "no header above the lone All Clear")

        XCTAssertLessThan(CGFloat(aloneShot.rep.pixelsHigh) / aloneShot.scale - (try checkTop(aloneShot)), 46)

        let used = line("Weekly", used: 100)
        let between = PriorityBoard.make(accounts: [DashboardAccount(provider: provider, lines: [session, used])], now: Date())
        XCTAssertTrue(between.showsClearRow)
        XCTAssertEqual(between.usedUp.map(\.id), [used.id])
        let shot = try render(between)
        let check = try checkTop(shot)
        XCTAssertTrue(inked(shot, from: check - 32, to: check - 20), "no Running Out header above All Clear")
    }

    /// Used Up is the least important section, so it comes last, after Running Out, Use It or Lose It, and Needs Attention.
    func testUsedUpIsAlwaysTheLastSection() async throws {
        useAccessibilityTree()
        let now = Date()
        let claude = Provider(id: "claude@1", kind: .claude, accountLabel: "Personal")
        let chatGPT = Provider(id: "codex@1", kind: .codex, accountLabel: "ChatGPT")
        let cursor = Provider(id: "cursor@1", kind: .cursor, accountLabel: "Work")
        func line(_ provider: Provider, _ title: String, used: Double, resetsIn: TimeInterval) -> DashboardLine {
            var data = WidgetData(title: title, kind: .percent, used: used, limit: 100)
            data.resetsAt = now.addingTimeInterval(resetsIn)
            data.periodDurationMs = MetricPeriod.weekMs
            return DashboardLine(provider, data)
        }
        let board = PriorityBoard.make(accounts: [
            DashboardAccount(provider: claude, lines: [line(claude, "Weekly", used: 100, resetsIn: 3600),
                                                       line(claude, "Opus", used: 95, resetsIn: 3 * 86400)]),
            DashboardAccount(provider: chatGPT, lines: [line(chatGPT, "Weekly", used: 10, resetsIn: 6 * 3600)]),
            DashboardAccount(provider: cursor, lines: []),
        ], useItOrLoseIt: true, now: now) { $0.provider.id == cursor.id ? .unavailable("Sign in again.") : .current }
        XCTAssertEqual([board.attention.count, board.useItOrLoseIt.count, board.notices.count, board.usedUp.count], [1, 1, 1, 1])

        let (window, host) = show(PriorityBoardList(board: board, now: now).frame(width: PanelMetrics.width - 2 * PanelMetrics.margin))
        defer { window.close() }
        func headings(in view: NSView) -> [String] {
            accessibilityNodes(in: view).compactMap { node in
                node.value(forKey: "accessibilityRole") as? String == "AXHeading" ? node.value(forKey: "accessibilityLabel") as? String : nil
            }
        }
        try await waitUntil { headings(in: host).count >= 4 }
        XCTAssertEqual(headings(in: host), ["Running Out", "Use It or Lose It", "Needs Attention", "Used Up"])
    }

    /// A skeleton takes the space of the rows that replace it, so nothing around it moves when a reading lands.
    func testSkeletonRowsAreTheHeightOfTheRowsThatReplaceThem() {
        let claude = Provider(id: "claude@1", kind: .claude, accountLabel: "Personal")
        let chatGPT = Provider(id: "codex@1", kind: .codex, accountLabel: "robin@example.com")
        func height(_ view: some View, width: CGFloat) -> CGFloat {
            NSHostingView(rootView: view.frame(width: width).environment(\.colorScheme, .light)).fittingSize.height
        }
        let firstLaunch = PriorityBoard.make(
            accounts: [DashboardAccount(provider: claude, lines: []), DashboardAccount(provider: chatGPT, lines: [])], now: Date()
        )
        XCTAssertEqual(height(PriorityBoardList(board: firstLaunch, now: Date()), width: PanelMetrics.width - 2 * PanelMetrics.margin), 2 * 46,
                       "one 46 pt Priority row per account, nothing else")

        let lines = ["Session", "Weekly"].map { title in
            let data = WidgetData(title: title, kind: .percent, used: 40, limit: 100)
            return DashboardLine(chatGPT, data)
        }
        let rowWidth = PanelMetrics.width - 2 * PanelMetrics.margin - 2 * DashboardGrid.cardPadding
        let waiting = DashboardAccountRows(account: DashboardAccount(provider: chatGPT, lines: [], waitingMetricIDs: lines.map(\.id)))
        let read = DashboardAccountRows(account: DashboardAccount(provider: chatGPT, lines: lines))
        XCTAssertEqual(height(waiting, width: rowWidth), height(read, width: rowWidth))
        XCTAssertGreaterThan(height(waiting, width: rowWidth), 2 * DashboardGrid.rowHeight - 1)
    }

    private func firstButton(in view: NSView) -> NSButton? {
        if let button = view as? NSButton { return button }
        for child in view.subviews {
            if let button = firstButton(in: child) { return button }
        }
        return nil
    }
}
