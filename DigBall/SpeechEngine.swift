import AVFoundation

@MainActor
protocol SpeechEngine: AnyObject {
    func stop()
    func speak(_ text: String)
}

/// Real engine: one long-lived AVSpeechSynthesizer with a zh-CN voice.
@MainActor
final class SystemSpeechEngine: SpeechEngine {
    private let synthesizer = AVSpeechSynthesizer()
    private let voice: AVSpeechSynthesisVoice? = SystemSpeechEngine.pickVoice()

    /// zh-CN -> any zh voice -> nil (system default). Never crashes.
    private static func pickVoice() -> AVSpeechSynthesisVoice? {
        if let voice = AVSpeechSynthesisVoice(language: "zh-CN") { return voice }
        return AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix("zh") }
    }

    /// Audio session (.playback ignores the silent switch) + silent warm-up.
    func prepare() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            print("Audio session setup failed: \(error)")
        }
        speak("好", volume: 0)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    func speak(_ text: String) {
        speak(text, volume: 1)
    }

    private func speak(_ text: String, volume: Float) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.volume = volume
        synthesizer.speak(utterance)
    }
}

/// Used only with the `-uiTesting` launch argument: makes no sound.
@MainActor
final class SilentSpeechEngine: SpeechEngine {
    func stop() {}
    func speak(_ text: String) {}
}
