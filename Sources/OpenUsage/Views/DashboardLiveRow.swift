import SwiftUI

struct DashboardLiveRow: View {
    let line: DashboardLine
    /// Read only by the resets row, when it builds its detail.
    var resetClaim: () -> ResetClaimService? = { nil }
    var breakdown: UsageBreakdown?
    var accountStatus = AccountStatus()
    var snapshotDate: Date?
    var onToggleMeterStyle: (() -> Void)?
    var onToggleResetDisplay: (() -> Void)?

    @Environment(\.reduceAnimations) private var reduceAnimations
    @Environment(\.colorScheme) private var colorScheme
    @State private var hover = HoverPopoverState()

    var body: some View {
        Group {
            if line.data.resetsAt != nil || !line.data.expiriesAt.isEmpty {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    row(now: context.date)
                }
            } else {
                row(now: Date())
            }
        }
        .onDisappear { hover.dismiss() }
    }

    private func row(now: Date) -> some View {
        DashboardMetricRow(
            model: line.data.dashboardRow(now: now),
            onToggleMeterStyle: line.data.hasMeterStyleToggle ? onToggleMeterStyle : nil,
            onToggleResetDisplay: onToggleResetDisplay,
            paceTooltip: line.data.paceTooltip(now: now),
            valueTooltip: line.data.meterStyleTooltip,
            resetTooltip: line.data.resetTooltip(now: now),
            figure: figure
        )
    }

    private var figure: (AnyView) -> AnyView {
        if line.data.showsResetExpiries { return { AnyView(hoverTrigger($0) { resetsDetail }) } }
        if case let .window(window, _, _) = line.descriptor.historyRow {
            return {
                AnyView(hoverTrigger($0) {
                    UsageBreakdownDetail(
                        content: breakdown.map(UsageBreakdownDetail.Content.reported)
                            ?? .saved(window, figures: line.data.unboundedFigures, status: accountStatus, date: snapshotDate),
                        provider: provider,
                        animates: !reduceAnimations,
                        onCopy: copy
                    )
                })
            }
        }
        return { $0 }
    }

    private var provider: Provider {
        Provider(id: line.descriptor.providerID, kind: line.descriptor.providerKind)
    }

    private func copy(_ breakdown: UsageBreakdown, showing figure: ModelFigure) -> Bool {
        let card = UsageBreakdownShareCard(provider: provider, breakdown: breakdown, figure: figure, appearance: colorScheme)
        return ShareCardRenderer.copy(card, named: line.descriptor.id)
    }

    private func hoverTrigger<Detail: View>(_ figure: AnyView, @ViewBuilder detail: @escaping () -> Detail) -> some View {
        let lit = hover.overInline || hover.isPresented
        return Button(action: hover.openDetails) { figure }
            .buttonStyle(.plain)
            .accessibilityHint("Show details")
            .hoverHighlight(lit)
            .contentShape(Rectangle())
            .onContinuousHover { hover.inlineHover($0.isActive) }
            .motionAwareHoverPopover(hover, detail: detail)
    }

    private var resetsDetail: some View {
        let service = resetClaim()
        return RateLimitResetsDetail(
            count: line.data.resetCreditCount,
            expiries: line.data.expiriesAt,
            items: service?.items ?? [],
            showsActions: hover.openedExplicitly,
            onPinChange: { pinned in hover.setPinned(pinned) },
            claim: service.map { service in
                { item, requestID in await service.claim(item, requestID: requestID) }
            }
        )
        .padding(.vertical, 14)
    }
}
