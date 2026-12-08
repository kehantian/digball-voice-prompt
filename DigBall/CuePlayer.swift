import Combine

/// The only business logic: interrupt whatever is playing, then speak the cue.
@MainActor
final class CuePlayer: ObservableObject {
    @Published private(set) var lastSpoken: String?
    private let engine: SpeechEngine

    init(engine: SpeechEngine) {
        self.engine = engine
    }

    func play(_ cue: Cue) {
        engine.stop()
        engine.speak(cue.spokenText)
        lastSpoken = cue.spokenText
    }
}
