import Foundation

/// How both switchers (⌘` and ⌥Tab) draw their candidates.
///
/// Grid is the original shape — a thumbnail or icon per tile — and needs the
/// tile's own width to read. List trades that for density: one row per
/// candidate, icon and title only, so a long list is scanned top to bottom
/// rather than across a wrapped grid. Both switchers share one setting rather
/// than each carrying its own, because a user picking "I want text, not
/// pictures" means it for whichever switcher they open next.
enum SwitcherStyle: String, Codable, CaseIterable, Identifiable {
    case grid
    case list

    var id: String { rawValue }

    var label: String {
        switch self {
        case .grid: "Grid"
        case .list: "List"
        }
    }

    var explanation: String {
        switch self {
        case .grid:
            "Each candidate is a tile with a thumbnail or icon, wrapped into rows."
        case .list:
            "Each candidate is one row — an icon and its title, in a single scrolling column."
        }
    }

    /// Lenient for the same reason `CycleOrder` is: a raw value written by a
    /// later build must fall back rather than throw, because a throw here
    /// fails the whole state file and takes every group with it.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SwitcherStyle(rawValue: raw) ?? .grid
    }
}
