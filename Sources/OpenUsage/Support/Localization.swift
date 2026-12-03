import Foundation

extension String {
    /// English text the app keeps as data, such as a metric's title, read in the app's language.
    var localized: String { String(localized: LocalizationValue(self)) }
}
