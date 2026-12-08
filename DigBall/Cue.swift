import SwiftUI

/// Title and spoken text are separate so pronunciation can be fixed without touching the UI.
enum Cue: String, CaseIterable {
    case left, right, justRight, noBall

    var title: String {
        switch self {
        case .left: return "左"
        case .right: return "右"
        case .justRight: return "正好"
        case .noBall: return "没球"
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
        }
    }
}
