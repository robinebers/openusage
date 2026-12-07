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

    static let headerFont: Font = .system(size: 15, weight: .semibold)
    static let planFont: Font = .system(size: 10, weight: .medium)
    static var planNSFont: NSFont { .systemFont(ofSize: 11) }
    static let planPadding: CGFloat = 5
    static let captionFont: Font = .system(size: 11, weight: .semibold)

    static let headerHeight: CGFloat = 24
    static let captionHeight = NSLayoutManager().defaultLineHeight(for: planNSFont).rounded(.up)
    static let iconSize: CGFloat = 16
}

/// Keep bars aligned across providers. The minimum widths fit 100% and 23h 59m.
/// A wider amount or reset expands only its own column, for as long as it is on the dashboard.
struct DashboardColumns: Equatable, PreferenceKey {
    var value: CGFloat = 36
    var reset: CGFloat = 48

    static let defaultValue = DashboardColumns()

    static func measuring(_ width: CGFloat, for column: WritableKeyPath<Self, CGFloat>) -> Self {
        var result = Self()
        result[keyPath: column] = max(result[keyPath: column], width.rounded(.up))
        return result
    }

    static func reduce(value: inout Self, nextValue: () -> Self) {
        let next = nextValue()
        value.value = max(value.value, next.value)
        value.reset = max(value.reset, next.reset)
    }
}

extension EnvironmentValues {
    @Entry var dashboardColumns = DashboardColumns()
}

extension View {
    /// Measure the fixed-size text inside the column so a previously wide column can shrink again.
    func dashboardColumn(_ column: WritableKeyPath<DashboardColumns, CGFloat>, in columns: DashboardColumns) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: DashboardColumns.self, value: .measuring(proxy.size.width, for: column))
            }
        }
        .frame(minWidth: columns[keyPath: column], alignment: .trailing)
    }
}

/// An account's rows, one under the next, or a skeleton row per metric until its first reading.
struct DashboardLineStack<Row: View>: View {
    let account: DashboardAccount
    @ViewBuilder let row: (DashboardLine) -> Row

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(account.lines) { row($0) }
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
    @Environment(\.dashboardColumns) private var columns

    var body: some View {
        HStack(spacing: DashboardGrid.columnGap) {
            Capsule().frame(width: 54, height: 8)
                .frame(width: DashboardGrid.labelWidth, alignment: .leading)
            Capsule().frame(height: DashboardGrid.levelHeight)
            Capsule().frame(width: 30, height: 8)
                .frame(width: columns.value, alignment: .trailing)
            Capsule().frame(width: 30, height: 7)
                .frame(width: columns.reset, alignment: .trailing)
        }
        .skeleton()
        .frame(height: DashboardGrid.rowHeight)
    }
}
