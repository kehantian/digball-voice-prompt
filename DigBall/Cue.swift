import SwiftUI

/// The four cues. Button title and spoken text are kept separate so a
/// mispronounced word can be fixed without changing the UI.
enum Cue: String, CaseIterable, Identifiable {
    case left, right, justRight, noBall

    var id: String { rawValue }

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
