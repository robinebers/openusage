import Foundation

enum ResetDisplayMode: String, Hashable, Sendable, CaseIterable {
    case relative
    case absolute

    var label: String {
        switch self {
        case .relative: return String(localized: "Countdown")
        case .absolute: return String(localized: "Exact Time")
        }
    }

    mutating func toggle() {
        self = self == .relative ? .absolute : .relative
    }
}
