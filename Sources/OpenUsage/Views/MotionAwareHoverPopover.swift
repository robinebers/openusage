import AppKit
import SwiftUI

extension View {
    /// Shows `hover`'s detail from this view once the pointer rests on it or `hover.openDetails()` asks, and
    /// keeps it open while the pointer is over either. The view keeps its own click, highlight and accessibility.
    func hoverDetail<Detail: View>(_ hover: HoverPopoverState, @ViewBuilder detail: @escaping () -> Detail) -> some View {
        onContinuousHover { hover.inlineHover($0.isActive) }
            .modifier(MotionAwareHoverPopoverModifier(hover: hover, detail: detail))
    }
}

extension HoverPhase {
    var isActive: Bool {
        if case .active = self { true } else { false }
    }
}

/// SwiftUI does not expose the backing `NSPopover.animates` flag, so reduced motion crosses the
/// AppKit boundary only for presentation. The normal path stays on SwiftUI's standard popover.
private struct MotionAwareHoverPopoverModifier<Detail: View>: ViewModifier {
    let hover: HoverPopoverState
    @ViewBuilder let detail: () -> Detail
    @Environment(\.reduceAnimations) private var reduceAnimations

    @ViewBuilder
    func body(content: Content) -> some View {
        // A click-outside dismiss removes the detail view without an `.ended` hover event, so a plain
        // assignment would strand the hover bookkeeping and block future hides.
        let isPresented = Binding(get: { hover.isPresented }, set: { if !$0 { hover.dismiss() } })
        let popoverContent = { detail().onContinuousHover { hover.detailHover($0.isActive) } }
        if reduceAnimations {
            content.background {
                ReducedMotionPopoverPresenter(isPresented: isPresented, popoverContent: popoverContent)
            }
        } else {
            content.popover(isPresented: isPresented, arrowEdge: .top, content: popoverContent)
        }
    }
}

private struct ReducedMotionPopoverPresenter<PopoverContent: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    @ViewBuilder let popoverContent: () -> PopoverContent

    func makeCoordinator() -> ReducedMotionPopoverController {
        ReducedMotionPopoverController(isPresented: $isPresented)
    }

    func makeNSView(context: Context) -> PopoverAnchorView {
        let view = PopoverAnchorView()
        view.onWindowChange = { [weak coordinator = context.coordinator, weak view] in
            guard let view else { return }
            coordinator?.synchronize(with: view)
        }
        return view
    }

    func updateNSView(_ nsView: PopoverAnchorView, context: Context) {
        context.coordinator.isPresented = $isPresented
        // AppKit hosts the detail, which starts from an empty environment: it still blurs names in Privacy Mode.
        let detail = popoverContent().environment(\.concealsAccountNames, context.environment.concealsAccountNames)
        context.coordinator.update(content: AnyView(detail), anchor: nsView)
    }

    static func dismantleNSView(_ nsView: PopoverAnchorView, coordinator: ReducedMotionPopoverController) {
        nsView.onWindowChange = nil
        coordinator.dismissWithoutUpdatingBinding()
    }

    @MainActor
    final class PopoverAnchorView: NSView {
        var onWindowChange: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?()
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }
}

@MainActor
final class ReducedMotionPopoverController: NSObject, NSPopoverDelegate {
    private static let live = NSHashTable<ReducedMotionPopoverController>.weakObjects()

    var isPresented: Binding<Bool>
    let popover: NSPopover

    private let host = NSHostingController(rootView: AnyView(EmptyView()))
    private var ignoreNextClose = false

    init(isPresented: Binding<Bool>) {
        self.isPresented = isPresented
        self.popover = NSPopover()
        super.init()
        popover.animates = false
        popover.behavior = .transient
        popover.contentViewController = host
        popover.delegate = self
        Self.live.add(self)
    }

    func update(content: AnyView, anchor: NSView) {
        host.rootView = AnyView(content.animationReduction(true))
        guard isPresented.wrappedValue else {
            synchronize(with: anchor)
            return
        }
        host.view.layoutSubtreeIfNeeded()
        let size = host.view.fittingSize
        if size.width > 0, size.height > 0 {
            popover.contentSize = size
        }
        synchronize(with: anchor)
    }

    /// The dashboard tree survives its panel being ordered out, so closing the panel must close the
    /// AppKit presentation synchronously instead of waiting for another SwiftUI representable update.
    static func dismissAll() {
        for controller in live.allObjects where controller.popover.isShown {
            controller.popover.performClose(nil)
        }
    }

    func synchronize(with anchor: NSView) {
        guard isPresented.wrappedValue else {
            if popover.isShown { popover.performClose(nil) }
            return
        }
        guard anchor.window != nil, !popover.isShown else { return }
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    func dismissWithoutUpdatingBinding() {
        guard popover.isShown else { return }
        ignoreNextClose = true
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        if ignoreNextClose {
            ignoreNextClose = false
            return
        }
        if isPresented.wrappedValue {
            isPresented.wrappedValue = false
        }
    }
}
