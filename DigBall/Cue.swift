import SwiftUI

/// What a cue button shows on screen. Kept separate from `spokenText`, so the
/// visible glyph and the pronunciation can change independently.
enum CueDisplay: Equatable {
    /// Text label only, 40 pt bold rounded.
    case text(String)
    /// SF Symbol only (no text label), bold at the given point size.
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

    /// Visible content of the button.
    var display: CueDisplay {
        switch self {
        case .justRight: return .symbol("arrow.up", size: 44)
        case .left: return .symbol("arrow.left", size: 44)
        case .right: return .symbol("arrow.right", size: 44)
        case .noBall: return .text("空")
        case .whiteBall: return .symbol("circle.fill", size: 44)
        }
    }

    var accessibilityID: String { "cue." + rawValue }

    /// Fixed, saturated mid-dark tints: white labels and symbols keep strong contrast in light and dark mode.
    var tint: Color {
        switch self {
        case .left: return Color(red: 0.05, green: 0.40, blue: 0.95)
        case .right: return Color(red: 0.92, green: 0.42, blue: 0.04)
        case .justRight: return Color(red: 0.07, green: 0.60, blue: 0.25)
        case .noBall: return Color(red: 0.36, green: 0.40, blue: 0.50)  // slate, not near-white gray
        // Violet, not a pale "white" tint: a white dot on pearl would be unreadable,
        // and slate is taken by 没球. The white dot glyph carries the meaning.
        case .whiteBall: return Color(red: 0.45, green: 0.28, blue: 0.80)
        }
    }
}
