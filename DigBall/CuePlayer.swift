import Combine

/// The only business logic: interrupt whatever is playing, then play the cue.
/// Fully synchronous: called on touch-down, so no async hops here.
@MainActor
final class CuePlayer: ObservableObject {
    @Published private(set) var lastSpoken: String?
    /// Mirrors `engine.status`; updated only by the engine's callback, never by `play`.
    @Published private(set) var audioStatus: AudioStatus
    private let engine: SpeechEngine

    init(engine: SpeechEngine) {
        self.engine = engine
        audioStatus = engine.status
        engine.onStatusChange = { [weak self] status in
            self?.audioStatus = status
        }
    }

    func play(_ cue: Cue) {
        engine.stop()
        engine.play(cue)
        lastSpoken = cue.spokenText
    }
}
