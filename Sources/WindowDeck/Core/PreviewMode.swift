import Foundation

/// What hovering an entry escalates to.
///
/// The instant title chip is deliberately not part of this: it needs no
/// permission and no capture, so it stays on in every mode.
enum PreviewMode: String, Codable, CaseIterable, Identifiable {
    /// Title chip only. Nothing else is shown and Screen Recording is never
    /// requested.
    case off
    /// Title chip only, but resting on the chip shows the window at full size
    /// in its real position. Needs Screen Recording.
    ///
    /// The chip is the only state this mode ever reaches, which is what makes
    /// the gesture usable at all: in the thumbnail modes the chip is replaced
    /// after `thumbnailDelay`, so the pointer can never get to it.
    case titleAndPeek
    /// Title chip, then a thumbnail. Needs Screen Recording.
    case thumbnail
    /// Title chip, thumbnail, then hovering the thumbnail shows the window at
    /// full size in its real position. Needs Screen Recording.
    case thumbnailAndPeek

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "Title only"
        case .titleAndPeek: "Title, then peek"
        case .thumbnail: "Title, then thumbnail"
        case .thumbnailAndPeek: "Title, thumbnail, then peek"
        }
    }

    var explanation: String {
        switch self {
        case .off:
            "Hovering names the window and nothing more. No Screen Recording permission is requested."
        case .titleAndPeek:
            "Hovering names the window. Moving onto that name shows the window at full size where it really sits, so you can see it even when it's buried, with no thumbnail in between. Nothing actually moves until you click. Needs Screen Recording permission."
        case .thumbnail:
            "Hovering names the window, then shows a thumbnail of it. Needs Screen Recording permission. Nothing on your desktop moves."
        case .thumbnailAndPeek:
            "Hovering names the window, then shows a thumbnail. Moving onto that thumbnail shows the window at full size where it really sits, so you can see it even when it's buried. Nothing actually moves until you click the thumbnail. Needs Screen Recording permission."
        }
    }

    /// Listed case by case rather than as `self != .off`: `titleAndPeek` is the
    /// second mode that draws no thumbnail, and the negative form silently
    /// swept it in — which would have expanded the chip out from under the
    /// pointer before it could be rested on.
    var wantsThumbnail: Bool { self == .thumbnail || self == .thumbnailAndPeek }
    var wantsPeek: Bool { self == .titleAndPeek || self == .thumbnailAndPeek }

    /// Lenient so a saved value from an older build — the removed `peek` mode,
    /// say — falls back instead of throwing. A strict decode would fail the
    /// whole state file and silently discard the user's groups and pinned apps.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PreviewMode(rawValue: raw) ?? .thumbnailAndPeek
    }
}
