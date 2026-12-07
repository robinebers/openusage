import SwiftUI

/// A unified limit's row. Hovering or clicking it lists each account's own reading of the limit, or for Limit
/// Resets each account's own resets, since a reset refills only its own account.
struct DashboardUnifiedRow: View {
    let line: DashboardLine
    let resetClaim: (String) -> ResetClaimService?
    var onToggleMeterStyle: (() -> Void)?
    var onToggleResetDisplay: (() -> Void)?

    @State private var hover = HoverPopoverState()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            DashboardMetricRow(
                model: line.data.dashboardRow(now: context.date),
                onToggleMeterStyle: line.data.hasMeterStyleToggle ? onToggleMeterStyle : nil,
                onToggleResetDisplay: onToggleResetDisplay,
                valueTooltip: line.data.meterStyleTooltip,
                resetTooltip: line.data.resetTooltip(now: context.date)
            )
        }
        .contentShape(Rectangle())
        .onTapGesture { hover.openDetails() }
        .hoverHighlight(hover.overInline || hover.isPresented)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Show each account")
        .hoverDetail(hover) {
            if line.data.showsResetExpiries {
                UnifiedResetsDetail(line: line, resetClaim: resetClaim, hover: hover)
            } else {
                UnifiedLimitDetail(line: line)
            }
        }
        .onDisappear { hover.dismiss() }
    }
}

/// Every account with the limit, each with its own bar, amount and reset. A used-up account stays red.
struct UnifiedLimitDetail: View {
    let line: DashboardLine
    @State private var columns = DashboardColumns()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: DashboardGrid.columnGap) {
                    Text(line.data.title)
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                    Text("^[\(line.members.count) Account](inflect: true)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 4)
                ForEach(line.members) { member in
                    DashboardMetricRow(model: row(of: member, now: context.date), account: member.provider)
                }
            }
            .environment(\.dashboardColumns, columns)
            .onPreferenceChange(DashboardColumns.self) { columns = $0 }
            .padding(14)
            .frame(width: 310)
        }
    }

    private func row(of member: DashboardLine.Member, now: Date) -> DashboardRowModel {
        var row = member.line.data.dashboardRow(now: now)
        row.label = member.provider.accountName
        return row
    }
}

/// Each account's resets under its name. Using one claims it on that account.
struct UnifiedResetsDetail: View {
    let line: DashboardLine
    let resetClaim: (String) -> ResetClaimService?
    let hover: HoverPopoverState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(line.members) { member in
                Text(member.provider.accountName)
                    .font(DashboardGrid.captionFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accountNameStyle(of: member.provider)
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                RateLimitResetsDetail(data: member.line.data, service: resetClaim(member.provider.id), hover: hover)
            }
        }
        .padding(.bottom, 14)
        .fixedSize(horizontal: false, vertical: true)
    }
}
