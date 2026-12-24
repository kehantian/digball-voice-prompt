import SwiftUI

@main
struct DigBallApp: App {
    @StateObject private var player: CuePlayer
    @Environment(\.scenePhase) private var scenePhase
    private let isUITesting: Bool
    private let systemEngine: SystemSpeechEngine?  // nil when silent
    private let game: MiniGameModel

    @MainActor
    init() {
        let process = ProcessInfo.processInfo
        let uiTesting = process.arguments.contains("-uiTesting")
        isUITesting = uiTesting
        // Silent for UI tests (-uiTesting also shows the lastSpoken label, -silentAudio
        // does not) and when hosting unit tests: no audio hardware needed on CI.
        let silent = uiTesting || process.arguments.contains("-silentAudio")
            || process.environment["XCTestConfigurationFilePath"] != nil
        // Nothing audio-related runs here: init must not delay the first frame.
        let system: SystemSpeechEngine? = silent ? nil : SystemSpeechEngine()
        systemEngine = system
        let engine: SpeechEngine
        if let system { engine = system } else { engine = SilentSpeechEngine() }
        _player = StateObject(wrappedValue: CuePlayer(engine: engine))
        game = MiniGameModel(isStill: silent)
    }

    var body: some Scene {
        WindowGroup {
            ContentView(player: player, game: game, showsLastSpoken: isUITesting)
                // Audio setup starts once the UI exists; it is idempotent and does its
                // blocking part off the main thread.
                .onAppear { systemEngine?.prepare() }
        }
        .onChange(of: scenePhase) { _, phase in systemEngine?.handle(.init(phase)) }
    }
}

extension OutputLifecycle.Event {
    /// Only the background stops the output. `.inactive` (Control Center, a notification, the
    /// app switcher) leaves it running, and on the way back from the background it already
    /// brings the output up, before the first press is possible.
    init(_ phase: ScenePhase) { self = phase == .background ? .background : .foreground }
}
