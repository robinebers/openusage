import SwiftUI

/// The checkbox and the grip are separate targets. Dragging a reading never changes its selection.
struct MenuBarReadingRow<Grip: View>: View {
    let line: DashboardLine
    @Binding var selected: Bool
    @ViewBuilder var grip: () -> Grip

    var body: some View {
        HStack(spacing: DashboardGrid.columnGap) {
            Toggle(isOn: $selected) {
                Text(line.data.title)
                    .font(DashboardMetricRow.font)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: DashboardGrid.rowHeight)
                    .contentShape(Rectangle())
            }
            .toggleStyle(.checkbox)
            grip().accessibilityHidden(true)
        }
        .lineLimit(1)
        .contentShape(Rectangle())
    }
}

extension View {
    @ViewBuilder
    func reorderActions(_ id: String, among ids: [String], move: @escaping (String) -> Bool) -> some View {
        if ids.count > 1, let index = ids.firstIndex(of: id) {
            accessibilityElement(children: .combine)
                .accessibilityActions {
                    if index > 0 {
                        Button("Move Up") { _ = move(ids[index - 1]) }
                    }
                    if index + 1 < ids.count {
                        Button("Move Down") { _ = move(ids[index + 1]) }
                    }
                }
        } else {
            self
        }
    }
}
