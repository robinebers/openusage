import Foundation
import OpenUsage

@MainActor
struct CLIRefreshWaiter {
    let channel: any CLIRefreshTransport
    var acknowledgementTimeout: TimeInterval = 2
    var completionTimeout = CLIRefreshChannel.completionTimeout

    enum Reply: Equatable {
        case unavailable
        case timedOut
        case done([String: CLIRefreshStatus])
    }

    func request(providerID: String?) -> Reply {
        let id = UUID()
        var accepted = false
        var statuses: [String: CLIRefreshStatus]?
        channel.observe { message in
            switch message {
            case .accepted(id): accepted = true
            case .done(id, let results): statuses = results
            default: break
            }
        }
        channel.post(.request(id, providerID: providerID))
        defer { withExtendedLifetime(channel) {} }
        wait(upTo: acknowledgementTimeout) { accepted }
        guard accepted else { return .unavailable }
        wait(upTo: completionTimeout) { statuses != nil }
        return statuses.map(Reply.done) ?? .timedOut
    }

    private func wait(upTo timeout: TimeInterval, until finished: () -> Bool) {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while !finished() {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return }
            CFRunLoopRunInMode(.defaultMode, remaining, true)
        }
    }
}
