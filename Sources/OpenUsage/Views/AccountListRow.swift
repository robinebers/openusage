import SwiftUI

struct AccountListRow<Grip: View>: View {
    let provider: Provider
    @ViewBuilder var grip: Grip
    var onOpen: () -> Void = {}

    var body: some View {
        AccountsPageRow(icon: provider.icon, openLabel: "Open \(provider.fullName)", onOpen: onOpen) {
            grip
        } title: {
            Text(provider.displayName)
                .foregroundStyle(provider.isEnabled ? .primary : .secondary)
                .layoutPriority(1)
            if let accountLabel = provider.labelBesideName {
                Text(accountLabel)
                    .foregroundStyle(.secondary)
                    .concealingAccountName(of: provider)
            }
            if !provider.isEnabled {
                Text("Disabled")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Theme.controlFill, in: Capsule())
            }
        }
    }
}

/// A row in Accounts that opens a page: an optional grip, a mark, the title, and a chevron.
struct AccountsPageRow<Grip: View, Title: View>: View {
    let icon: String
    let openLabel: LocalizedStringKey
    let onOpen: () -> Void
    @ViewBuilder var grip: Grip
    @ViewBuilder var title: Title

    var body: some View {
        HStack(spacing: 10) {
            grip

            HStack(spacing: 8) {
                ProviderIcon(id: icon, side: 18)
                title
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { onOpen() }

            Button(action: onOpen) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(openLabel)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, PanelMetrics.controlRowPadding)
    }
}

struct ReorderGrip: View {
    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.tertiary)
            .frame(width: 16, height: 22)
            .contentShape(Rectangle())
    }
}
