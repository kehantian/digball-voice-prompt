import SwiftUI

@main
struct DigBallApp: App {
    @StateObject private var player: CuePlayer
    private let isUITesting: Bool

    @MainActor
    init() {
        let process = ProcessInfo.processInfo
        let uiTesting = process.arguments.contains("-uiTesting")
        isUITesting = uiTesting
        let engine: SpeechEngine
        // Silent for UI tests and when hosting unit tests (no audio hardware needed on CI).
        if uiTesting || process.environment["XCTestConfigurationFilePath"] != nil {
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
