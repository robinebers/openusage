import SwiftUI

/// The popover-wide coordinate space reorder frames and drags are measured in. `DashboardView` names it.
enum ReorderSpace {
    static let name = "popoverReorderSpace"
}

/// The row being dragged. Its floating copy is drawn once the row's frame is known.
struct ReorderLift {
    let id: String
    let preview: AnyView
    let startLocation: CGPoint
    var sourceFrame: CGRect?
    var location: CGPoint
}

struct ReorderLiftPreview: View {
    let lift: ReorderLift

    var body: some View {
        if let sourceFrame = lift.sourceFrame {
            lift.preview
                .frame(width: sourceFrame.width)
                .scaleEffect(1.025)
                .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 8)
                .position(
                    x: lift.location.x - (lift.startLocation.x - sourceFrame.minX) + sourceFrame.width / 2,
                    y: lift.location.y - (lift.startLocation.y - sourceFrame.minY) + sourceFrame.height / 2
                )
                .animation(.none, value: lift.location)
                .allowsHitTesting(false)
        }
    }
}

struct ReorderFramePreferenceKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

/// Keeps continuously changing scroll geometry out of SwiftUI state. The preference updates on every
/// scroll frame; storing it in `@State` invalidates the whole widget list even though only drag gestures
/// need the latest values.
final class ReorderFrameStore {
    var frames: [String: CGRect] = [:]
}

extension View {
    func reorderFrame(id: String) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ReorderFramePreferenceKey.self,
                    value: [id: proxy.frame(in: .named(ReorderSpace.name))]
                )
            }
        )
    }
}

/// Drags the row `id` over its siblings. The row hides while `lift` carries its id.
@MainActor
func reorderDragGesture<Preview: View>(
    id: String,
    frameStore: ReorderFrameStore,
    lift: Binding<ReorderLift?>,
    preview: @escaping () -> Preview,
    orderedIDs: @escaping () -> [String],
    reorder: @escaping (_ target: String) -> Bool
) -> some Gesture {
    DragGesture(minimumDistance: 4, coordinateSpace: .named(ReorderSpace.name))
        .onChanged { value in
            if lift.wrappedValue?.id != id {
                lift.wrappedValue = ReorderLift(
                    id: id,
                    preview: AnyView(preview()),
                    startLocation: value.startLocation,
                    location: value.location
                )
            }
            if lift.wrappedValue?.sourceFrame == nil {
                lift.wrappedValue?.sourceFrame = frameStore.frames[id]
            }
            lift.wrappedValue?.location = value.location
            guard let target = reorderTarget(
                at: value.location,
                in: frameStore.frames,
                excluding: id,
                orderedIDs: orderedIDs()
            ) else { return }
            var moved = false
            withAnimation(Motion.spring) {
                moved = reorder(target)
            }
            if moved { Haptics.snap() }
        }
        .onEnded { _ in lift.wrappedValue = nil }
}

func reorderTarget(
    at location: CGPoint,
    in frames: [String: CGRect],
    excluding draggedID: String,
    orderedIDs: [String]
) -> String? {
    guard let from = orderedIDs.firstIndex(of: draggedID) else { return nil }
    let crossingThreshold = 0.20

    for id in orderedIDs where id != draggedID {
        guard let to = orderedIDs.firstIndex(of: id),
              let frame = frames[id]
        else { continue }

        guard frame.insetBy(dx: 0, dy: -2).contains(location) else { continue }

        if to > from {
            return location.y >= frame.minY + frame.height * crossingThreshold ? id : nil
        } else {
            return location.y <= frame.maxY - frame.height * crossingThreshold ? id : nil
        }
    }

    return nil
}
