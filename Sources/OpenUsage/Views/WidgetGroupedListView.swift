import AppKit
import SwiftUI

struct WidgetGroupedListView: View {
    @Environment(AppContainer.self) private var container
    @Environment(LayoutStore.self) private var layout
    @Environment(WidgetDataStore.self) private var dataStore
    @Environment(AccountRenameStore.self) private var renaming
    @Environment(PopoverState.self) private var popover
    @Environment(\.colorScheme) private var colorScheme
    let reorderSpaceName: String
    @Binding var reorderLift: ReorderLift?
    var editingMenuBar = false
    var sharePasteboard: NSPasteboard = .general

    @State private var frameStore = ReorderFrameStore()
    @State private var activeMetricID: String?
    @State private var activeAccountID: String?
    @State private var activeFamilyID: String?

    var body: some View {
        let families = liveFamilies()
        VStack(alignment: .leading, spacing: DashboardGrid.sectionSpacing) {
            ForEach(families) { family in
                section(family, families: families)
                    .contextMenu {
                        if !editingMenuBar { DashboardMenu(sections: DashboardMenus.provider(family), perform: perform) }
                    }
                    .opacity(activeFamilyID == Self.familyFrameID(family.id) ? 0 : 1)
                    .reorderFrame(id: Self.familyFrameID(family.id), in: .named(reorderSpaceName))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onPreferenceChange(ReorderFramePreferenceKey.self) { frameStore.frames = $0 }
        .animation(Motion.spring, value: families.map(\.id))
        .onChange(of: editingMenuBar) {
            activeMetricID = nil
            activeAccountID = nil
            activeFamilyID = nil
        }
    }

    private func liveFamilies() -> [DashboardFamily] {
        editingMenuBar ? dataStore.menuBarFamilies(using: layout) : dataStore.families(in: layout.displayGroups)
    }

    private func plans(for family: DashboardFamily) -> [String: String] {
        Dictionary(uniqueKeysWithValues: family.accounts.compactMap { account in
            dataStore.plan(of: account).map { (account.id, $0) }
        })
    }

    /// A unified account shows the first of its accounts that needs the user, and Fix opens that one.
    private func status(for account: DashboardAccount) -> AccountStatus {
        let ids = account.accountIDs
        let noticed = ids.first { dataStore.notice(for: $0) != nil }
        let stale = ids.first { dataStore.stalenessHint(for: $0) != nil }
        return AccountStatus(
            refreshing: ids.contains(where: dataStore.refreshingProviderIDs.contains),
            notice: noticed.flatMap(dataStore.notice(for:)),
            staleness: stale.flatMap(dataStore.stalenessHint(for:)),
            onFix: { popover.openAccounts(noticed ?? stale ?? ids[0]) }
        )
    }

    private func section(_ family: DashboardFamily, families: [DashboardFamily]) -> some View {
        DashboardProviderSection(family: family) { isHovered in
            DashboardProviderHeader(
                family: family, isRevealed: isHovered, showsGrip: editingMenuBar && families.count > 1,
                onCopyScreenshot: editingMenuBar ? nil : { shareScreenshot(family.accounts.map(\.id)) }
            )
            .highPriorityGesture(familyDragGesture(for: family))
            .reorderActions(family.id, among: editingMenuBar ? families.map(\.id) : []) { layout.reorderFamily(dragged: family.id, target: $0) }
        } account: { account in
            accountSection(account, in: family)
        }
        .animation(Motion.modeSwitch, value: editingMenuBar)
    }

    private func accountSection(_ account: DashboardAccount, in family: DashboardFamily) -> some View {
        let accountStatus = status(for: account)
        let selected = editingMenuBar ? layout.menuBarIDs(for: account) : []
        return VStack(alignment: .leading, spacing: 0) {
            DashboardAccountCaption(
                account: account, plan: dataStore.plan(of: account), status: accountStatus,
                hasSiblingAccounts: family.accounts.count > 1, editingMenuBar: editingMenuBar
            )
            .highPriorityGesture(accountDragGesture(for: account, in: family), including: account.members.isEmpty ? .all : .subviews)
            .reorderActions(account.id, among: editingMenuBar ? family.accounts.map(\.id) : []) { layout.reorderProvider(dragged: account.id, target: $0) }

            if editingMenuBar, account.lines.isEmpty, account.waitingMetricIDs.isEmpty {
                Text("No readings yet.").foregroundStyle(.secondary)
            }
            DashboardLineStack(account: account) { line in
                if editingMenuBar {
                    editableRow(line, in: account, selected: selected)
                        .transition(.offset(x: -20).combined(with: .opacity))
                } else {
                    liveRow(line, in: account, family: family, status: accountStatus)
                        .transition(.offset(x: 20).combined(with: .opacity))
                }
            }
        }
        .contextMenu {
            if !editingMenuBar, account.members.isEmpty {
                DashboardMenu(
                    sections: DashboardMenus.account(account, status: accountStatus.notice ?? accountStatus.staleness),
                    perform: perform
                )
            }
        }
        .opacity(activeAccountID == account.id ? 0 : 1)
        .reorderFrame(id: account.id, in: .named(reorderSpaceName))
    }

    private func editableRow(_ line: DashboardLine, in account: DashboardAccount, selected: Set<String>) -> some View {
        MenuBarReadingRow(line: line, selected: Binding(
            get: { line.isSelected(in: selected) },
            set: { layout.setMenuBar(line.metricIDs, shown: $0, in: [account]) }
        )) {
            if account.lines.count > 1 {
                ReorderGrip().highPriorityGesture(metricDragGesture(for: line, in: account))
            }
        }
        .reorderActions(line.id, among: account.lines.map(\.id)) { layout.reorderMetric(dragged: line.id, target: $0, in: account) }
        .opacity(activeMetricID == line.id ? 0 : 1)
        .reorderFrame(id: line.id, in: .named(reorderSpaceName))
    }

    @ViewBuilder
    private func liveRow(_ line: DashboardLine, in account: DashboardAccount, family: DashboardFamily, status: AccountStatus) -> some View {
        if account.members.isEmpty {
            DashboardLiveRow(
                line: line,
                resetClaim: container.resetClaim(for: account.id),
                breakdown: dataStore.usageBreakdown(for: line.descriptor),
                accountStatus: status,
                snapshotDate: dataStore.snapshots[account.id]?.refreshedAt,
                onToggleMeterStyle: { dataStore.meterStyle.toggle() },
                onToggleResetDisplay: { dataStore.resetDisplayMode.toggle() }
            )
            .opacity(activeMetricID == line.id ? 0 : 1)
            .highPriorityGesture(metricDragGesture(for: line, in: account))
            .contentShape(Rectangle())
            .contextMenu {
                DashboardMenu(
                    sections: [metricMenu(line, in: account)]
                        + DashboardMenus.account(account, status: status.notice ?? status.staleness),
                    perform: perform
                )
            }
            .reorderFrame(id: line.id, in: .named(reorderSpaceName))
        } else {
            DashboardUnifiedRow(
                line: line,
                resetClaim: container.resetClaim(for:),
                onToggleMeterStyle: { dataStore.meterStyle.toggle() },
                onToggleResetDisplay: { dataStore.resetDisplayMode.toggle() }
            )
            .contextMenu {
                DashboardMenu(sections: [metricMenu(line, in: account)] + DashboardMenus.provider(family), perform: perform)
            }
        }
    }

    private func metricMenu(_ line: DashboardLine, in account: DashboardAccount) -> [DashboardMenuItem] {
        DashboardMenus.metric(line.metricIDs, inMenuBar: line.isSelected(in: layout.menuBarIDs(for: account)))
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
        case .showInMenuBar(let ids, let shown):
            layout.setMenuBar(ids, shown: shown, in: liveFamilies().flatMap(\.accounts))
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
        guard ShareCardRenderer.copy(card, named: family.id, to: sharePasteboard) else { return false }
        popover.shareNotice.present(true)
        return true
    }

    private func visibleLineIDs(for accountID: String) -> [String] {
        liveFamilies().flatMap(\.accounts).first { $0.id == accountID }?.lines.map(\.id) ?? []
    }

    private func metricDragGesture(for line: DashboardLine, in account: DashboardAccount) -> some Gesture {
        reorderDragGesture(
            id: line.id,
            coordinateSpaceName: reorderSpaceName,
            frameStore: frameStore,
            active: $activeMetricID,
            lift: $reorderLift,
            makeLift: { value in
                let preview = Group {
                    if editingMenuBar {
                        MenuBarReadingRow(line: line, selected: .constant(line.isSelected(in: layout.menuBarIDs(for: account)))) {
                            ReorderGrip()
                        }
                    } else {
                        DashboardMetricRow(model: line.data.dashboardRow())
                    }
                }
                .padding(.horizontal, DashboardGrid.cardPadding)
                .liftedRowSurface()
                return ReorderLift.make(id: line.id, preview: AnyView(preview), value: value, frames: frameStore.frames)
            },
            orderedIDs: { visibleLineIDs(for: account.id) },
            reorder: { layout.reorderMetric(dragged: line.id, target: $0, in: account) }
        )
    }

    private static func familyFrameID(_ familyID: String) -> String { "family:\(familyID)" }

    private func accountDragGesture(for account: DashboardAccount, in family: DashboardFamily) -> some Gesture {
        reorderDragGesture(
            id: account.id,
            coordinateSpaceName: reorderSpaceName,
            frameStore: frameStore,
            active: $activeAccountID,
            lift: $reorderLift,
            makeLift: { value in
                let preview = accountPreview(account, in: family, plan: dataStore.plan(of: account))
                    .padding(DashboardGrid.cardPadding)
                    .liftedRowSurface()
                return ReorderLift.make(id: account.id, preview: AnyView(preview), value: value, frames: frameStore.frames)
            },
            orderedIDs: { liveFamilies().first { $0.id == family.id }?.accounts.map(\.id) ?? [] },
            reorder: { layout.reorderProvider(dragged: account.id, target: $0) }
        )
    }

    private func accountPreview(_ account: DashboardAccount, in family: DashboardFamily, plan: String?) -> some View {
        DashboardAccountRows(
            account: account, plan: plan, hasSiblingAccounts: family.accounts.count > 1,
            menuBarIDs: editingMenuBar ? layout.menuBarIDs(for: account) : nil
        )
    }

    private func familyDragGesture(for family: DashboardFamily) -> some Gesture {
        let frameID = Self.familyFrameID(family.id)
        return reorderDragGesture(
            id: frameID,
            coordinateSpaceName: reorderSpaceName,
            frameStore: frameStore,
            active: $activeFamilyID,
            lift: $reorderLift,
            makeLift: { value in
                let plans = plans(for: family)
                let preview = DashboardProviderSection(family: family) { _ in
                    DashboardProviderHeader(family: family, showsGrip: editingMenuBar)
                } account: { account in
                    accountPreview(account, in: family, plan: plans[account.id])
                }
                return ReorderLift.make(id: frameID, preview: AnyView(preview), value: value, frames: frameStore.frames)
            },
            orderedIDs: { liveFamilies().map { Self.familyFrameID($0.id) } },
            reorder: { target in
                layout.reorderFamily(dragged: family.id, target: String(target.dropFirst("family:".count)))
            }
        )
    }
}
