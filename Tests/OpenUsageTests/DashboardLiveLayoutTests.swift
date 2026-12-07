import AppKit
import SwiftUI
import XCTest
@testable import OpenUsage

@MainActor
final class DashboardLiveLayoutTests: QuietWindowTestCase {
    private final class Frames {
        var byID: [String: CGRect] = [:]
    }

    private func hostList(
        _ container: AppContainer, editingMenuBar: Bool = false, pasteboard: NSPasteboard = .withUniqueName()
    ) -> (window: NSWindow, host: NSView, frames: Frames) {
        addTeardownBlock { pasteboard.releaseGlobally() }
        let frames = Frames()
        let view = WidgetGroupedListView(reorderSpaceName: "test", reorderLift: .constant(nil),
                                         editingMenuBar: editingMenuBar, sharePasteboard: pasteboard)
            .frame(width: PanelMetrics.width - 2 * PanelMetrics.margin)
            .padding(.horizontal, PanelMetrics.margin)
            .coordinateSpace(name: "test")
            .onPreferenceChange(ReorderFramePreferenceKey.self) { frames.byID = $0 }
            .environment(container)
            .environment(container.layout)
            .environment(container.dataStore)
            .environment(container.renaming)
            .environment(container.popover)
            .environment(\.colorScheme, .light)
        let (window, host) = show(view)
        return (window, host, frames)
    }

    func testCachedHistoryFigureOpensAndUpdatesItsPopoverWhenDetailsArrive() async throws {
        let defaults = isolatedDefaults()
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let account = accounts.add(kind: .codex, label: "Personal", credential: .apiKey("unused"))
        let snapshot = ProviderSnapshot(
            providerID: account.cardID, displayName: "ChatGPT",
            lines: [.values(label: "Yesterday", values: [MetricValue(number: 766_600_000, kind: .count, label: "tokens")])]
        )
        ProviderSnapshotCache(userDefaults: defaults).save([account.cardID: snapshot])
        let now = snapshot.refreshedAt
        let calendar = Calendar.utc
        let yesterday = try XCTUnwrap(UsageHistory.dayStarts([1], now: now, calendar: calendar).first)
        let day = UsageDay(
            totals: UsageTotals(values: [.tokens: 766_600_000, .inputTokens: 700_000_000, .outputTokens: 66_600_000, .turns: 100]),
            byModel: ["gpt-6-astra": UsageTotals(values: [.turns: 60]), "gpt-6.1-sol": UsageTotals(values: [.turns: 40])]
        )
        var refreshed = snapshot
        let history = UsageHistory(calendar: calendar, asOf: now, days: [yesterday: day])
        refreshed.usageBreakdowns = ["yesterday": try XCTUnwrap(UsageBreakdown(.yesterday, in: history))]

        let container = AppContainer.forTesting(accounts: accounts, defaults: defaults)
        let outcome = await container.dataStore.refresh(providerID: account.cardID)
        XCTAssertEqual(outcome, .cacheHit)
        let (window, host, frames) = hostList(container)
        defer { HoverPopoverState.dismissAll() }
        let rowID = "\(account.cardID).yesterday"
        try await waitUntil { frames.byID[rowID] != nil }
        let row = try XCTUnwrap(frames.byID[rowID])
        let shown = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
        func detail() -> NSWindow? { NSApp.windows.first { $0.isVisible && !shown.contains(ObjectIdentifier($0)) } }

        try hover(CGPoint(x: row.maxX - 12, y: row.midY), window, host)
        try await waitUntil { detail() != nil }
        let opened = try XCTUnwrap(detail())
        let savedHeight = opened.frame.height
        container.dataStore.snapshots[account.cardID] = refreshed
        // The new token mix and model list must appear in the open window without moving the pointer.
        try await waitUntil { opened.frame.height > savedHeight + 10 }
        XCTAssertTrue(opened.isVisible)
    }

    func testDefaultNamedSiblingAccountsCanBeReorderedByTheirCaptions() async throws {
        let defaults = isolatedDefaults()
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let personal = accounts.add(kind: .claude, label: "Claude", credential: .apiKey("first"))
        let work = accounts.add(kind: .claude, label: "Work", credential: .apiKey("second"))
        let container = AppContainer.forTesting(accounts: accounts, defaults: defaults)
        for account in [personal, work] {
            container.dataStore.snapshots[account.cardID] = ProviderSnapshot(
                providerID: account.cardID, displayName: "Claude", lines: [.percent("Weekly", 30)]
            )
        }
        let (window, host, frames) = hostList(container)
        let firstRowID = "\(personal.cardID).weekly"
        try await waitUntil { frames.byID[firstRowID] != nil && frames.byID[work.cardID] != nil }
        let first = try XCTUnwrap(frames.byID[personal.cardID])
        let row = try XCTUnwrap(frames.byID[firstRowID])
        let target = try XCTUnwrap(frames.byID[work.cardID])
        XCTAssertGreaterThan(row.minY, first.minY, "There is no caption to drag")
        let start = CGPoint(x: first.minX + 10, y: (first.minY + row.minY) / 2)
        let end = CGPoint(x: target.minX + 10, y: target.midY)
        send(.leftMouseDown, at: start, window, host)
        send(.leftMouseDragged, at: CGPoint(x: start.x + 6, y: start.y), window, host)
        send(.leftMouseDragged, at: end, window, host)
        send(.leftMouseUp, at: end, window, host)
        try await waitUntil { container.layout.orderedProviderIDs() == [work.cardID, personal.cardID] }
        XCTAssertNil(container.renaming.edit)
    }

    func testMenuBarHandlesMoveReadingsAccountsAndProvidersWithoutTogglingAnything() async throws {
        let defaults = isolatedDefaults()
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let personal = accounts.add(kind: .claude, label: "Personal", credential: .apiKey("first"))
        let work = accounts.add(kind: .claude, label: "Work", credential: .apiKey("second"))
        let other = accounts.add(kind: .codex, label: "Other", credential: .apiKey("third"))
        let container = AppContainer.forTesting(accounts: accounts, defaults: defaults)
        let layout = container.layout
        let data = container.dataStore
        for account in [personal, work, other] {
            data.snapshots[account.cardID] = ProviderSnapshot(
                providerID: account.cardID, displayName: account.label,
                lines: [.percent("Session", 40), .percent("Weekly", 30)]
            )
        }
        let session = personal.cardID + ".session"
        let weekly = personal.cardID + ".weekly"
        layout.setMenuBar([weekly], shown: true, in: data.accounts(in: layout.displayGroups))
        let choices = layout.state.menuBarSelections
        let (window, host, frames) = hostList(container, editingMenuBar: true)
        defer { window.close() }
        try await waitUntil { frames.byID[weekly] != nil && frames.byID["family:codex"] != nil }

        func drag(from: String, to: String, headerHeight: CGFloat? = nil) throws {
            let source = try XCTUnwrap(frames.byID[from])
            let target = try XCTUnwrap(frames.byID[to])
            // Only the provider frame includes the card padding. The grip is 16 points wide.
            let trailing = source.maxX - (from.hasPrefix("family:") ? DashboardGrid.cardPadding : 0)
            let start = CGPoint(x: trailing - 8, y: source.minY + (headerHeight ?? source.height) / 2)
            let end = CGPoint(x: target.midX, y: target.midY)
            send(.leftMouseDown, at: start, window, host)
            send(.leftMouseDragged, at: CGPoint(x: start.x - 6, y: start.y), window, host)
            send(.leftMouseDragged, at: end, window, host)
            send(.leftMouseUp, at: end, window, host)
        }
        try drag(from: weekly, to: session)
        try await waitUntil { layout.metricOrder(for: personal.cardID).first == weekly }
        try drag(from: personal.cardID, to: work.cardID, headerHeight: DashboardGrid.captionHeight)
        try await waitUntil { layout.orderedProviderIDs().first == work.cardID }
        try drag(from: "family:claude", to: "family:codex", headerHeight: DashboardGrid.headerHeight)
        try await waitUntil { layout.orderedProviderIDs().first == other.cardID }
        XCTAssertEqual(layout.state.menuBarSelections, choices)
        XCTAssertEqual(data.menuBarItems(using: layout).map(\.id), [other.cardID + ".session", work.cardID + ".session", weekly, session])
        XCTAssertEqual(data.accounts(in: layout.displayGroups).last?.lines.map(\.id), [weekly, session])
    }

    func testTheProviderHeaderCopiesTheDashboardCardAsPNG() async throws {
        let defaults = isolatedDefaults()
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let account = accounts.add(kind: .claude, label: "Personal", credential: .apiKey("unused"))
        let container = AppContainer.forTesting(accounts: accounts, defaults: defaults)
        container.dataStore.snapshots[account.cardID] = ProviderSnapshot(
            providerID: account.cardID, displayName: "Claude", lines: [.percent("Weekly", 30)]
        )
        // Saving and restoring the system clipboard would overwrite anything copied during the test.
        let pasteboard = NSPasteboard.withUniqueName()
        let (window, host, frames) = hostList(container, pasteboard: pasteboard)
        let rowID = "\(account.cardID).weekly"
        try await waitUntil { frames.byID[rowID] != nil }
        let row = try XCTUnwrap(frames.byID[rowID])
        let button = CGPoint(x: row.maxX - 1.5 * DashboardGrid.iconSize - Theme.Spacing.s,
                             y: DashboardGrid.headerHeight / 2)
        container.popover.popoverShown = true
        let original = try pixels(of: host)
        try hover(CGPoint(x: row.minX + 20, y: row.midY), window, host)
        try await waitUntil {
            guard let image = try? self.pixels(of: host) else { return false }
            return image != original
        }

        click(button, window, host)
        try await waitUntil { container.popover.shareNotice.value }
        let data = try XCTUnwrap(pasteboard.data(forType: .png))
        let image = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertGreaterThan(image.pixelsWide, 0)
        XCTAssertEqual(image.pixelsWide % Int(ShareCardView.width), 0)

        container.popover.popoverShown = false
        try await waitUntil(timeout: .seconds(4)) { (try? self.pixels(of: host)) == original }
    }
}
