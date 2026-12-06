import AppKit
import SwiftUI

struct WidgetGroupedListView: View {
    @Environment(AppContainer.self) private var container
    @Environment(LayoutStore.self) private var layout
    @Environment(WidgetDataStore.self) private var dataStore
    @Environment(AccountRenameStore.self) private var renaming
    @Environment(PopoverState.self) private var popover
    @Environment(\.colorScheme) private var colorScheme
    @Binding var reorderLift: ReorderLift?
    /// Where Share Screenshot puts the card.
    var pasteboard: NSPasteboard = .general

    @State private var frameStore = ReorderFrameStore()

    var body: some View {
        let families = liveFamilies()
        VStack(alignment: .leading, spacing: DashboardGrid.sectionSpacing) {
            ForEach(families) { family in
                section(family)
                    .contextMenu { DashboardMenu(sections: DashboardMenus.provider(family), perform: perform) }
                    .opacity(reorderLift?.id == Self.familyFrameID(family.id) ? 0 : 1)
                    .reorderFrame(id: Self.familyFrameID(family.id))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onPreferenceChange(ReorderFramePreferenceKey.self) { frameStore.frames = $0 }
        .animation(Motion.spring, value: families.map(\.id))
    }

    private func liveFamilies() -> [DashboardFamily] {
        dataStore.families(in: layout.displayGroups)
    }

    private func plans(for family: DashboardFamily) -> [String: String] {
        Dictionary(uniqueKeysWithValues: family.accounts.compactMap { account in
            dataStore.plan(of: account).map { (account.id, $0) }
        })
    }

    /// A unified account shows the first of its accounts that needs the user, and Fix opens that one.
    private func status(for account: DashboardAccount) -> AccountStatus {
        let ids = account.accountIDs
        func first(_ read: (String) -> String?) -> (id: String, text: String)? {
            for id in ids {
                if let text = read(id) { return (id, text) }
            }
            return nil
        }
        let notice = first(dataStore.notice(for:))
        let staleness = first(dataStore.stalenessHint(for:))
        return AccountStatus(
            refreshing: ids.contains(where: dataStore.refreshingProviderIDs.contains),
            notice: notice?.text,
            staleness: staleness?.text,
            onFix: { popover.openAccounts(notice?.id ?? staleness?.id ?? ids[0]) }
        )
    }

    private func section(_ family: DashboardFamily) -> some View {
        DashboardProviderSection(family: family) { isHovered in
            DashboardProviderHeader(provider: family.provider, isRevealed: isHovered, onCopyScreenshot: { shareScreenshot(family.accounts.map(\.id)) })
            .highPriorityGesture(familyDragGesture(for: family))
        } account: { account in
            accountSection(account, in: family)
        }
    }

    @ViewBuilder
    private func accountSection(_ account: DashboardAccount, in family: DashboardFamily) -> some View {
        if account.members.isEmpty {
            separateAccountSection(account, in: family)
        } else {
            unifiedSection(account, in: family)
        }
    }

    private func unifiedSection(_ account: DashboardAccount, in family: DashboardFamily) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DashboardAccountCaption(account: account, plan: dataStore.plan(of: account), status: status(for: account))
            DashboardLineStack(account: account) { line in
                DashboardUnifiedRow(
                    line: line,
                    resetClaim: container.resetClaim(for:),
                    onToggleMeterStyle: { dataStore.meterStyle.toggle() },
                    onToggleResetDisplay: { dataStore.resetDisplayMode.toggle() }
                )
                .contextMenu {
                    DashboardMenu(
                        sections: [DashboardMenus.metric(line.metricIDs, pinned: line.metricIDs.contains(where: layout.isMetricPinned))]
                            + DashboardMenus.provider(family),
                        perform: perform
                    )
                }
            }
        }
        .id(account.id)
    }

    private func separateAccountSection(_ account: DashboardAccount, in family: DashboardFamily) -> some View {
        let accountStatus = status(for: account)
        return VStack(alignment: .leading, spacing: 0) {
            DashboardAccountCaption(account: account, plan: dataStore.plan(for: account.id),
                                    status: accountStatus, hasSiblingAccounts: family.accounts.count > 1)
                .highPriorityGesture(accountDragGesture(for: account, in: family))
            rows(of: account, status: accountStatus)
        }
        .contextMenu {
            DashboardMenu(
                sections: DashboardMenus.account(account, status: accountStatus.notice ?? accountStatus.staleness),
                perform: perform
            )
        }
        .id(account.id)
        .opacity(reorderLift?.id == account.id ? 0 : 1)
        .reorderFrame(id: account.id)
    }

    private func rows(of account: DashboardAccount, status: AccountStatus) -> some View {
        DashboardLineStack(account: account) { line in
            DashboardLiveRow(
                line: line,
                resetClaim: { container.resetClaim(for: account.id) },
                breakdown: dataStore.usageBreakdown(for: line.descriptor),
                accountStatus: status,
                snapshotDate: dataStore.snapshots[account.id]?.refreshedAt,
                onToggleMeterStyle: { dataStore.meterStyle.toggle() },
                onToggleResetDisplay: { dataStore.resetDisplayMode.toggle() }
            )
            .opacity(reorderLift?.id == line.id ? 0 : 1)
            .highPriorityGesture(metricDragGesture(for: line, accountID: account.id))
            .contentShape(Rectangle())
            .contextMenu {
                DashboardMenu(
                    sections: [DashboardMenus.metric([line.id], pinned: layout.isMetricPinned(line.id))]
                        + DashboardMenus.account(account, status: status.notice ?? status.staleness),
                    perform: perform
                )
            }
            .reorderFrame(id: line.id)
        }
    }

    private func perform(_ command: DashboardCommand) {
        switch command {
        case .refresh(let accountIDs):
            Task { await dataStore.refresh(providerIDs: accountIDs, force: true) }
        case .manageAccounts:
            popover.openAccounts(nil)
        case .open(let url):
            NSWorkspace.shared.open(url)
        case .rename(let accountID):
            renaming.begin(accountID)
        case .editAccount(let accountID):
            popover.openAccounts(accountID)
        case .shareScreenshot(let accountIDs):
            shareScreenshot(accountIDs)
        case .setPinned(let metricIDs, let pinned):
            layout.setMetrics(metricIDs, pinned: pinned)
        case .hide(let metricIDs):
            layout.setMetrics(metricIDs, shown: false)
        case .unifyAccounts(let kind, let unifies):
            withAnimation(Motion.spring) { _ = layout.setUnifiesAccounts(unifies, of: kind) }
        }
    }

    @discardableResult
    private func shareScreenshot(_ accountIDs: [String]) -> Bool {
        guard let live = liveFamilies().first(where: { $0.accounts.contains { accountIDs.contains($0.id) } }) else { return false }
        let accounts = live.accounts.filter { accountIDs.contains($0.id) }
        let family = DashboardFamily(id: live.id, provider: accounts[0].provider, accounts: accounts)
        let card = ShareCardView(
            family: family, plans: plans(for: family), appearance: colorScheme, blursAccountNames: container.hideFromScreenShare.isEnabled
        )
        guard ShareCardRenderer.copy(card, named: family.id, to: pasteboard) else { return false }
        popover.shareNotice.present()
        return true
    }

    private func visibleLineIDs(for accountID: String) -> [String] {
        liveFamilies().flatMap(\.accounts).first { $0.id == accountID }?.lines.map(\.id) ?? []
    }

    private func metricDragGesture(for line: DashboardLine, accountID: String) -> some Gesture {
        reorderDragGesture(
            id: line.id,
            frameStore: frameStore,
            lift: $reorderLift,
            preview: {
                DashboardMetricRow(model: line.data.dashboardRow())
                    .padding(.horizontal, DashboardGrid.cardPadding)
                    .liftedRowSurface()
            },
            orderedIDs: { visibleLineIDs(for: accountID) },
            reorder: { layout.reorderMetric(dragged: line.id, target: $0, in: accountID) }
        )
    }

    private static func familyFrameID(_ familyID: String) -> String { "family:\(familyID)" }

    private func accountDragGesture(for account: DashboardAccount, in family: DashboardFamily) -> some Gesture {
        reorderDragGesture(
            id: account.id,
            frameStore: frameStore,
            lift: $reorderLift,
            preview: {
                DashboardAccountRows(account: account, plan: dataStore.plan(for: account.id),
                                     hasSiblingAccounts: family.accounts.count > 1)
                    .padding(DashboardGrid.cardPadding)
                    .liftedRowSurface()
            },
            orderedIDs: { liveFamilies().first { $0.id == family.id }?.accounts.map(\.id) ?? [] },
            reorder: { layout.reorderProvider(dragged: account.id, target: $0) }
        )
    }

    private func familyDragGesture(for family: DashboardFamily) -> some Gesture {
        reorderDragGesture(
            id: Self.familyFrameID(family.id),
            frameStore: frameStore,
            lift: $reorderLift,
            preview: {
                let plans = plans(for: family)
                return DashboardProviderSection(family: family) { account in
                    DashboardAccountRows(account: account, plan: plans[account.id], hasSiblingAccounts: family.accounts.count > 1)
                }
            },
            orderedIDs: { liveFamilies().map { Self.familyFrameID($0.id) } },
            reorder: { target in
                layout.reorderFamily(dragged: family.id, target: String(target.dropFirst("family:".count)))
            }
        )
    }
}
