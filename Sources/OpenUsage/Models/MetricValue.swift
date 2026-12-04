import Foundation

struct MetricValue: Hashable, Sendable, Codable {
    var number: Double
    var kind: MetricKind
    /// The value's unit word, such as "credits", kept in English and shown in the app's language.
    var label: String?
    var currencyCode: String?

    init(number: Double, kind: MetricKind, label: LocalizedStringResource? = nil, currencyCode: String? = nil) {
        self.init(number: number, kind: kind, englishLabel: label?.key, currencyCode: currencyCode)
    }

    /// For a unit word already declared as a `LocalizedStringResource` elsewhere.
    init(number: Double, kind: MetricKind, englishLabel: String?, currencyCode: String? = nil) {
        self.number = number
        self.kind = kind
        self.label = englishLabel
        self.currencyCode = currencyCode
    }
}
