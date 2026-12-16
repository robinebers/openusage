import AppKit

/// Each account has one mark. Read down each pair, then across to the next column.
/// An unpaired last reading gets the larger type.
@MainActor
enum MenuBarStripLayout {
    typealias Item = MenuBarContent.Item
    static let markSize: CGFloat = 16
    static let markGap: CGFloat = 4

    struct Column: Identifiable {
        let items: [Item]
        let mark: Provider?
        let gap: CGFloat
        let font: NSFont
        let width: CGFloat

        var id: String { items[0].id }

        func hasSameAppearance(as other: Column) -> Bool {
            mark?.icon == other.mark?.icon && mark?.badge == other.mark?.badge &&
                items.elementsEqual(other.items) { $0.value == $1.value }
        }

        @MainActor var totalWidth: CGFloat {
            guard let mark else { return gap + width }
            let badge = AccountBadge.overhang(for: mark.badge).width
            return gap + markSize + badge + markGap + width
        }
    }

    static func availableWidth(window: CGRect?, screen: CGRect?, rightOfNotch: CGRect?) -> CGFloat? {
        guard let window, let screen, !window.intersection(screen).isEmpty,
              window.maxY > screen.maxY - window.height else { return nil }
        return availableWidth(rightEdge: window.maxX, screen: screen, rightOfNotch: rightOfNotch)
    }

    /// A status item grows left from its right edge. Allow for the button's side margins
    /// and a small gap before the notch.
    static func availableWidth(rightEdge: CGFloat, screen: CGRect, rightOfNotch: CGRect?) -> CGFloat {
        let area = rightOfNotch ?? screen
        return max(0, min(rightEdge, area.maxX) - area.minX - 24)
    }

    private static func column(_ items: [Item], mark: Provider?, gap: CGFloat) -> Column {
        let font: NSFont = items.count == 1
            ? .monospacedDigitSystemFont(ofSize: 12, weight: .bold)
            : .monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
        let width = items.reduce(CGFloat.zero) { width, item in
            return max(width, ceil((item.value as NSString).size(withAttributes: [.font: font]).width))
        }
        return Column(items: items, mark: mark, gap: gap, font: font, width: width)
    }

    static func columns(for content: MenuBarContent) -> [Column] {
        let items = content.items
        let width = content.availableWidth
        var columns: [Column] = []
        var used: CGFloat = content.updateAvailable ? markSize : 0
        var index = 0
        while index < items.count {
            let first = items[index]
            let sameAccount = index > 0 && items[index - 1].provider.id == first.provider.id
            let mark = sameAccount ? nil : first.provider
            let gap: CGFloat = used == 0 ? 0 : (sameAccount ? 5 : 11)
            // A pair can be narrower than its first value alone. Try the pair first.
            let hasPartner = index + 1 < items.count && items[index + 1].provider.id == first.provider.id
            let values = hasPartner ? [first, items[index + 1]] : [first]
            var next = column(values, mark: mark, gap: gap)
            if hasPartner && used + next.totalWidth > width {
                next = column([first], mark: mark, gap: gap)
            }
            guard used + next.totalWidth <= width else { break }
            columns.append(next)
            used += next.totalWidth
            index += next.items.count
            if next.items.count < values.count { break }
        }
        return columns
    }
}
