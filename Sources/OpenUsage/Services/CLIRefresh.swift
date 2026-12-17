import Foundation

package enum CLIRefreshStatus: String, Codable, Sendable {
    case refreshed, cacheHit, backedOff, rateLimited, failed

    static let freshness: TimeInterval = 60
}

package enum CLIRefreshMessage: Codable, Equatable, Sendable {
    case request(UUID, providerID: String?)
    case accepted(UUID)
    case done(UUID, [String: CLIRefreshStatus])
}

@MainActor
package protocol CLIRefreshTransport: AnyObject {
    func observe(_ receive: @escaping @MainActor (CLIRefreshMessage) -> Void)
    func post(_ message: CLIRefreshMessage)
}

@MainActor
package final class CLIRefreshChannel: NSObject, CLIRefreshTransport {
    package static var completionTimeout: TimeInterval {
        let delays = RefreshSetting.offlineRetryDelays
        let attempts = TimeInterval(delays.count + 1)
        let deliveryMargin: TimeInterval = 10
        return attempts * WidgetDataStore.defaultProviderRefreshTimeout + delays.reduce(0, +) + deliveryMargin
    }

    private let name: Notification.Name
    private var receive: (@MainActor (CLIRefreshMessage) -> Void)?

    package init(bundleIdentifier: String) {
        name = Notification.Name("\(bundleIdentifier).cliRefresh")
    }

    package func observe(_ receive: @escaping @MainActor (CLIRefreshMessage) -> Void) {
        self.receive = receive
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(deliver), name: name, object: nil, suspensionBehavior: .deliverImmediately
        )
    }

    @objc private func deliver(_ notification: Notification) {
        guard let data = notification.userInfo?["message"] as? Data,
              let message = try? PropertyListDecoder().decode(CLIRefreshMessage.self, from: data) else { return }
        receive?(message)
    }

    package func post(_ message: CLIRefreshMessage) {
        do {
            let data = try PropertyListEncoder().encode(message)
            DistributedNotificationCenter.default().postNotificationName(
                name, object: nil, userInfo: ["message": data], deliverImmediately: true
            )
        } catch {
            AppLog.error(.refresh, "Could not encode CLI refresh notification")
        }
    }
}

extension CLIRefreshTransport {
    func listen(store: WidgetDataStore) {
        observe { [weak self] message in
            guard let self, case .request(let id, let providerID) = message else { return }
            self.post(.accepted(id))
            Task {
                do {
                    let statuses = try await store.refreshForCLI(providerID: providerID)
                    self.post(.done(id, statuses))
                } catch {
                    AppLog.warn(.refresh, "CLI refresh requested an unknown provider")
                    self.post(.done(id, [:]))
                }
            }
        }
    }
}
