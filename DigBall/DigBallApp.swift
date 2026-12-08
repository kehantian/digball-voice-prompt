import SwiftUI

@main
struct DigBallApp: App {
    @StateObject private var player: CuePlayer
    private let isUITesting: Bool

    @MainActor
    init() {
        let uiTesting = ProcessInfo.processInfo.arguments.contains("-uiTesting")
        isUITesting = uiTesting
        let engine: SpeechEngine
        if uiTesting {
            engine = SilentSpeechEngine()
        } else {
            let system = SystemSpeechEngine()
            system.prepare()
            engine = system
        }
        _player = StateObject(wrappedValue: CuePlayer(engine: engine))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(player: player, showsLastSpoken: isUITesting)
        }
    }
}
