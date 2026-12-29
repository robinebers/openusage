import AppKit
import KeyboardShortcuts
import SwiftUI

/// The dashboard's host window: a borderless, **non-activating** panel that can still become key.
///
/// This is the fix for `NSPopover`'s fundamental limitation in a menu-bar accessory app. A popover's
/// window is only key while the whole app is active, and activating an `LSUIElement` app is
/// asynchronous — on macOS 26+ it lands several runloop ticks later or is denied — so the popover is
/// on-screen but not key, the keystroke goes to the focused status-item button instead (Enter
/// re-toggles it shut; Esc is lost), and you need a second click/keypress. A `.nonactivatingPanel`
/// whose `canBecomeKey` is `true` becomes key the instant it's ordered front, *without* activating the
/// app, so keyboard input (Esc/Return navigation, the Settings shortcut recorder) works on the first
/// try. (The pattern keyboard-first menu-bar apps use; cross-checked via GitHits.)
class MenuBarPanel: NSPanel {
    static let cornerRadius: CGFloat = 20

    /// A clear, borderless panel whose frame view is clipped to the rounded shape. The clip lives on
    /// the frame view, not the content view: AppKit inserts a sheet's dimming view as the content
    /// view's sibling, so only the frame view's mask keeps it inside the rounded corners.
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        guard let frameView = contentView?.superview else { return }
        frameView.wantsLayer = true
        frameView.layer?.cornerRadius = Self.cornerRadius
        frameView.layer?.cornerCurve = .continuous
        frameView.layer?.masksToBounds = true
    }

    var onDismiss: (() -> Void)?
    private var ignoresClick = false

    /// Hosts the dashboard one level below the content view. Under the SwiftUI App lifecycle a hosting
    /// view that is its window's content view resizes the window to its root size on every layout,
    /// whatever its `sizingOptions` (`animatesWindowRootSize`), which fought `PanelHeightController` for
    /// the frame until AppKit threw "more Update Constraints in Window passes than there are views".
    func host(_ view: NSHostingView<some View>) {
        guard let contentView else { return }
        view.sizingOptions = []
        view.layerContentsRedrawPolicy = .duringViewResize
        view.frame = contentView.bounds
        view.autoresizingMask = [.width, .height]
        contentView.addSubview(view)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        let configuredLevel = level
        super.makeKeyAndOrderFront(sender)
        // AppKit can reset the panel to the normal window level on macOS 27 (#1773).
        level = configuredLevel
    }

    /// A click on the panel while it isn't key (the app deactivated, or a menu or popover took key)
    /// makes it key first. Otherwise AppKit spends the click on making the panel key and the view under
    /// the pointer never sees it, so a double-click on a name reads as one click and opens no rename.
    /// A click that belongs to a reset popover stops here, along with the rest of its double-click.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !(ignoresClick && event.clickCount > 1) {
            ignoresClick = HoverPopoverState.takesClick(at: convertPoint(toScreen: event.locationInWindow))
        }
        if ignoresClick, [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type) { return }
        if !isKeyWindow, attachedSheet == nil,
           [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
            makeKey()
        }
        super.sendEvent(event)
    }

    /// Settings stays mounted offscreen until the panel closes, where its shortcut recorder is disabled.
    /// A disabled recorder still accepts focus, and then records the next key press as the global
    /// shortcut, so the panel refuses to focus it.
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if let recorder = responder as? KeyboardShortcuts.RecorderCocoa, !recorder.isEnabled { return false }
        return super.makeFirstResponder(responder)
    }

    /// Drops keyboard focus inside the panel so a clicked plain-styled control (a metric row's
    /// Used/Left + reset toggles) doesn't keep the system focus ring lingering as a stray outline:
    /// AppKit leaves the control first responder until focus moves, which a click on empty space or a
    /// close otherwise never does. Skips a live text field, whose focus is the user's intent, but not the
    /// shortcut recorder: AppKit can focus it without a click, and then it records the next key press.
    func clearStrayFocus() {
        let recording = (firstResponder as? NSTextView)?.delegate is KeyboardShortcuts.RecorderCocoa
        guard recording || !(firstResponder is NSText) else { return }
        _ = makeFirstResponder(nil)
    }
}

/// Owns the menu-bar status item and the panel that shows the dashboard.
///
/// Deliberately not SwiftUI's `MenuBarExtra`: its `.window` panel never became a proper key window for
/// text input (the Settings shortcut recorder silently ignored key presses) and there is no public API
/// to present it programmatically. A plain `NSStatusItem` + a key-capable `NSPanel` gives a real key
/// window and a real show/hide pair the global shortcut can call directly.
@MainActor
final class StatusItemController: NSObject {
    private let container: AppContainer
    private let updater: UpdaterController
    private let statusItem: NSStatusItem
    private var stripGate = StripGate()
    private var priorityTick: Task<Void, Never>?
    private var placementTask: Task<Void, Never>?
    private let panel: MenuBarPanel
    private let heightController: PanelHeightController
    private lazy var outsideClickMonitor = PanelOutsideClickMonitor(
        panel: panel,
        statusItem: statusItem,
        isMorphing: { [weak self] in self?.heightController.isMorphing ?? false },
        onInsidePanelClick: { [weak self] in self?.panel.clearStrayFocus() },
        onDismiss: { [weak self] in self?.hidePanel() }
    )
    private let host: NSHostingView<AnyView>

    init(container: AppContainer, updater: UpdaterController) {
        self.container = container
        self.updater = updater
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem

        let host = NSHostingView(
            rootView: AnyView(
                DashboardView()
                    .reduceAnimationsWhenRequested()
                    .openUsageEnvironment(container, updater: updater)
            )
        )
        self.host = host

        let panel = MenuBarPanel(contentRect: NSRect(
            x: 0,
            y: 0,
            width: PanelMetrics.width,
            height: PanelHeightController.defaultHeight
        ))
        self.panel = panel
        self.heightController = PanelHeightController(
            panel: panel,
            currentPage: { PanelPage(container.popover.screen, tab: container.popover.dashboardTab) }
        )

        super.init()

        configurePanel()
        configureStatusItem()
        updateImage()

        KeyboardShortcuts.onKeyUp(for: .togglePopover) { [weak self] in
            AppLog.info(.statusItem, "Global shortcut fired; toggling popover")
            self?.togglePopover()
        }

        panel.onDismiss = { [weak self] in
            self?.hidePanel()
        }
        AppNotifications.shared.registerAsDelegate { [weak self] in
            guard let self else { return }
            container.popover.showDashboard(on: .allUsage)
            if panel.isVisible {
                panel.makeKeyAndOrderFront(nil)
                statusItem.button?.highlight(true)
            } else {
                showPanel(dashboardTab: .allUsage)
            }
        }

        heightController.installBridge()

        AppLog.info(.statusItem, "Status item ready (button: \(self.statusItem.button != nil), shortcut: \(KeyboardShortcuts.getShortcut(for: .togglePopover)?.description ?? "none"))")
    }

    private func configurePanel() {
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        panel.host(host)
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(statusButtonClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        let center = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
            center.addObserver(self, selector: #selector(schedulePlacement(_:)), name: name, object: button.window)
        }
        center.addObserver(self, selector: #selector(schedulePlacement(_:)),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
        stripGate.place(availableStripWidth, on: button)
    }

    // AppKit resizes the button and moves it in separate steps. Measuring between them can
    // make the strip alternate between two widths. Only accept a settled position.
    @objc private func schedulePlacement(_ notification: Notification) {
        placementTask?.cancel()
        placementTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard let self, let button = statusItem.button else { return }
            stripGate.place(availableStripWidth, on: button)
        }
    }

    private var availableStripWidth: CGFloat? {
        let window = statusItem.button?.window
        let screen = window?.screen
        return MenuBarStripLayout.availableWidth(
            window: window?.frame, screen: screen?.frame, rightOfNotch: screen?.auxiliaryTopRightArea
        )
    }

    /// Shows a strip only when its content changed: setting even an identical image costs a full
    /// status-item redraw through WindowServer on macOS 26+.
    @MainActor
    struct StripGate {
        private typealias Column = MenuBarStripLayout.Column

        private var shown: MenuBarContent?
        private var columns: [Column] = []
        private var fallbackWidth: CGFloat?
        private var rejected: (budget: CGFloat, ceiling: CGFloat, columns: [Column])?
        private var retryOnPlacement = false
        private(set) var measuredWidth: CGFloat = 0

        private var fittedWidth: CGFloat {
            let dot = shown?.updateAvailable == true ? MenuBarStripLayout.markSize : 0
            return columns.reduce(dot) { $0 + $1.totalWidth }
        }

        mutating func place(_ width: CGFloat?, on button: NSButton) {
            let previous = measuredWidth
            if let width {
                measuredWidth = width
                if retryOnPlacement {
                    rejected = nil
                    retryOnPlacement = false
                }
            }
            guard var content = shown, let budget = width ?? fallbackWidth else { return }
            if fallbackWidth != nil, width == nil || budget < fittedWidth {
                if width != nil || rejected == nil {
                    rejected = (previous, budget, columns)
                } else {
                    rejected?.ceiling = budget
                }
            }
            fallbackWidth = nil
            content.availableWidth = budget
            show(content, on: button)
        }

        mutating func show(_ content: MenuBarContent, on button: NSButton) {
            let labelChanged = shown?.items != content.items || shown?.updateAvailable != content.updateAvailable
            show(content) { content in
                button.image = MenuBarStripRenderer.image(for: content) ?? MenuBarStripRenderer.appIcon.copy() as? NSImage
            }
            if labelChanged {
                let label = content.isEmpty && !content.updateAvailable ? nil : content.accessibilityText
                button.image?.accessibilityDescription = label
                button.setAccessibilityLabel(label)
            }
        }

        private func holdsLastFit(for content: MenuBarContent) -> Bool {
            guard let rejected, let shown, content.availableWidth <= rejected.budget,
                  content.updateAvailable == shown.updateAvailable else { return false }
            if content.items == shown.items { return true }
            var retry = content
            retry.availableWidth = rejected.budget
            return rejected.columns.elementsEqual(MenuBarStripLayout.columns(for: retry)) { $0.hasSameAppearance(as: $1) }
        }

        mutating func show(_ content: MenuBarContent, using show: (MenuBarContent) -> Void) {
            var content = content
            let isRefresh = rejected == nil && shown?.availableWidth == content.availableWidth
            if let rejected, holdsLastFit(for: content) {
                content.availableWidth = min(content.availableWidth, rejected.ceiling)
            } else {
                rejected = nil
            }
            guard content != shown else { return }
            let next = MenuBarStripLayout.columns(for: content)
            let sameColumns = columns.elementsEqual(next) { $0.hasSameAppearance(as: $1) }
            let changed = shown?.updateAvailable != content.updateAvailable || !sameColumns
            let lastFit = fallbackWidth ?? fittedWidth
            let hadImage = shown != nil
            shown = content
            columns = next
            guard changed else { return }
            let grew = hadImage && fittedWidth > lastFit
            if fallbackWidth == nil, rejected == nil {
                retryOnPlacement = isRefresh && grew
            }
            fallbackWidth = grew ? lastFit : nil
            show(content)
        }
    }

    private func updateImage() {
        withObservationTracking {
            showStrip()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                // Coalesce a refresh burst without delaying privacy mode.
                if self?.container.hideFromScreenShare.isConcealing == false {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                self?.updateImage()
            }
        }
        priorityTick?.cancel()
        guard container.layout.menuBarPriorityOnly, !container.hideFromScreenShare.isConcealing else { return }
        // A reset can enter the 24-hour window between reads. Match Priority's cadence
        // without registering another observation on every tick.
        priorityTick = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30), tolerance: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.showStrip()
            }
        }
    }

    private func showStrip() {
        let items = container.hideFromScreenShare.isConcealing ? [] : container.dataStore.menuBarItems(using: container.layout)
        let content = MenuBarContent(items: items, updateAvailable: updater.availableUpdateVersion != nil,
                                     availableWidth: stripGate.measuredWidth)
        if let button = statusItem.button { stripGate.show(content, on: button) }
    }

    @objc private func statusButtonClicked() {
        let event = NSApp.currentEvent
        let isContextClick = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
        if isContextClick {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    /// Right-click / control-click on the status item: a native menu mirroring the Settings and Quit
    /// items in the popover footer's Options menu (same titles, symbols, and ⌘ shortcuts). Assigning
    /// `statusItem.menu` for the span of one `performClick` shows the menu anchored under the item and
    /// highlights the button, then clearing it restores the left-click toggle behavior.
    private func showContextMenu() {
        if panel.isVisible { hidePanel() }

        let menu = NSMenu()
        let settings = menu.addItem(withTitle: String(localized: "Settings"), action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: String(localized: "Quit OpenUsage"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openSettings() {
        container.popover.screen = .settings
        if !panel.isVisible {
            showPanel()
        }
    }

    func togglePopover() {
        if panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    private func panelAnchor(for buttonRect: NSRect) -> NSRect {
        guard PanelGeometry.isHidden(buttonRect, screens: NSScreen.screens.map(\.frame)) else { return buttonRect }
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main else {
            return buttonRect
        }
        AppLog.info(.statusItem, "Status item is hidden at \(NSStringFromRect(buttonRect)); opening the panel above the pointer")
        return PanelGeometry.fallbackAnchor(pointer: pointer, screen: screen.frame, visibleFrame: screen.visibleFrame)
    }

    private func showPanel(dashboardTab: DashboardTab = .preferred()) {
        guard let button = statusItem.button, let buttonWindow = button.window else {
            AppLog.error(.statusItem, "Cannot show panel: status item has no button")
            return
        }
        let buttonRectOnScreen = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        heightController.prepareForOpening(below: panelAnchor(for: buttonRectOnScreen), page: PanelPage(container.popover.screen, tab: dashboardTab))
        container.popover.show(dashboardTab: dashboardTab)

        host.layoutSubtreeIfNeeded()

        panel.makeKeyAndOrderFront(nil)
        panel.clearStrayFocus()
        button.highlight(true)
        outsideClickMonitor.start()
    }

    private func hidePanel() {
        HoverTooltips.dismissAll()
        HoverPopoverState.dismissAll()
        ReducedMotionPopoverController.dismissAll()
        panel.clearStrayFocus()
        heightController.saveBeforeClosing()
        container.popover.popoverShown = false
        panel.orderOut(nil)
        outsideClickMonitor.stop()
        statusItem.button?.highlight(false)
        heightController.finishClosing()
    }
}

extension View {
    /// Everything the popover's views read from the environment.
    func openUsageEnvironment(_ container: AppContainer, updater: UpdaterController) -> some View {
        environment(container)
            .environment(container.layout)
            .environment(container.dataStore)
            .environment(container.renaming)
            .environment(container.popover)
            .environment(updater)
    }
}
