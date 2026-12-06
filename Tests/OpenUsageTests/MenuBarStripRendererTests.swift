import AppKit
import XCTest
@testable import OpenUsage

/// The status item's image. The Text strip ships with zero transparent margins, so the status item hugs its
/// artwork and the menu bar's own padding is the only gap next to neighboring items: `visibleBounds(of:)`
/// finds the opaque pixel box in `CGImage.cropping(to:)`'s coordinate space (top-left origin — an off-center
/// mark pins the orientation). An available update forces the app icon, with a dot at its top-right, onto the
/// far right, whatever the strip shows; without one, the strip is what it was.
@MainActor
final class MenuBarStripRendererTests: XCTestCase {
    func testVisibleBoundsFindsOffCenterContent() throws {
        let image = try makeImage(width: 20, height: 10, opaqueRect: CGRect(x: 4, y: 1, width: 3, height: 2))

        let bounds = try XCTUnwrap(MenuBarStripRenderer.visibleBounds(of: image))
        XCTAssertEqual(bounds, CGRect(x: 4, y: 1, width: 3, height: 2))

        let trimmed = try XCTUnwrap(image.cropping(to: bounds))
        XCTAssertEqual(MenuBarStripRenderer.visibleBounds(of: trimmed), CGRect(x: 0, y: 0, width: 3, height: 2))
    }

    func testVisibleBoundsNilForFullyTransparentImage() throws {
        let image = try makeImage(width: 8, height: 8, opaqueRect: nil)
        XCTAssertNil(MenuBarStripRenderer.visibleBounds(of: image))
    }

    func testTextImageHasNoTransparentMargins() throws {
        let content = MenuBarContent(items: [
            item("claude.session", "Session", "99%"),
            item("claude.weekly", "Weekly", "87%"),
        ])

        let image = try XCTUnwrap(MenuBarStripRenderer.image(for: content))
        var rect = CGRect(origin: .zero, size: image.size)
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        let bounds = try XCTUnwrap(MenuBarStripRenderer.visibleBounds(of: cgImage))

        XCTAssertEqual(bounds, CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        XCTAssertTrue(image.isTemplate)
        XCTAssertEqual(image.accessibilityDescription, content.accessibilityText)
    }

    func testTheStripFitsTheMenuBarWithABadgeADescenderAndTheOverflow() throws {
        let plain = MenuBarContent(items: [item("claude.weekly", "Weekly", "99%")])
        let badged = MenuBarContent(items: [
            item("claude@1.weekly", "Weekly", "99%", badge: "A1"),
            item("claude@2.spring", "Spring", "$12K", badge: "P"),
        ], overflow: 12)

        for content in [plain, badged] {
            let image = try XCTUnwrap(MenuBarStripRenderer.image(for: content))
            XCTAssertLessThanOrEqual(image.size.height, Self.menuBarHeight, content.accessibilityText)
        }
    }

    func testTheItemsAndTheOverflowEachWidenTheStrip() throws {
        let one = MenuBarContent(items: [item("claude.session", "Session", "99%")])
        let two = MenuBarContent(items: [item("claude.session", "Session", "99%"), item("claude.weekly", "Weekly", "87%")])
        var more = two
        more.overflow = 7

        let widths = try [one, two, more].map { try XCTUnwrap(MenuBarStripRenderer.image(for: $0)).size.width }
        XCTAssertGreaterThan(widths[1], widths[0] * 1.5, "two limits of one account drew one item")
        XCTAssertGreaterThan(widths[2], widths[1] + 11, "the overflow drew nothing")
    }

    // MARK: - Update dot

    func testAnUpdateWithNothingRunningOutDotsTheAppIconAtItsOwnSize() throws {
        let plain = MenuBarStripRenderer.appIcon
        let dotted = try XCTUnwrap(MenuBarStripRenderer.image(for: MenuBarContent(items: [], updateAvailable: true)))

        XCTAssertEqual(dotted.size, plain.size)
        XCTAssertTrue(dotted.isTemplate)
        let before = try raster(plain)
        let after = try raster(dotted)
        let corner = before.width / 2
        XCTAssertEqual(before.alpha(x: before.width - 3, y: 2), 0)
        XCTAssertEqual(after.alpha(x: after.width - 3, y: 2), 255, "no dot at the top-right")
        for y in 0..<before.height {
            for x in 0..<before.width where x < corner || y > before.height - corner {
                XCTAssertEqual(after.alpha(x: x, y: y), before.alpha(x: x, y: y), "the dot changed the icon outside its corner at \(x),\(y)")
            }
        }
    }

    func testAnUpdateAddsTheDottedAppIconAfterTheOverflow() throws {
        let strip = MenuBarContent(items: [item("claude.session", "Session", "99%"), item("claude.weekly", "Weekly", "87%")], overflow: 7)
        var updated = strip
        updated.updateAvailable = true

        let without = try XCTUnwrap(MenuBarStripRenderer.image(for: strip))
        let with = try XCTUnwrap(MenuBarStripRenderer.image(for: updated))

        XCTAssertGreaterThan(with.size.width, without.size.width + 20, "the app icon drew nothing")
        XCTAssertTrue(with.isTemplate)
        XCTAssertEqual(with.accessibilityDescription, strip.accessibilityText + "; Update available")
        XCTAssertTrue(try lastColumnInk(of: without).contains(try raster(without).height / 2), "the overflow is no longer last")
        let last = try XCTUnwrap(lastColumnInk(of: with).max())
        XCTAssertLessThan(last, try raster(with).height / 2, "the far right is not the icon's top-right dot")
    }

    /// Finishing a session makes the app an accessory again, which the test undoes: left that way, the test
    /// process could be activated by every window test after this one.
    func testFinishingUpdateSessionClearsIndicator() {
        QuietTestProcess.install()
        let updater = UpdaterController()
        updater.availableUpdateVersion = "0.8.1"

        updater.standardUserDriverWillFinishUpdateSession()
        if !QuietTestProcess.focusTestsRequested { NSApp.setActivationPolicy(.prohibited) }

        XCTAssertNil(updater.availableUpdateVersion)
    }

    /// The system menu bar, with the room it leaves on a Mac without a notch.
    private static let menuBarHeight: CGFloat = 22

    private func item(_ id: String, _ label: String, _ value: String, badge: String? = nil) -> MenuBarContent.Item {
        MenuBarContent.Item(
            id: id,
            provider: Provider(id: String(id.prefix { $0 != "." }), kind: .claude, badge: badge),
            label: label,
            shortLabel: label,
            value: value
        )
    }

    /// Draws an optional opaque rect (given in top-left-origin pixel coordinates) on a transparent
    /// canvas. The fill converts to the context's bottom-left-origin user space, so the produced
    /// `CGImage` has the block exactly where the test expects it.
    private func makeImage(width: Int, height: Int, opaqueRect: CGRect?) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        if let rect = opaqueRect {
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
        }
        return try XCTUnwrap(context.makeImage())
    }

    /// The rows, counted from the top, with ink in the image's rightmost column.
    private func lastColumnInk(of image: NSImage) throws -> [Int] {
        let pixels = try raster(image)
        return (0..<pixels.height).filter { pixels.alpha(x: pixels.width - 1, y: $0) > 0 }
    }

    private struct Raster {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        func alpha(x: Int, y: Int) -> UInt8 { bytes[(y * width + x) * 4 + 3] }
    }

    /// The image drawn at 2x, read top row first.
    private func raster(_ image: NSImage) throws -> Raster {
        let width = Int((image.size.width * 2).rounded(.up))
        let height = Int((image.size.height * 2).rounded(.up))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return Raster(width: width, height: height, bytes: bytes)
    }
}
