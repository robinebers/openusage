import SwiftUI

struct DashboardProviderSection<Header: View, Account: View>: View {
    let family: DashboardFamily
    @ViewBuilder var header: (_ isHovered: Bool) -> Header
    @ViewBuilder var account: (DashboardAccount) -> Account

    @State private var isHovered = false
    @Environment(PopoverState.self) private var popover: PopoverState?

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardGrid.headerGap) {
            header(isHovered)
            VStack(alignment: .leading, spacing: DashboardGrid.accountSpacing) {
                ForEach(family.accounts) { account($0) }
            }
            .padding(.horizontal, DashboardGrid.cardPadding)
            .padding(.top, DashboardGrid.cardTopPadding)
            .padding(.bottom, DashboardGrid.cardBottomPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onChange(of: popover?.popoverShown) { _, shown in
            if shown == false { isHovered = false }
        }
    }
}

extension DashboardProviderSection where Header == DashboardProviderHeader {
    init(family: DashboardFamily, @ViewBuilder account: @escaping (DashboardAccount) -> Account) {
        self.init(family: family, header: { _ in DashboardProviderHeader(provider: family.provider) }, account: account)
    }
}

struct DashboardProviderHeader: View {
    let provider: Provider
    var isRevealed = false
    var showsGrip = false
    var onCopyScreenshot: (() -> Bool)?

    var body: some View {
        HStack(spacing: 0) {
            Text(provider.displayName)
                .font(DashboardGrid.headerFont)
                .lineLimit(1)
            Spacer(minLength: DashboardGrid.columnGap)
            if let onCopyScreenshot {
                CopyFeedbackButton(
                    accessibilityLabel: String(localized: "Copy \(provider.displayName) Screenshot"),
                    isRevealed: isRevealed,
                    action: onCopyScreenshot
                )
                .padding(.trailing, 6)
            }
            ProviderIcon(id: provider.icon, side: DashboardGrid.iconSize, inset: 0.04)
                .accessibilityHidden(true)
            if showsGrip {
                ReorderGrip().padding(.leading, DashboardGrid.columnGap).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, DashboardGrid.cardPadding)
        .frame(height: DashboardGrid.headerHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct DashboardAccountCaption: View {
    let account: DashboardAccount
    var plan: String?
    var status = AccountStatus()
    var hasSiblingAccounts = false
    var editingMenuBar = false
    var capyUsage: CapyUsage?

    @Environment(AccountRenameStore.self) private var renaming: AccountRenameStore?

    /// A sole default-named account sits under its provider's name. Siblings need separate drag handles.
    private var showsName: Bool {
        hasSiblingAccounts || account.provider.labelBesideName != nil || renaming?.edit?.providerID == account.id
    }

    @ViewBuilder
    var body: some View {
        if showsName || account.provider.domain != nil || plan != nil || capyUsage != nil || status.isShowing {
            caption.padding(.bottom, DashboardGrid.captionGap)
        }
    }

    private var caption: some View {
        HStack(spacing: 6) {
            if showsName {
                AccountNameLabel(account: account)
                    .foregroundStyle(.secondary)
            }
            if let domain = account.provider.domain {
                Text(domain)
                    .font(DashboardGrid.captionFont)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            status.glyph
            Spacer(minLength: DashboardGrid.columnGap)
            if let capyUsage, capyUsage.hasDetail, !editingMenuBar {
                CapyOrganizationBadge(usage: capyUsage)
            } else if let plan {
                PlanBadge(plan: plan)
            }
            if editingMenuBar, hasSiblingAccounts {
                ReorderGrip().accessibilityHidden(true)
            }
        }
        .frame(height: DashboardGrid.captionHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct PlanBadge: View {
    let plan: String
    var disclosure = false

    var body: some View {
        HStack(spacing: 4) {
            Text(plan)
            if disclosure { Image(systemName: "chevron.forward").imageScale(.small) }
        }
            .font(DashboardGrid.planFont)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, DashboardGrid.planPadding)
            .frame(height: DashboardGrid.captionHeight)
            .background(Theme.controlFill, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// An account's name, marked when it's mirrored from a CLIProxyAPI hub.
private struct AccountNameLabel: View {
    let account: DashboardAccount

    @Environment(AccountRenameStore.self) private var renaming: AccountRenameStore?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            name
            if account.provider.hubHost != nil {
                Text(" \(Image(nsImage: ProviderMarks.image(for: CLIProxyHub.markID, side: DashboardGrid.planNSFont.capHeight, inset: 0)).renderingMode(.template))")
                    .font(DashboardGrid.captionFont)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private var name: some View {
        if let renaming, let edit = renaming.edit, edit.providerID == account.id {
            InlineRenameField(renaming: renaming, edit: edit)
                .font(DashboardGrid.captionFont)
                .fixedSize()
        } else {
            Text(account.name)
                .font(DashboardGrid.captionFont)
                .lineLimit(1)
                .accountNameStyle(of: account.provider)
                .onTapGesture(count: 2) { renaming?.begin(account.id) }
        }
    }
}

struct AccountStatus {
    var refreshing = false
    var notice: String?
    var staleness: String?
    /// Opens the account's page, the same as Fix on Priority.
    var onFix: (() -> Void)?

    var isShowing: Bool { refreshing || notice != nil || staleness != nil }

    @MainActor @ViewBuilder
    var glyph: some View {
        if refreshing {
            MotionAwareProgressView(controlSize: .mini)
                .accessibilityLabel("Refreshing")
        } else if let notice {
            Button { onFix?() } label: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.notice)
            }
            .buttonStyle(.plain)
            .disabled(onFix == nil)
            .hoverTooltip(notice)
            .accessibilityLabel(notice)
        } else if let staleness {
            Image(systemName: "clock")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
                .hoverTooltip(staleness)
                .accessibilityLabel(staleness)
        }
    }
}

struct DashboardAccountRows: View {
    let account: DashboardAccount
    var plan: String?
    var hasSiblingAccounts = false
    var menuBarIDs: Set<String>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DashboardAccountCaption(account: account, plan: plan, hasSiblingAccounts: hasSiblingAccounts, editingMenuBar: menuBarIDs != nil)
            DashboardLineStack(account: account) { line in
                if let menuBarIDs {
                    MenuBarReadingRow(line: line, selected: .constant(line.isSelected(in: menuBarIDs))) {
                        if account.lines.count > 1 { ReorderGrip() }
                    }
                } else {
                    DashboardMetricRow(model: line.data.dashboardRow())
                }
            }
        }
    }
}
