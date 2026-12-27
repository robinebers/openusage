import SwiftUI

/// A CLIProxyAPI hub's page in Accounts: why its last read failed, the accounts it mirrors, the logins
/// OpenUsage can't show yet, and the hub's own address, key, and removal. Each account opens its usual page.
struct HubDetailView: View {
    let hubID: UUID
    @Environment(AppContainer.self) private var container
    @Environment(LayoutStore.self) private var layout
    @Environment(PopoverState.self) private var popover
    @State private var removalError: String?

    var body: some View {
        if let hub = container.accounts.hubs.first(where: { $0.id == hubID }) {
            let status = container.hubs.status(of: hubID)
            let unsupported = if case .synced(let unsupported) = status { unsupported } else { 0 }
            let mirrored = Set(container.accounts.accounts(onHub: hubID).map(\.cardID))
            let providers = layout.orderedProviders().filter { mirrored.contains($0.id) }
            VStack(alignment: .leading, spacing: PanelMetrics.sectionSpacing) {
                if case .failed(let message) = status {
                    ProblemCard(message: message)
                }
                if !providers.isEmpty || unsupported > 0 {
                    VStack(alignment: .leading, spacing: 6) {
                        if !providers.isEmpty {
                            VStack(spacing: 0) {
                                ForEach(providers) { provider in
                                    AccountListRow(provider: provider, grip: { EmptyView() }) {
                                        popover.customizeProviderID = provider.id
                                    }
                                }
                            }
                            .cardSurface()
                        }
                        if unsupported > 0 {
                            Text("^[\(unsupported) login](inflect: true) OpenUsage doesn’t support yet")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                        }
                    }
                }
                VStack(spacing: 0) {
                    ReplaceValueRow(field: String(localized: "Address"), current: hub.url.absoluteString) {
                        try await container.hubs.changeAddress(to: $0, for: hubID)
                    }
                    ReplaceValueRow(field: String(localized: "Management Key")) { try await container.replaceHubKey($0, for: hubID) }
                    RemovalRow(
                        title: "Remove Hub…",
                        question: String(localized: "Remove the Hub at \(hub.host)?"),
                        confirmation: "Remove Hub and ^[\(mirrored.count) Account](inflect: true)",
                        message: "Its ^[\(mirrored.count) account](inflect: true) and its management key are deleted from this Mac. Nothing changes on the hub.",
                        remove: removeHub
                    )
                }
                .cardSurface()
                if let removalError {
                    ErrorText(removalError)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func removeHub() {
        do {
            try container.hubs.remove(hubID)
            popover.customizeHubID = nil
        } catch {
            removalError = error.localizedDescription
        }
    }
}
