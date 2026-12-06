import Foundation

/// How much the app writes to unified logging. The key and raw values are 0.7.x's, so a saved choice
/// still applies. The cases run from least to most verbose, which `includes` relies on.
enum LogLevelSetting: String, Hashable, Sendable, CaseIterable {
    case error
    case warn
    case info
    case debug

    static let key = "logLevel"

    static var current: LogLevelSetting { UserDefaults.standard.enumValue(forKey: key, default: .info) }

    var label: String {
        switch self {
        case .error: String(localized: "Error")
        case .warn: String(localized: "Warning")
        case .info: String(localized: "Info")
        case .debug: String(localized: "Debug")
        }
    }

    func includes(_ line: LogLevelSetting) -> Bool {
        Self.allCases.firstIndex(of: line)! <= Self.allCases.firstIndex(of: self)!
    }
}
