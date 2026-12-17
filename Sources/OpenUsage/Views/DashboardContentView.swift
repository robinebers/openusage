import SwiftUI

struct DashboardContentView: View {
    @Environment(LayoutStore.self) private var layout
    @Environment(PopoverState.self) private var popover
    @Binding var reorderLift: ReorderLift?
    @Binding var scrollPosition: ScrollPosition
    @State private var scrollOffset: CGFloat = 0

    @Environment(UpdaterController.self) private var updater

    /// Half the space on each side of the content: it and the bar beside it each hold this much.
    static let barGap: CGFloat = 7

    private struct BannerLayout: Equatable {
        let height: CGFloat
        let customizing: Bool
    }

    var body: some View {
        let customizing = popover.dashboardTab == .allUsage && popover.isCustomizingMenuBar
        PopoverScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    if customizing {
                        DisplaySettingsBannerCard()
                            .padding(.bottom, PanelMetrics.sectionSpacing)
                    } else if let version = updater.availableUpdateVersion {
                        UpdateBannerCard(version: version)
                            .padding(.bottom, PanelMetrics.sectionSpacing)
                            .transition(.scale(scale: 0.95).combined(with: .opacity))
                    }
                }
                .onGeometryChange(for: BannerLayout.self) {
                    BannerLayout(height: $0.size.height, customizing: customizing)
                } action: { old, new in
                    guard old.customizing != new.customizing, popover.dashboardTab == .allUsage, scrollOffset > 0 else { return }
                    scrollPosition.scrollTo(y: max(0, scrollOffset + new.height - old.height))
                }
                widgetContent
            }
            .animation(Motion.spring, value: updater.availableUpdateVersion)
            .padding(.horizontal, PanelMetrics.margin)
            .padding(.vertical, Self.barGap)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollPosition($scrollPosition)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, offset in
            scrollOffset = offset
        }
        .onChange(of: popover.dashboardTab) { scrollPosition.scrollTo(edge: .top) }
    }

    @ViewBuilder
    private var widgetContent: some View {
        if layout.registry.providers.isEmpty {
            EmptyDashboardView { popover.isAddingAccount = true }
        } else if !layout.registry.providers.contains(where: \.isEnabled) {
            Text("All accounts are disabled. Turn one back on in Accounts.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
        } else if layout.displayGroups.isEmpty {
            Text("Every metric is hidden. Turn them back on in Accounts.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
        } else {
            switch popover.dashboardTab {
            case .priority:
                PriorityDashboardView()
            case .allUsage:
                WidgetGroupedListView(reorderLift: $reorderLift, editingMenuBar: popover.isCustomizingMenuBar)
            }
        }
    }
}
