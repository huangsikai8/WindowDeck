import AppKit
import SwiftUI

/// Stage 2: the window appears at full size where it really sits.
///
/// This draws a *captured image* of the window at the window's own screen rect.
/// Nothing real is raised, activated, or reordered — the illusion is that the
/// window came forward, while the actual window stays exactly where it was. That
/// is what keeps a mis-hover free; only clicking the thumbnail changes anything.
///
/// Note the panel is sized to the window, not the screen: nothing outside the
/// window is blurred or dimmed, so peeking a window that is already fully
/// visible looks like nothing happened. The effect only reads when the window is
/// partly or wholly buried, which is the case that matters.
@MainActor
final class PeekOverlayController {

    private let panel: NSPanel
    private let hosting: NSHostingView<PeekOverlayContent>
    private let model = PeekOverlayModel()

    /// Above every ordinary application window (level 0), below the strip
    /// (.floating, 3) and the thumbnail (.popUpMenu), so both stay usable.
    private static let overlayLevel = NSWindow.Level(rawValue: 1)

    init() {
        hosting = NSHostingView(rootView: PeekOverlayContent(model: model))
        hosting.sizingOptions = []

        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = Self.overlayLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        // Essential: the peek lives or dies by the cursor staying on the
        // thumbnail, so this panel must never intercept the pointer.
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.contentView = hosting
    }

    /// `rect` is the window's own frame in Cocoa screen coordinates.
    func show(image: NSImage, at rect: CGRect) {
        model.image = image
        panel.setFrame(rect, display: false)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
        model.image = nil
    }

    var isVisible: Bool { panel.isVisible }

    /// The panel's frame, for the self-test. The peek's whole claim is that it
    /// sits exactly where the window really does, so this is the one property
    /// worth guarding when the content around the image changes.
    var frameForTesting: CGRect { panel.frame }
}

@MainActor
@Observable
final class PeekOverlayModel {
    var image: NSImage?
}

struct PeekOverlayContent: View {
    @Bindable var model: PeekOverlayModel

    /// Drawn *inside* the panel's bounds and never outside it. The panel is set
    /// to the window's own screen rect, and the whole point of the peek is that
    /// the image sits exactly where the window really is — a border that grew
    /// the frame, or an `.overlay` that stroked on the boundary, would put the
    /// picture a point off its own window. `strokeBorder` insets by half the
    /// line width for this reason; `stroke` would straddle the edge.
    private static let borderWidth: CGFloat = 2
    /// The capture is the window alone, with its rounded corners carried as
    /// transparent pixels, so a square border would cut across them and hang in
    /// space at each corner. This is the standard macOS window radius; a window
    /// that is genuinely square-cornered shows a hairline gap there, which is
    /// the better way round to be wrong.
    private static let cornerRadius: CGFloat = 10

    var body: some View {
        if let image = model.image {
            Image(nsImage: image)
                .resizable()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(
                    RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                        .strokeBorder(.white.opacity(0.9), lineWidth: Self.borderWidth)
                )
                .overlay(
                    // A white line disappears on a white document, which is a
                    // large share of what ever gets peeked. This hairline sits
                    // immediately inside it so the edge reads on any content —
                    // the same reason the strip's dots are contrasted against
                    // the plate directly underneath rather than given one
                    // colour per meaning.
                    RoundedRectangle(cornerRadius: Self.cornerRadius - Self.borderWidth,
                                     style: .continuous)
                        .strokeBorder(.black.opacity(0.22), lineWidth: 1)
                        .padding(Self.borderWidth)
                )
        } else {
            Color.clear
        }
    }
}
