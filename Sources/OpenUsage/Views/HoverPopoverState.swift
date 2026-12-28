import AppKit

@MainActor
@Observable
final class HoverPopoverState {
    private(set) var isPresented = false

    /// Every live coordinator, so the menu-bar panel's close path can dismiss any open hover popover —
    /// the dashboard view tree (and this `@State`) survives the panel's `orderOut`, so `.onDisappear`
    /// alone wouldn't fire and the popover could orphan or re-show on the next open.
    @ObservationIgnored private static let live = NSHashTable<HoverPopoverState>.weakObjects()

    static func dismissAll() {
        for state in live.allObjects { state.dismiss() }
        closed = nil
    }

    /// When a popover holding a claim last closed, and where Reset was pressed in it.
    @ObservationIgnored private static var closed: (at: ContinuousClock.Instant, resetPress: NSPoint?)?

    /// Whether a click on the panel at `point`, in screen coordinates, was meant for a popover holding a claim,
    /// so it must not reach the row under it. Either the popover is still open and the click dismisses it, or it
    /// closed by itself (spending the last reset removes its row): then a click this soon was aimed at it, and so
    /// was one where Reset was pressed.
    static func takesClick(at point: NSPoint) -> Bool {
        let open = live.allObjects.filter { $0.isPresented && $0.holdsClaim }
        open.forEach { $0.dismiss() }
        defer { closed = nil }
        guard open.isEmpty else { return true }
        guard let closed else { return false }
        return ContinuousClock.now - closed.at < .milliseconds(500)
            || closed.resetPress.map { hypot(point.x - $0.x, point.y - $0.y) < 4 } == true
    }

    private(set) var overInline = false
    private(set) var openedExplicitly = false
    @ObservationIgnored private var overDetail = false
    @ObservationIgnored private var pinned = false
    @ObservationIgnored private var resetPress: NSPoint?
    private var holdsClaim: Bool { pinned || resetPress != nil }
    @ObservationIgnored private var showTask: Task<Void, Never>?
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    private let revealDelay: Duration
    private let hideGrace: Duration

    init(revealDelay: Duration = .milliseconds(400), hideGrace: Duration = .milliseconds(180)) {
        self.revealDelay = revealDelay
        self.hideGrace = hideGrace
        Self.live.add(self)
    }

    func inlineHover(_ active: Bool) {
        if overInline != active { overInline = active }
        active ? scheduleShow() : scheduleHide()
    }

    func detailHover(_ inside: Bool) {
        overDetail = inside
        if inside { hideTask?.cancel(); hideTask = nil } else { scheduleHide() }
    }

    /// Holds the popover open from Use until the claim settles or is cancelled.
    func setPinned(_ active: Bool) {
        guard pinned != active else { return }
        pinned = active
        if active { hideTask?.cancel(); hideTask = nil } else { scheduleHide() }
    }

    func resetPressed(at point: NSPoint = NSEvent.mouseLocation) {
        resetPress = point
    }

    /// An explicit activation stays open until dismissed, even if the pointer is elsewhere.
    func openDetails() {
        hideTask?.cancel()
        openedExplicitly = true
        isPresented = true
    }

    func dismiss() {
        if holdsClaim { Self.closed = (.now, resetPress) }
        resetPress = nil
        showTask?.cancel(); showTask = nil
        hideTask?.cancel(); hideTask = nil
        overInline = false
        overDetail = false
        openedExplicitly = false
        pinned = false
        isPresented = false
    }

    private func scheduleShow() {
        hideTask?.cancel(); hideTask = nil
        guard !isPresented, showTask == nil else { return }
        let delay = revealDelay
        showTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            if overInline { isPresented = true }
            showTask = nil
        }
    }

    private func scheduleHide() {
        guard !pinned, !openedExplicitly else { return }
        showTask?.cancel(); showTask = nil
        hideTask?.cancel()
        let delay = hideGrace
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            hideTask = nil
            if !overInline, !overDetail, !pinned { dismiss() }
        }
    }
}
