import Foundation

struct CLIArguments: Equatable, Sendable {
    var providerID: String?
    var showHelp = false
    var showVersion = false
    var force = false
    var refresh = false

    static func parse(_ arguments: [String]) throws -> CLIArguments {
        var parsed = CLIArguments()
        for argument in arguments {
            switch argument {
            case "-h", "--help": parsed.showHelp = true
            case "-v", "--version": parsed.showVersion = true
            case "--force": parsed.force = true
            case "--refresh": parsed.refresh = true
            default:
                if argument.hasPrefix("-") {
                    throw CLIError.usage("Unknown option: \(argument)")
                }
                guard parsed.providerID == nil else {
                    throw CLIError.usage("Only one provider can be requested at a time.")
                }
                parsed.providerID = argument.lowercased()
            }
        }
        return parsed
    }
}

enum CLIError: Error, Equatable {
    case usage(String)
}
