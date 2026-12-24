import SwiftUI

/// What a cue button shows on screen, at the given point size. Kept separate from `spokenText`,
/// so the visible glyph and the pronunciation can change independently.
enum CueDisplay: Equatable {
    /// Text label only.
    case text(String, size: CGFloat)
    /// SF Symbol only (no text label).
    case symbol(String, size: CGFloat)
}

/// Display and spoken text are separate so pronunciation can be fixed without touching the UI.
/// New cues are appended so existing order and raw values never change.
enum Cue: String, CaseIterable {
    case left, right, justRight, noBall, whiteBall

    /// Spoken text; also the accessibility label of the (mostly icon-only) button.
    var spokenText: String {
        switch self {
        case .left: return "左"
        case .right: return "右"
        case .justRight: return "起"
        case .noBall: return "没球"
        case .whiteBall: return "白球"
        }
    }

    /// Visible content of the button: tiny on purpose, like the print on the keys of a handheld,
    /// so that nobody looking on takes it for a cue. The character needs a little more to be legible.
    var display: CueDisplay {
        switch self {
        case .justRight: return .symbol("arrow.up", size: 12)
        case .left: return .symbol("arrow.left", size: 12)
        case .right: return .symbol("arrow.right", size: 12)
        case .noBall: return .text("空", size: 15)
        case .whiteBall: return .symbol("circle.fill", size: 12)
        }
    }

    var accessibilityID: String { "cue." + rawValue }
}
