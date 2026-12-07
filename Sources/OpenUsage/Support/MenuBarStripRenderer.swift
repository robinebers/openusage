import AppKit
import SwiftUI

@MainActor
enum MenuBarStripRenderer {
    static func image(for content: MenuBarContent) -> NSImage? {
        guard !content.isEmpty else { return content.updateAvailable ? appIconWithUpdateDot : nil }
        let columns = MenuBarStripLayout.columns(for: content)
        guard !columns.isEmpty else {
            let fallback = (content.updateAvailable ? appIconWithUpdateDot : appIcon).copy() as? NSImage
            fallback?.accessibilityDescription = content.accessibilityText
            return fallback
        }
        let renderer = ImageRenderer(content: MenuBarTextStrip(columns: columns, updateAvailable: content.updateAvailable))
        renderer.scale = 2
        guard let rendered = renderer.cgImage else { return nil }
        let cgImage = trimmedToVisibleContent(rendered) ?? rendered
        let image = NSImage(
            cgImage: cgImage,
            size: NSSize(width: CGFloat(cgImage.width) / renderer.scale, height: CGFloat(cgImage.height) / renderer.scale)
        )
        image.isTemplate = true
        image.accessibilityDescription = content.accessibilityText
        return image
    }

    static var appIcon: NSImage {
        ProviderMarks.image(for: "openusage", side: 18, inset: 0.08)
    }

    /// The app icon at the same size with a dot in its top-right corner, cut out of the mark so the two
    /// never touch.
    static var appIconWithUpdateDot: NSImage {
        let icon = appIcon
        let image = NSImage(size: icon.size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            icon.draw(in: rect)
            let dot = CGRect(x: rect.maxX - 5, y: rect.maxY - 5, width: 5, height: 5)
            context.setBlendMode(.clear)
            context.fillEllipse(in: dot.insetBy(dx: -1, dy: -1))
            context.setBlendMode(.normal)
            context.setFillColor(.black)
            context.fillEllipse(in: dot)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = String(localized: "Update available")
        return image
    }

    nonisolated static func trimmedToVisibleContent(_ image: CGImage) -> CGImage? {
        guard let bounds = visibleBounds(of: image) else { return nil }
        return image.cropping(to: bounds)
    }

    nonisolated static func visibleBounds(of image: CGImage) -> CGRect? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        var alpha = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &alpha, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in 0..<height {
            let row = y * width
            for x in 0..<width where alpha[row + x] != 0 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }
}

private struct MenuBarTextStrip: View {
    private typealias Layout = MenuBarStripLayout
    let columns: [MenuBarStripLayout.Column]
    let updateAvailable: Bool

    var body: some View {
        HStack(spacing: 0) {
            if updateAvailable {
                Image(nsImage: MenuBarStripRenderer.appIconWithUpdateDot)
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: Layout.markSize, height: Layout.markSize)
            }
            ForEach(columns) { column in
                HStack(spacing: Layout.markGap) {
                    if let provider = column.mark { mark(provider) }
                    VStack(alignment: .trailing, spacing: 0) {
                        ForEach(column.items) { item in
                            Text(item.value).fixedSize()
                                .frame(height: column.items.count == 2 ? 10 : nil)
                        }
                    }
                    .font(Font(column.font))
                    .frame(width: column.width, alignment: .trailing)
                }
                .padding(.leading, column.gap)
            }
        }
        .foregroundStyle(.black)
        .lineLimit(1)
        .fixedSize()
        .compositingGroup()
    }

    private func mark(_ provider: Provider) -> some View {
        let overhang = AccountBadge.overhang(for: provider.badge)
        return Image(nsImage: ProviderMarks.image(for: provider.icon, side: Layout.markSize, inset: 0.04))
            .renderingMode(.template)
            .overlay(alignment: .bottomTrailing) {
                if let badge = provider.badge {
                    AccountBadge(text: badge)
                        .offset(x: overhang.width, y: overhang.height)
                }
            }
            .compositingGroup()
            .padding(.trailing, overhang.width)
            .padding(.vertical, overhang.height)
    }
}
