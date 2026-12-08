import Combine

/// The only business logic: interrupt whatever is playing, then play the cue.
/// Fully synchronous: called on touch-down, so no async hops here.
@MainActor
final class CuePlayer: ObservableObject {
    @Published private(set) var lastSpoken: String?
    private let engine: SpeechEngine

    init(engine: SpeechEngine) { self.engine = engine }

    func play(_ cue: Cue) {
        engine.stop()
        engine.play(cue)
        lastSpoken = cue.spokenText
    }
}
