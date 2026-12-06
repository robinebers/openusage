import AppKit
import SwiftUI
import XCTest
@testable import OpenUsage

@MainActor
final class DashboardLiveLayoutTests: QuietWindowTestCase {
    /// Where the hosted list copies a card, so no test writes the clipboard of whoever is using the Mac.
    private lazy var pasteboard: NSPasteboard = {
        let pasteboard = NSPasteboard.withUniqueName()
        let name = pasteboard.name
        addTeardownBlock { NSPasteboard(name: name).releaseGlobally() }
        return pasteboard
    }()

    private func hostList(_ container: AppContainer) -> (window: NSWindow, host: NSView, frames: ReorderFrames) {
        let frames = ReorderFrames()
        let view = WidgetGroupedListView(reorderLift: .constant(nil), pasteboard: pasteboard)
            .coordinateSpace(name: ReorderSpace.name)
            .onPreferenceChange(ReorderFramePreferenceKey.self) { frames.byID = $0 }
            .frame(width: PanelMetrics.width - 2 * PanelMetrics.margin)
            .openUsageEnvironment(container, updater: UpdaterController())
            .environment(\.colorScheme, .light)
        let (window, host) = show(view)
        return (window, host, frames)
    }

    /// Finds a row's popover: the first visible window that was not showing when this was called.
    private func windowOpenedFromNowOn() -> @MainActor () -> NSWindow? {
        let shown = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
        return { NSApp.windows.first { $0.isVisible && !shown.contains(ObjectIdentifier($0)) } }
    }

    func testCachedHistoryFigureOpensAndUpdatesItsPopoverWhenDetailsArrive() async throws {
        let defaults = isolatedDefaults()
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let account = try accounts.add(kind: .codex, label: "Personal", credential: .apiKey("unused"))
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
        let detail = windowOpenedFromNowOn()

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
        let personal = try accounts.add(kind: .claude, label: "Claude", credential: .apiKey("first"))
        let work = try accounts.add(kind: .claude, label: "Work", credential: .apiKey("second"))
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

    func testTheProviderHeaderCopiesTheDashboardCardAsPNG() async throws {
        let defaults = isolatedDefaults()
        let accounts = AccountStore(defaults: defaults, vault: InMemoryCredentialVault())
        let account = try accounts.add(kind: .claude, label: "Personal", credential: .apiKey("unused"))
        let container = AppContainer.forTesting(accounts: accounts, defaults: defaults)
        container.dataStore.snapshots[account.cardID] = ProviderSnapshot(
            providerID: account.cardID, displayName: "Claude", lines: [.percent("Weekly", 30)]
        )
        let (window, host, frames) = hostList(container)
        let rowID = "\(account.cardID).weekly"
        try await waitUntil { frames.byID[rowID] != nil }
        let row = try XCTUnwrap(frames.byID[rowID])
        let button = CGPoint(x: host.bounds.maxX - DashboardGrid.cardPadding - 1.5 * DashboardGrid.iconSize - 6,
                             y: DashboardGrid.headerHeight / 2)
        container.popover.popoverShown = true
        let original = try pixels(of: host)
        try hover(CGPoint(x: row.minX + 20, y: row.midY), window, host)
        try await waitUntil {
            guard let image = try? self.pixels(of: host) else { return false }
            return image != original
        }

        click(button, window, host)
        try await waitUntil { container.popover.shareNotice.id != nil }
        let data = try XCTUnwrap(pasteboard.data(forType: .png))
        let image = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertGreaterThan(image.pixelsWide, 0)
        XCTAssertEqual(image.pixelsWide % Int(ShareCardView.width), 0)

        container.popover.popoverShown = false
        try await waitUntil(timeout: .seconds(4)) { (try? self.pixels(of: host)) == original }
    }

    func testTheResetsPopoverStaysOpenWhenARefreshChangesTheExpiries() async throws {
        let provider = Provider(id: "claude", kind: .claude)
        var data = WidgetData(title: "Limit Resets", kind: .count, used: 2, limit: nil)
        data.showsResetExpiries = true
        data.values = [MetricValue(number: 2, kind: .count, label: "available")]
        data.expiriesAt = [Date().addingTimeInterval(86_400), Date().addingTimeInterval(7 * 86_400)]
        let descriptor = WidgetDescriptor(provider: provider, key: "resets", metricLabel: data.title, sample: data)
        let live = LiveLine(DashboardLine(descriptor: descriptor, data: data))
        let view = ResetRow(live: live).frame(width: PanelMetrics.width - 2 * PanelMetrics.margin).animationReduction(true)
        let (window, host) = show(view)
        let detail = windowOpenedFromNowOn()
        defer {
            HoverPopoverState.dismissAll()
            ReducedMotionPopoverController.dismissAll()
        }

        try hover(CGPoint(x: host.bounds.maxX - 12, y: host.bounds.midY), window, host)
        try await waitUntil { detail() != nil }
        let opened = try XCTUnwrap(detail())
        let oldHeight = opened.frame.height
        data.expiriesAt.removeFirst()
        data.values = [MetricValue(number: 1, kind: .count, label: "available")]
        live.line = DashboardLine(descriptor: descriptor, data: data)
        try await waitUntil { opened.frame.height < oldHeight }
        XCTAssertTrue(opened.isVisible, "A refresh after a claim dismissed the reset list")
    }

    /// A row's detail blurs account names in Privacy Mode like the row does, also with Reduce Motion on, where
    /// AppKit hosts the detail.
    func testARowsDetailKeepsPrivacyModeWithAndWithoutReduceMotion() async throws {
        for reduceMotion in [false, true] {
            let hover = HoverPopoverState()
            let probe = PrivacyProbe()
            let row = Color.clear.frame(width: 40, height: 20)
                .hoverDetail(hover) { ProbedDetail(probe: probe) }
                .environment(\.concealsAccountNames, true)
                .animationReduction(reduceMotion)
            let window = show(row).window
            hover.openDetails()
            try await waitUntil { probe.concealsAccountNames != nil }
            XCTAssertEqual(probe.concealsAccountNames, true, "Reduce Motion \(reduceMotion ? "on" : "off")")
            hover.dismiss()
            ReducedMotionPopoverController.dismissAll()
            window.close()
        }
    }
}

@MainActor private final class PrivacyProbe {
    var concealsAccountNames: Bool?
}

private struct ProbedDetail: View {
    let probe: PrivacyProbe
    @Environment(\.concealsAccountNames) private var concealsAccountNames

    var body: some View {
        let _ = probe.concealsAccountNames = concealsAccountNames
        Color.clear.frame(width: 20, height: 20)
    }
}

@MainActor @Observable private final class LiveLine {
    var line: DashboardLine
    init(_ line: DashboardLine) { self.line = line }
}

private struct ResetRow: View {
    let live: LiveLine
    var body: some View { DashboardLiveRow(line: live.line) }
}
