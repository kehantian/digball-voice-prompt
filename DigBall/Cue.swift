import SwiftUI

/// Title and spoken text are separate so pronunciation can be fixed without touching the UI.
/// New cues are appended so existing order and raw values never change.
enum Cue: String, CaseIterable {
    case left, right, justRight, noBall, whiteBall

    var title: String {
        switch self {
        case .left: return "左"
        case .right: return "右"
        case .justRight: return "正好"
        case .noBall: return "没球"
        case .whiteBall: return "白球"
        }
    }

    var spokenText: String { title }

    var accessibilityID: String { "cue." + rawValue }

    /// Fixed, saturated mid-dark tints: white labels keep strong contrast in light and dark mode.
    var tint: Color {
        switch self {
        case .left: return Color(red: 0.05, green: 0.40, blue: 0.95)
        case .right: return Color(red: 0.92, green: 0.42, blue: 0.04)
        case .justRight: return Color(red: 0.07, green: 0.60, blue: 0.25)
        case .noBall: return Color(red: 0.36, green: 0.40, blue: 0.50)  // slate, not near-white gray
        // Violet, not a pale "white" tint: white text on pearl would be unreadable,
        // and slate is taken by 没球. The white dot glyph carries the meaning.
        case .whiteBall: return Color(red: 0.45, green: 0.28, blue: 0.80)
        }
    }

    /// Optional decorative SF Symbol shown before the label.
    var symbolName: String? {
        switch self {
        case .whiteBall: return "circle.fill"
        case .left, .right, .justRight, .noBall: return nil
        }
    }
}
