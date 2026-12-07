import Foundation

/// Reuse the saved numeric limits from earlier releases, now counted per account.
enum MenuBarLimit: String, Codable, Hashable, Sendable, CaseIterable {
    case upToOne
    case upToTwo
    case upToThree
    case upToFour
    case upToFive
    case all

    var count: Int? {
        switch self {
        case .upToOne: 1
        case .upToTwo: 2
        case .upToThree: 3
        case .upToFour: 4
        case .upToFive: 5
        case .all: nil
        }
    }

    var label: String {
        count?.formatted() ?? String(localized: "All")
    }
}
