import SwiftUI

struct UpdateBannerCard: View {
    @Environment(UpdaterController.self) private var updater
    let version: String

    var body: some View {
        DashboardBannerCard(
            symbol: "arrow.down.circle",
            title: Text("Update Available"),
            message: Text("OpenUsage \(version) is ready to download."),
            action: Button("Install Update") { updater.checkForUpdates() },
            dismiss: { withAnimation(Motion.spring) { updater.availableUpdateVersion = nil } }
        )
    }
}

struct DisplaySettingsBannerCard: View {
    @Environment(PopoverState.self) private var popover

    var body: some View {
        DashboardBannerCard(
            symbol: "info.circle",
            title: Text("More Display Options"),
            message: Text("Change how usage appears in the menu bar."),
            action: Button("Open Settings") {
                popover.settingsTab = .display
                popover.toggle(.settings)
            }
        )
    }
}

private struct DashboardBannerCard: View {
    let symbol: String
    let title: Text
    let message: Text
    let action: Button<Text>
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 4) {
                title
                    .font(.subheadline.weight(.semibold))
                message
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                action
                    .controlSize(.small)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
        }
        .padding(12)
        .cardSurface()
    }
}
