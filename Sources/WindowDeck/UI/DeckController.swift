import AppKit
import Observation
import SwiftUI

/// Owns the panel: hosts the SwiftUI content, sizes it to its entries, and keeps
/// it parked at the bottom edge of the active screen.
@MainActor
final class DeckController {

    private let store: AppStore
    private let panel: DeckPanel
    private let hosting: NSHostingView<DeckView>
    let hover = HoverController()
    private let allGroups = AllGroupsPanel()
    private let stackPanel = AppStackPanel()

    /// The tile the pointer is over, kept so a force click can act on it without
    /// any tile having to handle pressure events itself.
    ///
    /// Pressure events are delivered to whichever view took the `mouseDown`, so
    /// catching them per tile would mean an overlay that hit-tests — and an
    /// overlay that hit-tests swallows the click, the context menu and the drag.
    /// One monitor plus the hover the controller is already told about costs
    /// none of that.
    private var hoveredListTarget: (bundleID: String, name: String,
                                    windows: [WindowInfo], frame: CGRect)?
    private var pressureMonitor: Any?
    private var flagsMonitors: [Any] = []
    /// Re-runs the hover for whatever the pointer is on, so ⌘ pressed *after*
    /// arriving at a tile has the same effect as ⌘ held on the way in.
    private var showHoveredNow: (() -> Void)?
    private var showListHandlerForForceClick: ((String, String, [WindowInfo], CGRect) -> Void)?
    private var stackHoverHandlerForReplay: ((String, String, [WindowInfo], Bool, CGRect) -> Void)?
    /// Stage only counts as a force click on the way *up* through 2, or one press
    /// fires repeatedly as the reading wobbles at the threshold.
    private var lastPressureStage = 0

    private var isHiddenForFullscreen = false
    /// Hidden deliberately via the menu bar item, which fullscreen must not undo.
    private var isUserHidden = false
    private var edgeTimer: Timer?

    init(
        store: AppStore,
        onActivate: @escaping (WindowInfo) -> Void,
        onClose: @escaping (WindowInfo) -> Void,
        onNewGroup: @escaping () -> Void,
        onEditGroups: @escaping () -> Void,
        onActivateAll: @escaping ([WindowInfo]) -> Void,
        onRenameCluster: @escaping (WindowCluster) -> Void
    ) {
        self.store = store

        // Assigned after init so the handlers can reach `self`.
        var hoverHandler: (WindowInfo, Bool, CGRect) -> Void = { _, _, _ in }
        var showAllGroups: () -> Void = {}
        var stackHoverHandler: (String, String, [WindowInfo], Bool, CGRect) -> Void
            = { _, _, _, _, _ in }
        var showListHandler: (String, String, [WindowInfo], CGRect) -> Void
            = { _, _, _, _ in }
        self.hosting = NSHostingView(rootView: DeckView(
            store: store,
            onActivate: onActivate,
            onClose: onClose,
            onNewGroup: onNewGroup,
            onEditGroups: onEditGroups,
            onHover: { window, hovering, frame in hoverHandler(window, hovering, frame) },
            onActivateAll: onActivateAll,
            onRenameCluster: onRenameCluster,
            onShowAllGroups: { showAllGroups() },
            onStackHover: { bundleID, name, windows, hovering, frame in
                stackHoverHandler(bundleID, name, windows, hovering, frame)
            },
            onShowList: { bundleID, name, windows, frame in
                showListHandler(bundleID, name, windows, frame)
            }
        ))

        // Empty sizing options: by default NSHostingView installs constraints
        // from the SwiftUI intrinsic size and resizes the window itself, which
        // fights setContentSize. DeckLayout is the single authority on width.
        self.hosting.sizingOptions = []

        self.panel = DeckPanel(contentRect: NSRect(x: 0, y: 0, width: 400,
                                                   height: DeckMetrics(scale: store.deckScale).height))
        self.panel.contentView = hosting

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        // On a multi-display setup NSScreen.main follows the focused app, so
        // re-centring on app switch keeps the strip on the display in use.
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )

        showAllGroups = { [weak self] in self?.presentAllGroups() }

        allGroups.onSelect = { [weak self] window in
            guard let self else { return }
            self.onActivateWindow?(window)
        }
        allGroups.model.onClose = onClose
        allGroups.onExpand = { [weak self] groupID in
            self?.store.setCollapsed(false, for: groupID)
        }
        // The same escalation the strip has, on the same controller. A window is
        // a window wherever it is drawn, and running a second `HoverController`
        // for this panel would be two sets of timers that could disagree about
        // whether the pointer is already scanning — which is the state
        // `StripWarmth` exists to keep single.
        allGroups.onHover = { [weak self] window, hovering, anchor in
            self?.beginHover(window, anchor: anchor, entering: hovering)
        }
        // The panel is dismissed by a click elsewhere or by Escape, neither of
        // which delivers a hover exit to the icons inside it, so the preview has
        // to be told directly or it outlives the row it rose from.
        allGroups.onHide = { [weak self] in self?.hover.cancel() }

        // Clicking the thumbnail is the one hover action that really switches.
        // Owned here rather than by the caller because a commit from the
        // all-groups panel must also take that panel down: it belongs to this
        // app, so its own dismissal monitor — which only sees clicks delivered
        // to *other* applications — never fires for a click on the preview.
        hover.onCommit = { [weak self] window in
            guard let self else { return }
            if self.allGroups.isVisible { self.allGroups.hide() }
            self.onActivateWindow?(window)
        }

        hoverHandler = { [weak self] window, hovering, frame in
            guard let self else { return }
            self.hoveredListTarget = hovering
                ? (bundleID: "w\(window.id)", name: window.appName,
                   windows: [window], frame: frame)
                : nil
            self.showHoveredNow = hovering
                ? { [weak self] in
                    guard let self else { return }
                    self.beginHover(window, anchor: self.screenRect(fromHosting: frame),
                                    entering: true)
                  }
                : nil
            self.beginHover(window, anchor: self.screenRect(fromHosting: frame),
                            entering: hovering)
        }

        showListHandler = { [weak self] bundleID, name, windows, frame in
            guard let self else { return }
            // The preview and the list are mutually exclusive over the strip, and
            // a ⌘-click is an unambiguous request for the list — so the preview
            // goes without the handover dance the hover path needs.
            self.hover.cancel()
            // The front window of whatever is being listed, not the globally focused
            // one: a list of another application's windows must still say which of
            // them you would get, and a single-window list must still tick its row.
            // Same recency the tile's own click uses, so the two cannot disagree.
            self.stackPanel.currentWindowID = self.store.stackWindowsByRecency(windows).first?.id
            self.stackPanel.showNow(
                bundleID: bundleID,
                name: name,
                windows: windows,
                anchor: self.screenRect(fromHosting: frame),
                timings: self.store.hoverTimings,
                mode: self.store.previewMode
            )
        }

        stackHoverHandler = { [weak self] bundleID, name, windows, hovering, frame in
            guard let self else { return }
            self.hoveredListTarget = hovering
                ? (bundleID: bundleID, name: name, windows: windows, frame: frame)
                : nil
            self.showHoveredNow = hovering
                ? { [weak self] in
                    guard let self else { return }
                    self.stackHoverHandlerForReplay?(bundleID, name, windows, true, frame)
                  }
                : nil
            // The two panels are mutually exclusive: a stack tile has no single
            // window to preview, and leaving one up while the other opens would
            // stack two floating panels over the strip.
            //
            // The stack is asked *first*, and the order is the whole fix for a
            // stacked app stalling in the middle of a sweep. What makes the
            // strip warm is a panel being on screen, and taking the preview down
            // before the stack looks leaves only the lingering window — which is
            // zero for anyone who set it that way, so the stack went back to the
            // full delay while a thumbnail was still visibly up. Nothing left
            // the bar; this is a handover, not a departure. Both run in one
            // turn, so the preview never draws a frame alongside the list.
            // The front window of whatever is being listed, not the globally focused
            // one: a list of another application's windows must still say which of
            // them you would get, and a single-window list must still tick its row.
            // Same recency the tile's own click uses, so the two cannot disagree.
            self.stackPanel.currentWindowID = self.store.stackWindowsByRecency(windows).first?.id
            self.stackPanel.mode = self.store.previewMode
            self.stackPanel.hover(
                bundleID: bundleID,
                name: name,
                windows: windows,
                anchor: self.screenRect(fromHosting: frame),
                entering: hovering,
                timings: self.store.hoverTimings
            )
            if hovering { self.hover.cancel() }
        }

        // Assigned *after* every handler above, not beside the first of them.
        // These capture the closures by value, so taking a copy before the one
        // it names has been assigned captures the empty placeholder — which is
        // exactly what happened: ⌘ on a resting pointer worked for a single
        // window, whose replay calls `beginHover` directly, and did nothing at
        // all for a stack or a cluster, whose replay went through this copy.
        showListHandlerForForceClick = showListHandler
        stackHoverHandlerForReplay = stackHoverHandler
        startForceClickMonitor()
        startModifierMonitor()

        stackPanel.onSelect = { [weak self] window in
            self?.onActivateWindow?(window)
        }
    }

    /// ⌘ pressed while the pointer is already resting on a tile shows its titles
    /// at once, exactly as arriving with ⌘ already held does.
    ///
    /// The modifier is read when a hover *begins*, so without this the gesture
    /// only worked one way round — settle on an icon, then press ⌘, and nothing
    /// re-evaluated. Replaying the hover is what makes the two orders the same
    /// thing rather than two code paths that have to agree.
    ///
    /// Global *and* local, for the reason the switcher's monitors are: the strip
    /// is a non-activating panel, so this application is usually not the one
    /// receiving key events, and a local monitor alone would never see the press.
    private func startModifierMonitor() {
        let handler: (NSEvent) -> Void = { [weak self] event in
            guard let self, event.modifierFlags.contains(.command) else { return }
            self.showHoveredNow?()
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged], handler: handler) {
            flagsMonitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { event in
            handler(event)
            return event
        } {
            flagsMonitors.append(m)
        }
    }

    /// A force click on a tile opens its list, exactly as ⌘-click does.
    ///
    /// Local, not global: a global monitor cannot consume events and this one
    /// does not need to — the suppression below is what stops the ordinary click
    /// going through, since a force click *begins* as one and the raise would
    /// otherwise happen before the list appeared.
    ///
    /// Whether pressure events reach a `.nonactivatingPanel` at all is the one
    /// thing here that could not be settled by reading, so the trace line stays:
    /// it separates "this trackpad or this panel never sees stage 2" from "it
    /// does and the wiring is wrong", which are indistinguishable from a tile
    /// that simply does nothing.
    private func startForceClickMonitor() {
        pressureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.pressure]) { [weak self] event in
            guard let self else { return event }
            let stage = event.stage
            defer { self.lastPressureStage = stage }
            guard stage >= 2, self.lastPressureStage < 2 else { return event }

            Trace.debug(.ui, "force click stage=\(stage) target="
                + (self.hoveredListTarget?.bundleID ?? "none"))
            guard let target = self.hoveredListTarget else { return event }

            // Consumed by the tile's own action, which runs on mouse-up — after
            // this. Without it the window is raised and *then* the list opens,
            // which is the same conflict that ruled out double-click.
            ForceClick.suppressNextActivation = true
            self.showListHandlerForForceClick?(target.bundleID, target.name,
                                               target.windows, target.frame)
            return event
        }
    }

    /// One entry point for the hover escalation, whether the pointer is on a
    /// strip tile or on an icon in the all-groups panel. `anchor` is already in
    /// screen coordinates; each caller converts from its own panel.
    private func beginHover(_ window: WindowInfo, anchor: CGRect, entering: Bool) {
        // Pulled fresh each time so Settings changes take effect immediately.
        hover.timings = store.hoverTimings
        hover.mode = store.previewMode
        hover.entryHover(window, anchor: anchor, entering: entering)
    }

    /// SwiftUI reports frames top-left-origin within the hosting view; screen
    /// coordinates are bottom-left-origin.
    private func screenRect(fromHosting rect: CGRect) -> CGRect {
        let frame = panel.frame
        return CGRect(
            x: frame.minX + rect.minX,
            y: frame.minY + (frame.height - rect.maxY),
            width: rect.width,
            height: rect.height
        )
    }

    func show() {
        layout()
        trackLayoutInputs()
        isUserHidden = false
        panel.orderFrontRegardless()
    }

    /// Called whenever fullscreen state changes. The strip gets out of the way
    /// of a genuinely fullscreen window, but stays reachable by pushing the
    /// cursor to the very bottom of the screen — the way the Dock behaves.
    func setFullscreen(_ fullscreen: Bool, enabled: Bool) {
        let shouldHide = fullscreen && enabled
        guard shouldHide != isHiddenForFullscreen else { return }
        isHiddenForFullscreen = shouldHide

        if shouldHide {
            panel.orderOut(nil)
            startEdgeWatch()
        } else {
            stopEdgeWatch()
            if !isUserHidden { panel.orderFrontRegardless() }
        }
    }

    /// Polls the cursor only while hidden for fullscreen. A global event monitor
    /// would run all the time for a case that is usually not active; this costs
    /// nothing in the normal state because the timer doesn't exist.
    private func startEdgeWatch() {
        stopEdgeWatch()
        edgeTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkEdge() }
        }
    }

    private func stopEdgeWatch() {
        edgeTimer?.invalidate()
        edgeTimer = nil
    }

    private func checkEdge() {
        guard let screen = NSScreen.main else { return }
        let mouse = NSEvent.mouseLocation
        let atBottom = mouse.y <= screen.frame.minY + 2

        if atBottom, !panel.isVisible {
            layout()
            panel.orderFrontRegardless()
        } else if panel.isVisible, !panel.frame.insetBy(dx: -8, dy: -8).contains(mouse) {
            panel.orderOut(nil)
        }
    }

    func toggle() {
        if panel.isVisible {
            isUserHidden = true
            panel.orderOut(nil)
        } else {
            show()
        }
    }

    /// Height of the band the strip occupies, for the zoom clamp to reserve.
    ///
    /// Exactly the strip plus the gap beneath it — one `edgeInset`, not two — so
    /// a zoomed window's bottom lands flush on top of the strip rather than
    /// leaving a visible band of desktop above it.
    var reservedBandHeight: CGFloat {
        let metrics = self.metrics
        return metrics.height + metrics.edgeInset
    }

    /// The strip's sizes at the user's chosen scale.
    ///
    /// Built on demand from the store rather than cached, so it cannot fall out
    /// of step with the copy `DeckView` draws with — the panel measuring one
    /// scale while its contents render another is exactly how the last icons get
    /// clipped.
    private var metrics: DeckMetrics { DeckMetrics(scale: store.deckScale) }

    var isVisible: Bool { panel.isVisible }

    /// Raising a window from the all-groups panel goes through the same path a
    /// click on the strip does.
    var onActivateWindow: ((WindowInfo) -> Void)?

    /// Builds the panel's rows fresh each time: which groups are folded, and what
    /// each holds, both change constantly.
    private func presentAllGroups() {
        guard !allGroups.isVisible else { return allGroups.hide() }
        // The model builds its own rows now, so an edit made inside the panel is
        // reflected without waiting for the next strip layout.
        allGroups.model.store = store
        allGroups.model.reload()
        allGroups.show(anchor: panel.frame)
    }

    /// The strip is exactly as wide as its contents need, capped at the display.
    /// `DeckLayout` decides the per-entry widths so nothing ever has to scroll.
    func layout() {
        guard let screen = NSScreen.main else { return }

        // Measured on the flattened section list, exactly as `DeckView` does:
        // the whole row is sized in one pass, capsule padding included, or the
        // panel and its contents disagree about how wide the strip is.
        let metrics = self.metrics
        let sections = store.sections
        let width: CGFloat = store.isTrusted
            ? DeckLayout.compute(
                items: sections.flatMap(\.items),
                pinnedCount: 0,
                titlesEnabled: store.showTitles,
                maxWidth: DeckMetrics.maxWidth(screen: screen),
                pillCount: sections.filter(\.isPill).count,
                collapsedCount: store.collapsedGroups.count,
                collapsedWindows: store.collapsedGroups.reduce(0) { $0 + $1.count },
                sectionCount: sections.count,
                dividerCount: sections.filter(\.dividerBefore).count,
                metrics: metrics
              ).totalWidth
            : 420

        // Never animated. The resize used to follow a group change, which is the
        // one event that no longer exists; `layout()` otherwise runs on every
        // window open and close, and animating a 1240pt panel re-lays out every
        // tile in the hosting view on each frame.
        panel.setContentSize(NSSize(width: width, height: metrics.height))
        reposition()
    }

    /// SwiftUI redraws itself when the store changes, but the panel is AppKit —
    /// it has to be told to resize. Re-arms after every change.
    private func trackLayoutInputs() {
        withObservationTracking {
            // The whole array, not just its count: which app each window belongs
            // to decides whether it gets a title, which changes the width.
            _ = store.sections
            _ = store.collapsedGroups.count
            _ = store.isTrusted
            _ = store.showTitles
            // The size setting changes every width and the strip's own height,
            // so the panel has to be resized as well as redrawn.
            _ = store.deckScale
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.layout()
                self.trackLayoutInputs()
            }
        }
    }

    private func reposition() {
        // Full frame, not visibleFrame: the real Dock is hidden by the user, and
        // anchoring to visibleFrame would make the strip jump if it reappears.
        guard let screen = NSScreen.main else { return }
        let screenFrame = screen.frame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.minY + metrics.edgeInset
        ))
    }

    @objc private func screenParametersChanged() {
        layout()
    }
}
