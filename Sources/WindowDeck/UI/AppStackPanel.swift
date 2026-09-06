import AppKit
import SwiftUI

/// The windows behind a stacked app's icon, on a row above the strip.
///
/// Modelled on `AllGroupsPanel` — a mouse-driven list anchored to the strip —
/// and deliberately **not** on `SwitcherPanel`, which sets
/// `ignoresMouseEvents = true` because it is driven entirely from the keyboard.
/// This one exists to be clicked.
///
/// It is also separate from `HoverController` rather than a mode of it. That
/// panel escalates title → thumbnail → peek for *one* window, and every stage of
/// its state machine assumes a single `current` window; teaching it to show a
/// list would mean two behaviours sharing one set of timers, which is the shape
/// of the bugs its comments already record.
@MainActor
final class AppStackPanel {

    private let panel: NSPanel
    private let hosting: NSHostingView<AppStackContent>
    let model = AppStackModel()

    /// Raise this window and close.
    var onSelect: ((WindowInfo) -> Void)?

    private var dismissMonitors: [Any] = []
    private var showWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    /// The stack the pointer is on, recorded the moment it arrives.
    ///
    /// Deliberately *not* `model.bundleID`, which only becomes true once the
    /// panel is actually presented — a delay later. Leaving the tile before then
    /// left the exit path unable to recognise its own stack, so it returned
    /// without cancelling the pending show and the panel appeared with the
    /// pointer somewhere else entirely. `HoverController` avoids this by
    /// recording `current` on entry; this is that variable.
    private var current: String?
    /// True while the pointer is on the panel itself, so it survives the gap
    /// between leaving the tile and arriving on the list.
    private var isOverPanel = false
    /// Guards against one window being captured twice while the panel is up.
    private var pendingCaptures: Set<CGWindowID> = []
    /// The user's warm window, kept from the last hover. `hide()` is the place
    /// warmth is given up and it has no timings of its own.
    private var warmWindow: TimeInterval = HoverTimings.defaults.warmWindow

    /// Stage two, exactly as the window preview has it: resting on a row draws
    /// that window full size where it really sits.
    ///
    /// A stacked app's windows are the ones a thumbnail serves worst — several
    /// windows of one application, often with the same title — so the escalation
    /// this list was missing is the one it needs most. Its own overlay
    /// controller rather than `HoverController`'s: the two panels are never up
    /// together, and sharing one would mean either owning the other's teardown
    /// or leaving an image behind when the wrong one hides.
    private let peek = PeekOverlayController()
    private var peekWork: DispatchWorkItem?
    /// The capture in flight, so it can be abandoned the moment the pointer
    /// moves on. A full-size capture is the most expensive thing this app asks
    /// for, and a discarded result is not a cancelled one — sliding along the
    /// list fired one per row and let every one of them run to completion, which
    /// is the same mistake the hover thumbnail's settle delay exists to prevent.
    private var peekTask: Task<Void, Never>?
    /// The row the pointer is on, so a capture that lands late can tell whether
    /// it is still wanted.
    private var peekWindowID: CGWindowID?
    private var timings: HoverTimings = .defaults
    /// Whether the peek stage is enabled at all. Set from the store on every
    /// hover, like the timings, so Settings applies without a restart.
    var mode: PreviewMode = .thumbnailAndPeek

    /// Opened by a deliberate ⌘-click rather than by hovering.
    ///
    /// A list you asked for must not evaporate because the pointer drifted off
    /// the tile, so while this is set the hover-exit path leaves the panel
    /// alone and only a click elsewhere, Escape, or picking a row closes it.
    private var isPinnedOpen = false

    /// Same tile as the switcher's grid, deliberately. These are windows of one
    /// application, so the *content* is what tells them apart — Chrome titles are
    /// routinely identical — and the switcher already sizes a window preview
    /// legibly and captures on demand.
    static let tileWidth = SwitcherPanel.tileWidth
    static let tileHeight = SwitcherPanel.tileHeight
    static let tileSpacing: CGFloat = 6
    /// A list row is the single-window hover chip: same height, same corner.
    /// Taken from `HoverController` rather than restated, because the two are
    /// meant to be the same object seen once and seen several times.
    static let listRowHeight = HoverController.captionHeight
    static let listRowCornerRadius: CGFloat = 7
    static let listMinWidth: CGFloat = 180
    /// Past this the panel scrolls rather than growing. A stack of thirty
    /// windows would otherwise be taller than the screen, and a list anchored
    /// above the strip grows *upward* — so an unbounded one walks off the top.
    static let listMaxRows = 12
    /// Inset between a tile's frame and its contents, and one corner radius for
    /// a tile in either mode. Named rather than written twice because the
    /// title-only row is built from them instead of from numbers of its own.
    static let tilePadding: CGFloat = 7
    static let tileCornerRadius: CGFloat = 10
    /// What a tile spends on everything that is *not* the image: `tilePadding`
    /// top and bottom, the gap under the picture, and the title line. The
    /// switcher's own tile takes the same amount off its height, which is where
    /// this number has always lived — it is named here so both users of it can
    /// be seen to be the same thing.
    static let tileChromeHeight: CGFloat = 46
    static let thumbWidth = tileWidth - 22
    static let thumbHeight = tileHeight - tileChromeHeight
    /// "Title only" reserves nothing for an image, so the row *is* that chrome:
    /// the same tile with the picture taken out, same padding, same title line.
    ///
    /// Deriving it is the point. Inventing a height here drew a 158x78 box with
    /// an app icon floating in the middle of it — a shape no other panel in the
    /// app has — which is what "not the same style as everything else" was
    /// describing. It also lands within 2pt of the hover preview's own
    /// title-only chip (`HoverController.captionHeight` in this padding), which
    /// is the panel this one is modelled on.
    static let titleOnlyTileHeight = tileChromeHeight

    /// Height of the row of tiles — the only part of the plate that changes
    /// with the preview mode. Shared by the panel's sizing and by the tile
    /// itself, so the frame drawn can never be a different height from the
    /// frame measured.
    static func rowHeight(showsThumbnails: Bool) -> CGFloat {
        showsThumbnails ? tileHeight : titleOnlyTileHeight
    }
    private static let plateInset: CGFloat = 12
    /// One row, always. Past this the row scrolls sideways rather than wrapping:
    /// a second row moves every tile in the first one down as the panel grows,
    /// so the tile being reached for shifts while it is being reached for.
    private static let maxWidth: CGFloat = 980

    init() {
        hosting = NSHostingView(rootView: AppStackContent(model: model))
        hosting.sizingOptions = []

        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 160),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        // Same level as the hover preview, not `.popUpMenu`: at `.popUpMenu` this
        // ties with context menus, and ties resolve by whichever was ordered
        // front last — so a right-click menu would open behind it.
        panel.level = NSWindow.Level(rawValue: 5)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.contentView = hosting

        model.onSelect = { [weak self] window in
            self?.hide()
            self?.onSelect?(window)
        }
        model.onHoverPanel = { [weak self] hovering in
            guard let self else { return }
            isOverPanel = hovering
            if hovering { hideWork?.cancel() } else { scheduleHide() }
            // Leaving the plate altogether ends the peek, whatever the rows
            // reported. Sliding off the edge of the list can deliver the panel's
            // exit without the tile's.
            if !hovering { endPeek() }
        }
        model.onHoverWindow = { [weak self] window, hovering in
            self?.rowHover(window, entering: hovering)
        }
    }

    var isVisible: Bool { panel.isVisible }

    /// Whether a presentation is still scheduled. Only for the self-test, which
    /// cannot let the timer fire — `SelfTest.run` exits before the run loop turns
    /// — but can check that leaving the tile cancelled it.
    var hasPendingShowForTesting: Bool {
        guard let showWork else { return false }
        return !showWork.isCancelled
    }

    /// The plate's content height, for the self-test. The panel is private and
    /// its size is the only thing about the plate the preview mode changes, so
    /// this is the one place the sizing can be caught disagreeing with the tile.
    var contentHeightForTesting: CGFloat { panel.contentView?.frame.height ?? 0 }

    /// Whether a peek is still scheduled for a row, on the same terms and for
    /// the same reason as `hasPendingShowForTesting`.
    var hasPendingPeekForTesting: Bool {
        guard let peekWork else { return false }
        return !peekWork.isCancelled
    }

    /// Drives one row's hover from the self-test, which has no pointer.
    func rowHoverForTesting(_ window: WindowInfo, entering: Bool) {
        rowHover(window, entering: entering)
    }

    // MARK: - Hover

    /// - Parameter timings: the hover timings, read fresh so Settings changes
    ///   apply at once. The delay before appearing is the same one a thumbnail
    ///   uses, so passing the pointer along the strip doesn't flash a panel for
    ///   every stack crossed.
    func hover(bundleID: String, name: String, windows: [WindowInfo],
               anchor: CGRect, entering: Bool, timings: HoverTimings) {
        // A list opened by ⌘-click is not the pointer's to take away. Hovering
        // elsewhere on the strip leaves it exactly where it is; it goes when the
        // user says so, which is a click outside, Escape, or picking a row.
        if isPinnedOpen {
            // Except for the tile it belongs to: re-entering it must not
            // re-present and rebuild the list under the cursor either.
            return
        }
        guard entering else {
            // Sliding from one tile to the next, SwiftUI delivers the new tile's
            // enter *before* the old tile's exit — so a stale exit must not
            // cancel work just scheduled for somewhere else. `current` has
            // already moved on in that case and this returns, which is right.
            Trace.debug(.preview,
                        "stack exit \(bundleID) current=\(current ?? "-") visible=\(panel.isVisible)")
            guard current == bundleID else { return }
            current = nil

            // Always drop the pending show. This is the line whose absence made
            // the panel appear after the pointer had left: the guard above could
            // not match, so nothing ever cancelled it.
            showWork?.cancel()
            showWork = nil

            // Only a panel that is actually up gets the grace period, which
            // exists so the pointer can travel from the tile onto the list.
            // Nothing on screen has nothing to travel to.
            if panel.isVisible { scheduleHide() } else { hide() }
            return
        }

        self.timings = timings
        warmWindow = timings.warmWindow
        hideWork?.cancel()
        showWork?.cancel()

        // Already showing this stack — don't restart it, or moving the pointer
        // within the tile would rebuild the list under the cursor.
        if current == bundleID, panel.isVisible { return }
        current = bundleID

        // Already scanning the strip, so the wait has already been earned
        // somewhere else on the bar — show at once. Without this the row was
        // instant tile after tile and then stalled at a stacked app, which reads
        // as the stack being broken rather than as a deliberate delay.
        // ⌘ held is a deliberate "show me now", so it earns the wait the same way
        // an already-open panel does. The delay exists only to stop a panel
        // firing on a pointer merely crossing the bar, and a held modifier has
        // settled that question as surely as warmth has — so this reuses the
        // warm path rather than adding a second way to skip the timer.
        let commandHeld = NSEvent.modifierFlags.contains(.command)
        let warm = StripWarmth.shared.isWarm || commandHeld
        Trace.debug(.preview,
                    "stack enter \(bundleID) windows=\(windows.count) warm=\(warm) cmd=\(commandHeld) "
                    + "delay=\(warm ? 0 : timings.thumbnailDelay)")
        if warm {
            present(bundleID: bundleID, name: name, windows: windows, anchor: anchor)
            return
        }

        let work = DispatchWorkItem { [weak self] in
            self?.present(bundleID: bundleID, name: name, windows: windows, anchor: anchor)
        }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timings.thumbnailDelay, execute: work)
    }

    /// Opens the list at once, with no hover delay and no warmth to earn.
    ///
    /// The hover path exists to avoid firing on a pointer merely crossing the
    /// bar, and a ⌘-click has already settled that question — waiting after one
    /// would be waiting for nothing.
    /// Which window to tick: the one this icon would bring forward, which is the
    /// most recently used of the windows listed.
    ///
    /// Deliberately *not* the globally focused window. Keying on that meant a
    /// list had no tick at all whenever you were working in some other
    /// application — ⌘-click Chrome from VS Code and nothing was marked, and a
    /// single-window list was never ticked either, which read as the feature
    /// being missing rather than as the condition being wrong. Set from the
    /// store on every hover and ⌘-click, like the timings and the mode.
    var currentWindowID: CGWindowID?

    func showNow(bundleID: String, name: String, windows: [WindowInfo], anchor: CGRect,
                 timings: HoverTimings, mode: PreviewMode) {
        self.timings = timings
        self.mode = mode
        warmWindow = timings.warmWindow
        showWork?.cancel()
        hideWork?.cancel()
        current = bundleID
        isPinnedOpen = true
        present(bundleID: bundleID, name: name, windows: windows, anchor: anchor)
        watchForDismissal()
    }

    private func present(bundleID: String, name: String,
                         windows: [WindowInfo], anchor: CGRect) {
        StripWarmth.shared.hold("appStack")
        model.bundleID = bundleID
        model.appName = name
        model.windows = windows
        model.currentWindowID = currentWindowID
        // No image is fetched for the list at all any more: a row is a title.
        // The peek is still the escalation, and it is gated by `mode.wantsPeek`
        // where it always was — so "Title only" costs nothing here by
        // construction rather than by a flag that has to be remembered.
        model.showsThumbnails = false
        model.images = [:]

        // The plate hugs the longest title, bounded at both ends: a stack of
        // "New Tab" must not draw a sliver, and one VS Code workspace path must
        // not draw a panel wider than the screen.
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let widest = windows.reduce(CGFloat(0)) { widest, window in
            let size = (window.displayTitle as NSString)
                .size(withAttributes: [.font: font])
            return max(widest, ceil(size.width))
        }
        let header = (("\(name) — \(windows.count) windows") as NSString)
            .size(withAttributes: [.font: font]).width
        let screenLimit = (NSScreen.main?.visibleFrame.width ?? Self.maxWidth) - 40
        // 16 for the row's own horizontal padding, then the plate's inset.
        let rowWidth = min(max(Self.listMinWidth, max(widest, ceil(header))),
                           Self.maxWidth - Self.plateInset * 2 - 16)
        model.rowWidth = rowWidth
        let width = min(rowWidth + 16 + Self.plateInset * 2, Self.maxWidth, screenLimit)

        // Bounded by `listMaxRows`, past which the list scrolls. The panel is
        // anchored above the strip and grows upward, so an unbounded one walks
        // off the top of the screen.
        let rows = min(max(windows.count, 1), Self.listMaxRows)
        let height = CGFloat(rows) * Self.listRowHeight
            + CGFloat(max(rows - 1, 0)) * 1
            + AppStackModel.headerHeight + 6
            + Self.plateInset * 2
        panel.setContentSize(NSSize(width: width, height: height))

        // Centred over the tile, then held inside the screen. The strip is
        // leading-aligned and a stack near either edge would otherwise put half
        // the panel off-screen.
        var origin = NSPoint(x: anchor.midX - width / 2, y: anchor.maxY + 6)
        if let screen = NSScreen.main {
            origin.x = min(max(screen.visibleFrame.minX + 8, origin.x),
                           screen.visibleFrame.maxX - width - 8)
            origin.y = min(origin.y, screen.visibleFrame.maxY - height - 8)
        }
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
        watchForDismissal()
    }

    /// Captures a window the panel is showing that has no image yet — typically
    /// one never visited this session.
    ///

    // MARK: - Peek

    /// Resting on a row draws that window full size where it really sits.
    ///
    /// Same contract as the window preview's: nothing is raised, activated or
    /// reordered — only a captured image over the window's own rect — so a
    /// mis-hover costs nothing and needs no undo. Only the click commits.
    private func rowHover(_ window: WindowInfo, entering: Bool) {
        guard entering else {
            // The pointer is somewhere else on the list now, so a stale exit
            // from the row it just left must not take down the peek that row
            // has already scheduled. Same guard, same reason, as the tile hover
            // above: SwiftUI delivers the new row's enter first.
            guard peekWindowID == window.id else { return }
            endPeek()
            return
        }

        peekWork?.cancel()
        // The previous row's capture is no longer wanted the instant the pointer
        // reaches this one.
        peekTask?.cancel()
        peekWindowID = window.id
        // A minimised window has nothing on screen to draw over, so there is no
        // rect the illusion could work at.
        guard mode.wantsPeek, !window.isMinimized else {
            peek.hide()
            return
        }

        let work = DispatchWorkItem { [weak self] in self?.presentPeek(window) }
        peekWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timings.peekDelay, execute: work)
    }

    private func presentPeek(_ window: WindowInfo) {
        peekTask?.cancel()
        peekTask = Task { [weak self] in
            guard let self else { return }
            // Settle first, and deliberately regardless of `peekDelay` — that
            // setting is legitimately zero, and at zero a sweep across five rows
            // issued five full-size captures before the pointer had stopped
            // anywhere. This is the same 90ms the thumbnail path waits, for the
            // same reason: a sweep should issue none at all.
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard !Task.isCancelled, self.peekWindowID == window.id else { return }

            guard let capture = await PreviewService.shared.fullSizeCapture(for: window) else { return }
            // The capture is asynchronous and the pointer keeps moving; by the
            // time it lands the row may have changed or the list may be gone.
            guard !Task.isCancelled, self.peekWindowID == window.id, self.panel.isVisible
            else { return }
            self.peek.show(image: capture.image, at: capture.screenRect)
        }
    }

    private func endPeek() {
        peekWork?.cancel()
        peekWork = nil
        peekTask?.cancel()
        peekTask = nil
        peekWindowID = nil
        peek.hide()
    }

    private func scheduleHide() {
        hideWork?.cancel()
        // Warmth is deliberately *not* released here. An earlier version did,
        // reasoning that the pointer has already left the tile — but the panel
        // is still on screen, and releasing hands the answer over to the user's
        // linger, which is zero for anyone who set it that way. The next tile
        // then waited the full delay with a panel still up in front of them.
        // Holding until the panel actually goes says the same thing without
        // depending on a setting: something is on screen, so the strip is warm.
        //
        // Long enough to cross the gap between the tile and the panel above it.
        // Without it the list vanishes the instant the pointer leaves the icon,
        // which makes the rows unreachable.
        let work = DispatchWorkItem { [weak self] in
            guard let self, !isOverPanel else { return }
            hide()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func hide() {
        endPeek()
        // The linger is only earned by a panel that was actually up. Crossing a
        // stacked icon without pausing comes through here too, and granting it
        // warmth would let a pointer merely sweeping the bar make the next tile
        // instant — the wait this exists to impose.
        StripWarmth.shared.release("appStack", staying: panel.isVisible ? warmWindow : 0)
        showWork?.cancel()
        showWork = nil
        hideWork?.cancel()
        hideWork = nil
        stopWatching()
        isPinnedOpen = false
        isOverPanel = false
        current = nil
        pendingCaptures.removeAll()
        model.loading.removeAll()
        model.bundleID = nil
        panel.orderOut(nil)
    }

    private func watchForDismissal() {
        stopWatching()
        if let m = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in self?.hide() } {
            dismissMonitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 { self?.hide() }   // Escape
            return event
        } {
            dismissMonitors.append(m)
        }
    }

    private func stopWatching() {
        for monitor in dismissMonitors { NSEvent.removeMonitor(monitor) }
        dismissMonitors.removeAll()
    }
}

@MainActor
@Observable
final class AppStackModel {

    static let headerHeight: CGFloat = 22

    var bundleID: String?
    var appName: String = ""
    var windows: [WindowInfo] = []
    var images: [CGWindowID: NSImage] = [:]
    /// Rows with a capture in flight.
    var loading: Set<CGWindowID> = []
    /// Whether this panel may draw window contents at all. False in "Title only",
    /// where a row is its title alone and nothing is ever captured.
    var showsThumbnails: Bool = true
    /// Width available to a row's text, resolved once by the panel so every row
    /// is the same width and the plate hugs the longest title.
    var rowWidth: CGFloat = AppStackPanel.listMinWidth
    /// The window this list's icon would bring forward — its front window —
    /// ticked in the list. Resolved when the list is presented rather than
    /// observed, so the row cannot change under the pointer while it is read.
    var currentWindowID: CGWindowID?

    @ObservationIgnored var onSelect: ((WindowInfo) -> Void)?
    @ObservationIgnored var onHoverPanel: ((Bool) -> Void)?
    /// One row entered or left, for the peek.
    @ObservationIgnored var onHoverWindow: ((WindowInfo, Bool) -> Void)?
    /// Asked to capture a window with no image yet.
    @ObservationIgnored var onNeedsImage: ((WindowInfo) -> Void)?

    /// Thumbnails already captured, at the *switcher's* tolerance rather than
    /// hover's.
    ///
    /// A stack's windows are mostly not the one you were just in, so demanding
    /// an image under three seconds old — what a hover thumbnail insists on —
    /// would mean no images at all for every row but one. Ten minutes is what
    /// the switcher accepts for exactly this situation, and captures are taken
    /// when a window loses focus, so they are as fresh as the content is final.
    func refreshImages() {
        var found: [CGWindowID: NSImage] = [:]
        for window in windows {
            if let image = PreviewService.shared.cachedImage(
                for: window.id, maxAge: PreviewService.switcherMaxAge
            ) {
                found[window.id] = image
            }
        }
        images = found
    }
}

private struct AppStackContent: View {
    @Bindable var model: AppStackModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The window preview's caption, in the same size and weight. It sits
            // above the rows rather than below them because there are several
            // of them and it names the set, not one window.
            Text("\(model.appName) — \(model.windows.count) windows")
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .frame(height: AppStackModel.headerHeight, alignment: .leading)

            // A vertical list of titles, one row per window.
            //
            // It was a horizontal row of thumbnail tiles, on the reasoning that
            // a stacked application's windows routinely share a title ("New Tab"
            // three times) so only the content tells them apart. That is true
            // and it lost the argument anyway: a row of pictures reads as a
            // different kind of surface from everything else the strip opens,
            // and the titles it was trading away are what a cluster of four
            // Finder windows is actually distinguished by. The list is the same
            // title chip the single-window hover shows, repeated — so hovering a
            // stack and hovering a plain tile now look like one gesture.
            //
            // Content is not lost, it moved: resting on a row still peeks the
            // window at full size, which is a better answer than a 92pt
            // thumbnail ever was.
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(model.windows) { window in
                        AppStackRowView(
                            window: window,
                            width: model.rowWidth,
                            isCurrent: window.id == model.currentWindowID,
                            onHover: { model.onHoverWindow?(window, $0) },
                            onSelect: { model.onSelect?(window) }
                        )
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The window preview's plate, deliberately, and *not* the switcher's
        // dark HUD any more. These two panels answer the same gesture a few
        // pixels apart on the same bar — hover a window, hover a stacked app —
        // so arriving at a stacked icon should look like arriving anywhere else
        // on the strip. The switcher is the odd one out on purpose: it is a
        // keyboard mode that takes over the screen, where a dark ground is what
        // says the rest is suspended. Nothing is suspended here.
        .background(VisualEffectBackground(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        )
        .onHover { model.onHoverPanel?($0) }
    }
}

/// One window: its thumbnail, with the title beneath — or, in "Title only",
/// that title on its own in the same tile.
///
/// The title is under *every* tile rather than only the hovered one, so the
/// whole set can be read without sweeping the pointer along it.
///
/// The two modes are one tile with two contents, never two tiles: the frame,
/// the padding, the corner radius and the hover ring are written once and
/// shared, so a mode can change what is drawn inside a row and nothing else.
///
/// Drawn like the window preview's thumbnail rather than the switcher's:
/// `.fit` inside a faint plate, so the image is the window's real proportions.
/// The switcher crops to `.fill` because its grid is fixed and every cell has to
/// be full; here a cropped 16:10 window shown 136pt wide was a horizontal slice
/// of somebody's content, which is the opposite of what a list of near-identical
/// windows needs.
private struct AppStackRowView: View {
    let window: WindowInfo
    let width: CGFloat
    /// This icon's front window — the one clicking it would bring forward.
    /// Ticked the way a menu marks the current choice, and there is always
    /// exactly one in a list, including a list of one.
    let isCurrent: Bool
    let onHover: (Bool) -> Void
    let onSelect: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onSelect) {
            // The single-window hover chip's text, exactly: same size, same
            // weight, same truncation. No icon — every window in a stack belongs
            // to one application, and the four Finder windows in a cluster are
            // told apart by their folder names, not by four identical icons.
            HStack(spacing: 6) {
                // Fixed-width whether or not it is drawn, so the titles line up
                // and the row does not shift as focus moves between windows.
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 11)
                    .opacity(isCurrent ? 1 : 0)

                Text(window.displayTitle)
                    .font(.system(size: 11.5,
                                  weight: isCurrent ? .semibold : .medium))
                    .foregroundStyle(.primary.opacity(isHovering || isCurrent ? 1 : 0.85))
                    .lineLimit(1)
                    // Middle, not tail: two windows of one application share a
                    // prefix far more often than a suffix.
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
                .frame(width: width, height: AppStackPanel.listRowHeight,
                       alignment: .leading)
                .padding(.horizontal, 8)
                .background(
                    RoundedRectangle(cornerRadius: AppStackPanel.listRowCornerRadius,
                                     style: .continuous)
                        .fill(.primary.opacity(isHovering ? 0.10 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
            onHover(hovering)
        }
    }
}
