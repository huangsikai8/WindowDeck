import AppKit

/// Decides whether a hover reported by a switcher panel is the *pointer* having
/// moved, or the *content* having moved underneath a pointer that is standing
/// still. Both arrive as an ordinary SwiftUI `onHover`, and only the first is an
/// instruction from the user.
///
/// Both panels keep their selection ring on screen with
/// `proxy.scrollTo(id, anchor: .center)` whenever the selection changes, which
/// makes a feedback loop out of an unguarded hover: a scroll slides a new cell
/// under the resting cursor → that cell's `onHover` fires → the selection jumps
/// to it → the list re-centres on it → another cell arrives under the cursor →
/// and so on. The list snaps back on every wheel notch and cannot be scrolled at
/// all. Reported on ⌥Tab as "I can't scroll, it sticks to the cursor".
///
/// The same loop runs from the keyboard: holding the modifier and tapping the
/// key with the cursor resting anywhere over the panel scrolls the selection
/// into view, which slides a cell under the cursor, which drags the selection
/// straight back to wherever the pointer happens to be.
///
/// Two questions, deliberately, because they need different thresholds:
///
/// * **Has the pointer moved since the panel appeared?** A cell that opens
///   *under* the cursor reports a hover immediately, and it must not seize the
///   selection from the keyboard before the first tap. 4pt, so a hand resting on
///   a trackpad does not count as an answer.
/// * **Has the pointer moved since the hover this panel last acted on?** Content
///   sliding under a stationary cursor reports the *identical* screen point, so
///   this one is exact rather than generous. A 4pt threshold here would be
///   wrong in the other direction: crossing from one cell to the next can be a
///   couple of points, and `onHover` fires once on entry — a rejected hover is
///   not retried, so the selection would simply fail to follow a slow drag.
struct PointerGate {
    private var shownAt: NSPoint = .zero
    private var lastAccepted: NSPoint?

    /// Called when the panel is shown, with the pointer's location at that moment.
    mutating func reset(at point: NSPoint) {
        shownAt = point
        lastAccepted = nil
    }

    /// True when this hover should move the selection. Records the point so the
    /// hovers that follow a re-centre are recognised as content movement.
    mutating func accepts(_ point: NSPoint) -> Bool {
        guard Self.accepts(point, shownAt: shownAt, lastAccepted: lastAccepted) else { return false }
        lastAccepted = point
        return true
    }

    /// The decision on its own, so the self-test can reach it: the panels need a
    /// real pointer and a run loop, and this is the part that was wrong.
    static func accepts(_ point: NSPoint, shownAt: NSPoint, lastAccepted: NSPoint?) -> Bool {
        guard hypot(point.x - shownAt.x, point.y - shownAt.y) > 4 else { return false }
        guard let lastAccepted else { return true }
        return point != lastAccepted
    }
}
