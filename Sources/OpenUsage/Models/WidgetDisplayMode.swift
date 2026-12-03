import Foundation

enum WidgetDisplayMode: String, Hashable, Sendable, CaseIterable {
    case used
    case remaining

    var label: String {
        switch self {
        case .used: return String(localized: "Used")
        case .remaining: return String(localized: "Left")
        }
    }

    mutating func toggle() {
        self = self == .used ? .remaining : .used
    }
}
