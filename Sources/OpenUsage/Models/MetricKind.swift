import Foundation

enum MetricKind: String, Hashable, Sendable, Codable {
    case percent
    case dollars
    case count
}

extension MetricKind {
    /// How many steps of a row's figure make one unit: whole percents, tenths of a count, cents.
    var displaySteps: Double {
        switch self {
        case .percent: 1
        case .count: 10
        case .dollars: 100
        }
    }
}
