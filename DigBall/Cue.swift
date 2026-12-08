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

    var tint: Color {
        switch self {
        case .left: return .blue
        case .right: return .orange
        case .justRight: return .green
        case .noBall: return .gray
        }
    }
}
