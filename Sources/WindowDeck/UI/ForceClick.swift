import AppKit

/// A force click on a strip tile opens that tile's titles list, the same as
/// ⌘-click.
///
/// A force click *begins* as an ordinary click: `mouseDown` and `mouseUp` both
/// happen, so without this the tile would raise its window and only then show
/// the list — the very conflict that ruled out double-click as a trigger.
/// Pressure reaches stage 2 while the button is still down, so setting a flag
/// there and consuming it in the tile's action, which runs on mouse-up, is
/// enough ordering to suppress the raise.
///
/// A plain global rather than state on a view: the flag is written by a window
/// monitor and read inside a SwiftUI `Button` action, which share no ancestor,
/// and it lives for a few milliseconds between one press and its release.
enum ForceClick {
    nonisolated(unsafe) static var suppressNextActivation = false

    /// True once, for the activation that immediately follows a force click.
    ///
    /// Self-clearing, so a force click that ends somewhere other than on a tile
    /// — the pointer moved off before release, or the press was abandoned —
    /// cannot leave the next ordinary click anywhere on the strip suppressed.
    static func consumeSuppression() -> Bool {
        defer { suppressNextActivation = false }
        return suppressNextActivation
    }
}
