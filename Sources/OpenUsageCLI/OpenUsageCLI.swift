import Darwin
import Foundation
import OpenUsage

@main
struct OpenUsageCLI {
    @MainActor
    static func main() {
        do {
            let arguments = try CLIArguments.parse(Array(CommandLine.arguments.dropFirst()))
            if arguments.showHelp {
                print(help)
                return
            }

            let app = AppBundleLocator.locate()
            if arguments.showVersion {
                print(app.version.map { "openusage \($0)" } ?? "openusage (development build)")
                return
            }

            if arguments.force {
                warn("--force does nothing")
            }
            guard let defaults = UserDefaults(suiteName: app.bundleIdentifier) else {
                fail("Could not open the OpenUsage settings domain.", code: 4)
            }
            var reader = try UsageReader(defaults, providerID: arguments.providerID)
            var reply: CLIRefreshWaiter.Reply?
            if arguments.refresh, !reader.providerIDs.isEmpty {
                let channel = CLIRefreshChannel(bundleIdentifier: app.bundleIdentifier)
                reply = CLIRefreshWaiter(channel: channel).request(providerID: arguments.providerID)
                reader.synchronizeAfterRefresh()
            }
            let result = reader.read()
            let warnings = refreshWarnings(reply, ids: reader.providerIDs, fetchedAt: result.fetchedAt)
            for warning in warnings { warn(warning) }
            FileHandle.standardOutput.write(result.data)
            FileHandle.standardOutput.write(Data("\n".utf8))
            if !result.hasSnapshots {
                fail("nothing fetched yet; open OpenUsage and add, enable, or refresh an account", code: 4)
            }
            if !warnings.isEmpty { exit(5) }
        } catch CLIError.usage(let message) {
            fail("\(message)\nRun 'openusage --help' for usage.", code: 2)
        } catch UsageReaderError.unknownProvider(let providerID) {
            fail("Unknown provider: \(providerID)", code: 2)
        } catch {
            fail(error.localizedDescription, code: 4)
        }
    }

    static func refreshWarnings(
        _ reply: CLIRefreshWaiter.Reply?, ids: [String], fetchedAt: [String: Date]
    ) -> [String] {
        guard !ids.isEmpty else { return [] }
        switch reply {
        case nil: return []
        case .unavailable: return ["OpenUsage did not respond; make sure the app is running"]
        case .timedOut: return ["timed out waiting for OpenUsage to refresh"]
        case .done(let statuses):
            return ids.compactMap { id in
                switch statuses[id] {
                case .cacheHit, .refreshed:
                    return fetchedAt[id] == nil ? "\(id): no recent reading in the cache" : nil
                case .rateLimited: return "\(id): waiting for the provider's rate limit to reset"
                case .backedOff: return "\(id): waiting to retry after a failed refresh"
                case .failed, nil: return "\(id): could not refresh; check the account in OpenUsage"
                }
            }
        }
    }

    private static func warn(_ message: String) {
        FileHandle.standardError.write(Data("openusage: \(message)\n".utf8))
    }

    private static func fail(_ message: String, code: Int32) -> Never {
        warn(message)
        exit(code)
    }

    private static let help = """
    Usage: openusage [provider] [--refresh]

    Print cached usage as openusage.limits.v2 JSON. This command never signs in or launches the app.

    provider      An account id (codex@1a2b3c4d) or a provider kind (claude, codex) for every
                  enabled account of that kind. Omit it for every enabled account.

    Options:
      --refresh      Ask the running app to update missing readings and those at least 60 seconds old.
                     Wait for reads in progress. Provider retry waits still apply.
      --force        Accepted for compatibility; does nothing.
      -v, --version
      -h, --help

    Exit codes: 0 printed, 2 bad arguments or unknown provider, 4 nothing fetched yet,
                5 refresh unavailable or incomplete (last fetched usage still prints).
    """
}
