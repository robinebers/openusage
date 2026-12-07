import SwiftUI

/// A connected CLIProxyAPI hub in Accounts, laid out like an account's row: its host, how many accounts
/// it mirrors, and a warning when its last read failed. It opens the hub's page.
struct CLIProxyHubRow: View {
    let hub: CLIProxyHub
    let onOpen: () -> Void
    @Environment(AppContainer.self) private var container

    var body: some View {
        AccountsPageRow(icon: CLIProxyHub.markID, openLabel: "Open the CLIProxyAPI Hub at \(hub.host)", onOpen: onOpen) {
            EmptyView()
        } title: {
            Text(hub.host)
                .foregroundStyle(.primary)
                .truncationMode(.middle)
                .layoutPriority(1)
            Text("^[\(container.accounts.accounts(onHub: hub.id).count) account](inflect: true)")
                .foregroundStyle(.secondary)
            if case .failed(let message) = container.hubs.status(of: hub.id) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.notice)
                    .accessibilityLabel(message)
            }
        }
    }
}
