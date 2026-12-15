import AppKit
import SwiftUI

enum DashboardGrid {
    static let cardPadding: CGFloat = 12
    static let cardTopPadding: CGFloat = 8
    static let cardBottomPadding: CGFloat = 10
    static let headerGap: CGFloat = 4
    static let sectionSpacing: CGFloat = 14
    static let accountSpacing: CGFloat = 8
    static let captionGap: CGFloat = 4
    static let columnGap: CGFloat = 8
    static let rowHeight: CGFloat = 22
    static let levelHeight: CGFloat = 9
    static let labelWidth: CGFloat = 90
    static let valueWidth: CGFloat = 52
    /// Fits the widest countdown in the app's language: 56pt in English, wider for longer translations.
    static let resetWidth: CGFloat = {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let countdowns: [String] = [
            String(localized: "\(11)mo") + " " + String(localized: "\(29)d"),
            String(localized: "\(29)d") + " " + String(localized: "\(23)h"),
            String(localized: "\(23)h") + " " + String(localized: "\(59)m")
        ]
        let widths: [CGFloat] = countdowns.map { ($0 as NSString).size(withAttributes: [.font: font]).width }
        return max(56, (widths.max() ?? 0).rounded(.up))
    }()
    static let clockResetWidth: CGFloat = 80

    static let headerFont: Font = .system(size: 15, weight: .semibold)
    static let planFont: Font = .system(size: 10, weight: .medium)
    static var planNSFont: NSFont { .systemFont(ofSize: 11) }
    static let planPadding: CGFloat = 5
    static let captionFont: Font = .system(size: 11, weight: .semibold)

    static let headerHeight: CGFloat = 24
    static let captionHeight = NSLayoutManager().defaultLineHeight(for: planNSFont).rounded(.up)
    static let iconSize: CGFloat = 16
}

/// An account's rows, one under the next, or a skeleton row per metric until its first reading.
struct DashboardLineStack<Row: View>: View {
    let account: DashboardAccount
    @ViewBuilder let row: (DashboardLine) -> Row

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(account.lines) { row($0) }
            if account.provider.kind == .capy, account.lines.contains(where: { $0.descriptor.historyRow != nil && $0.isVisible }) {
                Text("Billed by Capy · Days start at 00:00 UTC")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !account.waitingMetricIDs.isEmpty {
                VStack(spacing: 0) {
                    ForEach(account.waitingMetricIDs, id: \.self) { _ in SkeletonMetricRow() }
                }
                .accessibilityElement()
                .accessibilityLabel("Waiting for Usage")
            }
        }
    }
}

/// A metric row's bar, figure, and reset as grey bars in their own columns.
private struct SkeletonMetricRow: View {
    var body: some View {
        HStack(spacing: DashboardGrid.columnGap) {
            Capsule().frame(width: 54, height: 8)
                .frame(width: DashboardGrid.labelWidth, alignment: .leading)
            Capsule().frame(height: DashboardGrid.levelHeight)
            Capsule().frame(width: 30, height: 8)
                .frame(width: DashboardGrid.valueWidth, alignment: .trailing)
            Capsule().frame(width: 30, height: 7)
                .frame(width: DashboardGrid.resetWidth, alignment: .trailing)
        }
        .skeleton()
        .frame(height: DashboardGrid.rowHeight)
    }
}
