import CoreGraphics
import Foundation

/// Which windows are on the Space that is currently on screen.
///
/// This exists because **Accessibility only describes the active Space**, and
/// nothing in the public API says so. `kAXWindowsAttribute` does not fail, time
/// out or return an error for a window one Desktop away — it simply omits it,
/// which is indistinguishable from the window having been closed. Measured on
/// this machine with a fullscreen Chrome Space and one ordinary Desktop, half a
/// second apart and with the whole sweep completing in 10ms, so nothing was
/// stuck:
///
/// ```
/// 02:58:53.495  Google Chrome: ax offered 8, kept 8 — [133,126,168,212,250,238,26201,143]
/// 02:58:53.987  Google Chrome: ax offered 4, kept 1 — [27458]
/// ```
///
/// Two disjoint lists for one application. Standing on the Desktop, the
/// fullscreen window does not exist; standing in the fullscreen Space, *every
/// one of the other 22 applications reports zero windows* — which is the
/// `for 0 windows across 23 apps` line that recurs in the log.
///
/// `currentSpaceOnly` could never have fixed this: it only ever *subtracts*
/// windows from what Accessibility offered, and these were never offered. The
/// sweep has to carry them itself, and to do that safely it has to be able to
/// tell a window that is merely elsewhere from one that is gone — which is the
/// single question this type answers.
///
/// **Private CoreGraphics, for the same reason `_AXUIElementGetWindow` is
/// private**: there is no public answer, and the app is wrong without one. Every
/// symbol is resolved through `dlsym` and the whole type degrades to `nil` if
/// any of them is missing, so a future macOS that drops them costs the
/// cross-Space feature and nothing else.
///
/// One call per sweep, not one per window. `CGSCopySpacesForWindows` answers per
/// window and would mean ~340 round trips a sweep; asking the *Space* for its
/// windows is a single call, measured at under a millisecond.
enum WindowSpaces {

    private typealias ConnectionID = UInt32
    private typealias DefaultConnection = @convention(c) () -> ConnectionID
    private typealias CopyManagedDisplaySpaces = @convention(c) (ConnectionID) -> Unmanaged<CFArray>
    private typealias CopyWindowsInSpaces = @convention(c) (
        ConnectionID, UInt32, CFArray, UInt32,
        UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>
    ) -> Unmanaged<CFArray>

    /// `CGSCopyWindowsWithOptionsAndTags`' option for "every window on these
    /// Spaces", rather than only those the calling connection owns.
    private static let allWindowsInSpace: UInt32 = 2

    private struct Symbols {
        let connection: ConnectionID
        let displaySpaces: CopyManagedDisplaySpaces
        let windowsInSpaces: CopyWindowsInSpaces
    }

    /// Resolved once. A missing symbol is reported at `.info` rather than
    /// swallowed: "windows on other Desktops stopped appearing" would otherwise
    /// have no trace anywhere, which is the failure this whole file is about.
    private static let symbols: Symbols? = {
        guard let handle = dlopen(
                "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let connection = dlsym(handle, "_CGSDefaultConnection"),
              let displaySpaces = dlsym(handle, "CGSCopyManagedDisplaySpaces"),
              let windowsInSpaces = dlsym(handle, "CGSCopyWindowsWithOptionsAndTags")
        else {
            Trace.log(.engine, "spaces — CoreGraphics Space symbols unavailable; "
                + "windows on other Desktops cannot be carried")
            return nil
        }
        return Symbols(
            connection: unsafeBitCast(connection, to: DefaultConnection.self)(),
            displaySpaces: unsafeBitCast(displaySpaces, to: CopyManagedDisplaySpaces.self),
            windowsInSpaces: unsafeBitCast(windowsInSpaces, to: CopyWindowsInSpaces.self)
        )
    }()

    static var isAvailable: Bool { symbols != nil }

    /// Every window id on the Space each display is currently showing, or `nil`
    /// when the window server could not be asked.
    ///
    /// **`nil` and "the empty set" must not be confused, and the distinction is
    /// load-bearing.** A caller uses this to decide that a window Accessibility
    /// stopped mentioning is merely elsewhere; an empty answer would make *every*
    /// window look elsewhere and pin the whole strip in place for ever. So an
    /// empty result is reported as "could not answer" and the caller falls back
    /// to the old behaviour, which is wrong in the small way rather than the
    /// large one.
    static func onActiveSpaces() -> Set<CGWindowID>? {
        guard let symbols else { return nil }

        // One entry per display, so a second monitor showing its own Space is
        // handled by asking for both rather than by picking one.
        let displays = symbols.displaySpaces(symbols.connection)
            .takeRetainedValue() as? [[String: Any]] ?? []
        let active = displays.compactMap {
            ($0["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int
        }
        guard !active.isEmpty else { return nil }

        var setTags: UInt64 = 0
        var clearTags: UInt64 = 0
        let ids = symbols.windowsInSpaces(
            symbols.connection, 0, active as CFArray, allWindowsInSpace, &setTags, &clearTags
        ).takeRetainedValue() as? [Int] ?? []

        guard !ids.isEmpty else { return nil }
        return Set(ids.map { CGWindowID($0) })
    }
}
