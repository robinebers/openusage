import SwiftUI

struct AccountDetailView: View {
    @Environment(AppContainer.self) private var container
    @Environment(LayoutStore.self) private var layout
    @Environment(PopoverState.self) private var popover
    @Environment(WidgetDataStore.self) private var dataStore
    let providerID: String
    @Binding var reorderLift: ReorderLift?
    let frameStore: ReorderFrameStore

    @State private var removalError: String?
    @State private var keyAccountID: String?
    @State private var checkedAccountID: String?

    var body: some View {
        if let provider = layout.provider(id: providerID) {
            VStack(alignment: .leading, spacing: PanelMetrics.sectionSpacing) {
                if let host = provider.hubHost {
                    metricsCard
                    enabledRow
                    infoRow(icon: CLIProxyHub.markID, String(localized: "Managed by \(host)"))
                } else {
                    let problem = dataStore.problem(for: providerID)
                    if provider.isEnabled, let problem {
                        ProblemCard(message: problem)
                    }
                    let account = container.accounts.account(cardID: providerID)
                    if provider.isEnabled, account?.authMethod == .oauth,
                       account?.kind != .vercel || (checkedAccountID == providerID && keyAccountID != providerID),
                       problem != nil || keyAccountID == providerID {
                        signInAgainRow
                    }
                    metricsCard
                    enabledRow
                    if let domain = provider.domain {
                        infoRow(icon: provider.icon, String(localized: "Signed in at \(domain)"))
                    }
                    VStack(spacing: 0) {
                        if let account, let field = replacedField(account) {
                            ReplaceValueRow(field: field) { try await container.replaceKey($0, for: providerID) }
                        }
                        RemovalRow(
                            title: "Remove Account…",
                            question: String(localized: "Remove \(provider.fullName)?"),
                            confirmation: "Remove Account",
                            message: "Its sign-in is deleted from this Mac. You can add the account again at any time.",
                            remove: removeAccount
                        )
                    }
                    .cardSurface()
                    if let removalError {
                        ErrorText(removalError)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: providerID) {
                let usesKey = await container.signsInWithKey(providerID)
                guard !Task.isCancelled else { return }
                keyAccountID = usesKey ? providerID : nil
                checkedAccountID = providerID
            }
        } else {
            EmptyView()
        }
    }

    private var enabledRow: some View {
        HStack(spacing: 10) {
            Text("Enabled")
            Spacer(minLength: 8)
            Toggle("Enabled", isOn: Binding(
                get: { layout.provider(id: providerID)?.isEnabled ?? true },
                set: { enabled in
                    guard let account = container.accounts.account(cardID: providerID) else { return }
                    container.accounts.setEnabled(enabled, for: account.id)
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, PanelMetrics.controlRowPadding)
        .cardSurface()
    }

    @ViewBuilder
    private var metricsCard: some View {
        let metrics = layout.orderedSupportedMetrics(for: providerID)
        if !metrics.isEmpty {
            VStack(spacing: 0) {
                ForEach(metrics, id: \.id) { metric in
                    metricRow(metric)
                }
            }
            .cardSurface()
        }
    }

    private func metricRow(_ metric: WidgetDescriptor) -> some View {
        AccountMetricRow(
            title: metric.title,
            isShown: Binding(
                get: { layout.isMetricShown(metric.id) },
                set: { layout.setMetric(metric.id, shown: $0) }
            ),
            grip: { ReorderGrip().highPriorityGesture(metricDragGesture(for: metric)) }
        )
        .opacity(reorderLift?.id == metric.id ? 0 : 1)
        .reorderFrame(id: metric.id)
    }

    private func metricDragGesture(for metric: WidgetDescriptor) -> some Gesture {
        reorderDragGesture(
            id: metric.id,
            frameStore: frameStore,
            lift: $reorderLift,
            preview: {
                AccountMetricRow(
                    title: metric.title,
                    isShown: .constant(layout.isMetricShown(metric.id))
                ) { ReorderGrip() }
                    .liftedRowSurface()
            },
            orderedIDs: { layout.orderedSupportedMetrics(for: providerID).map(\.id) },
            reorder: { layout.reorderMetric(dragged: metric.id, target: $0, in: providerID) }
        )
    }

    private func replacedField(_ account: Account) -> String? {
        switch account.authMethod {
        case .apiKey: String(localized: "API Key")
        case .organizationToken: String(localized: "Token")
        case .oauth where keyAccountID == account.cardID: String(localized: "API Key")
        case .oauth: nil
        }
    }

    /// Where the account lives: a hub's login is added, signed in, and removed on the hub, so its page
    /// offers none of that here, and a Copilot enterprise account names the GHE.com domain it signs in at.
    private func infoRow(icon: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            ProviderIcon(id: icon, side: 16, inset: 0)
            Text(text)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, PanelMetrics.controlRowPadding)
        .cardSurface()
    }

    private var signInAgainRow: some View {
        Button {
            popover.signingInAgainProviderID = providerID
            popover.isAddingAccount = true
        } label: {
            Text("Sign In Again…")
                .foregroundStyle(.tint)
                .actionRowLabel()
        }
        .buttonStyle(.plain)
        .cardSurface()
    }

    private func removeAccount() {
        guard let account = container.accounts.account(cardID: providerID) else { return }
        do {
            try container.accounts.remove(account.id)
            popover.customizeProviderID = nil
        } catch {
            removalError = error.localizedDescription
        }
    }
}

extension View {
    /// A text row of an Accounts card that acts when clicked anywhere along it.
    func actionRowLabel() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, PanelMetrics.controlRowPadding)
            .contentShape(Rectangle())
    }
}

/// Removes an account or a hub from its page, once the user confirms.
struct RemovalRow: View {
    let title: LocalizedStringKey
    let question: String
    let confirmation: LocalizedStringKey
    let message: LocalizedStringKey
    let remove: () -> Void

    @State private var isConfirming = false

    var body: some View {
        Button(role: .destructive) {
            isConfirming = true
        } label: {
            Text(title)
                .foregroundStyle(Color(nsColor: .systemRed))
                .actionRowLabel()
        }
        .buttonStyle(.plain)
        .confirmationDialog(question, isPresented: $isConfirming, titleVisibility: .visible) {
            Button(confirmation, role: .destructive, action: remove)
        } message: {
            Text(message)
        }
    }
}

/// Why an account or a hub needs the user, at the top of its page.
struct ProblemCard: View {
    let message: String

    var body: some View {
        Label {
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.notice)
        }
        .font(.system(size: 13))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .cardSurface()
    }
}

struct AccountMetricRow<Grip: View>: View {
    let title: String
    @Binding var isShown: Bool
    @ViewBuilder var grip: Grip

    var body: some View {
        HStack(spacing: 10) {
            grip
            Text(title)
            Spacer(minLength: 8)
            Toggle(title, isOn: $isShown)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, PanelMetrics.controlRowPadding)
    }
}

/// Replaces a key, or changes a hub's address, in place: what's typed is kept only once `commit` accepts it.
struct ReplaceValueRow: View {
    let field: String
    /// The value to edit, shown as it is typed. Nil for a key, which is typed anew and never shown.
    var current: String?
    let commit: @MainActor (String) async throws -> Void
    @State private var isEditing = false
    @State private var value = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        if isEditing { editor } else { replaceButton }
    }

    private var replaceButton: some View {
        Button {
            value = current ?? ""
            isEditing = true
        } label: {
            Text(current == nil ? "Replace \(field)…" : "Change \(field)…")
                .foregroundStyle(.tint)
                .actionRowLabel()
        }
        .buttonStyle(.plain)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            input
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(save)
                .onExitCommand(perform: close)
                .onAppear { isFocused = true }
            if let errorMessage {
                ErrorText(errorMessage)
            }
            HStack {
                if isSaving {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
                Button("Cancel", action: close)
                Button("Save", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
        }
        .disabled(isSaving)
        .padding(12)
    }

    @ViewBuilder private var input: some View {
        if current == nil {
            SecureField(field, text: $value, prompt: Text("New \(field)"))
        } else {
            TextField(field, text: $value, prompt: Text("New \(field)"))
        }
    }

    private var canSave: Bool {
        !isSaving && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        errorMessage = nil
        Task {
            do {
                try await commit(value)
                close()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }

    private func close() {
        isEditing = false
        value = ""
        errorMessage = nil
    }
}
