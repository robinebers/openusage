import SwiftUI
import XCTest
@testable import OpenUsage

@MainActor
final class SeverityTextContrastTests: XCTestCase {
    /// System red was harder to read on the dark panel than the gray values beside it (#1830).
    func testWarningValuesReadAtLeastAsEasilyAsTheValuesBesideThem() {
        for scheme in [ColorScheme.light, .dark] {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            func composite(_ color: Color, over base: [Float]) -> [Float] {
                let top = color.resolve(in: environment)
                return zip([top.red, top.green, top.blue], base).map { $0 * top.opacity + $1 * (1 - top.opacity) }
            }
            func luminance(_ rgb: [Float]) -> Float {
                let color = Color.Resolved(red: rgb[0], green: rgb[1], blue: rgb[2])
                return 0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue
            }
            let card = composite(Theme.cardFill, over: composite(Theme.panelBody, over: [0, 0, 0]))
            func contrast(_ color: Color) -> Float {
                let pair = [luminance(composite(color, over: card)), luminance(card)]
                return (pair.max()! + 0.05) / (pair.min()! + 0.05)
            }

            let neighbour = contrast(Color(nsColor: .secondaryLabelColor))
            for severity in [WidgetData.MeterSeverity.warning, .critical] {
                XCTAssertGreaterThanOrEqual(contrast(Theme.severityTextColor(severity)), neighbour, "\(severity) in \(scheme)")
            }
        }
    }
}
