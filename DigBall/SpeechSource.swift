import AVFoundation

/// One cue as the synthesizer delivered it: mono, and with sound in it.
struct Recording: Equatable {
    let samples: [Float]
    let sampleRate: Double
}

/// Speech synthesis as `SystemSpeechEngine` uses it. Replaced by a fake in the unit tests.
@MainActor
protocol SpeechSource: AnyObject {
    // Live speech
    var isSpeaking: Bool { get }
    func speak(_ text: String, volume: Float)
    func stopSpeaking()

    /// Synthesizes `text` to memory. `completion` is called exactly once, with nil if nothing
    /// usable came. The system may take forever, though: then it is up to `finishRendering`.
    func render(
        _ text: String, voice: Int, withNewSynthesizer: Bool,
        completion: @escaping @MainActor @Sendable (Recording?) -> Void
    )
    /// Seconds since the last buffer for the latest `render` arrived, nil if none has.
    var quietFor: Double? { get }
    /// Completes the latest `render` with what has arrived so far.
    func finishRendering()

    /// After a media services reset: every synthesizer is dead.
    func reset()
}

@MainActor
final class SystemSpeech: SpeechSource {
    // All lazy: creating the engine in App.init must not touch any audio API.
    private lazy var live = AVSpeechSynthesizer()  // only used for speak
    private lazy var renderer = AVSpeechSynthesizer()  // only used for write(_:toBufferCallback:)
    private lazy var voice: AVSpeechSynthesisVoice? = SystemSpeech.pickVoice()
    /// For rendering, the best one first. Listing them takes a moment, so that waits until the
    /// first one has failed.
    private lazy var voices: [AVSpeechSynthesisVoice?] = {
        let all = AVSpeechSynthesisVoice.speechVoices()
        let others = SystemSpeech.alternatives(
            to: self.voice?.identifier, among: all.map { ($0.identifier, $0.language) }
        )
        return [self.voice] + others.map { identifier in all.first { $0.identifier == identifier } }
    }()
    private var collector: SampleCollector?

    /// zh-CN -> any zh voice -> nil (system default). Never crashes.
    private static func pickVoice() -> AVSpeechSynthesisVoice? {
        if let voice = AVSpeechSynthesisVoice(language: "zh-CN") { return voice }
        return AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix("zh") }
    }

    /// Up to two other voices that speak Mandarin (zh-HK is Cantonese), natural ones first. No
    /// Siri voices: as far as known, iOS plays them but does not hand out their samples.
    nonisolated static func alternatives(
        to identifier: String?, among voices: [(identifier: String, language: String)]
    ) -> [String] {
        let others = voices.filter { $0.identifier != identifier && !$0.identifier.lowercased().contains("siri") }
        let natural = others.filter { !$0.identifier.contains("eloquence") }
        let robotic = others.filter { $0.identifier.contains("eloquence") }
        let ranked = [natural, robotic].flatMap { group in
            ["zh-CN", "zh-TW"].flatMap { language in group.filter { $0.language == language } }
        }
        return ranked.prefix(2).map { $0.identifier }
    }

    // MARK: Live speech

    var isSpeaking: Bool { live.isSpeaking }

    func speak(_ text: String, volume: Float) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.volume = volume
        live.speak(utterance)
    }

    func stopSpeaking() { live.stopSpeaking(at: .immediate) }

    // MARK: Rendering

    func render(
        _ text: String, voice index: Int, withNewSynthesizer: Bool,
        completion: @escaping @MainActor @Sendable (Recording?) -> Void
    ) {
        if withNewSynthesizer { renderer = AVSpeechSynthesizer() }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = index == 0 ? voice : voices[index % voices.count]
        let name = utterance.voice?.identifier ?? "the default voice"
        let collector = SampleCollector { recording in
            if recording == nil { print("Nothing usable for \(text) from \(name); trying again") }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(recording) }
            }
        }
        self.collector = collector
        Self.write(utterance, with: renderer, to: collector)
    }

    /// nonisolated so the buffer callback is not main-actor-isolated: the synthesizer
    /// may call it on any thread.
    private nonisolated static func write(
        _ utterance: AVSpeechUtterance, with synthesizer: AVSpeechSynthesizer, to collector: SampleCollector
    ) {
        synthesizer.write(utterance) { buffer in collector.receive(buffer) }
    }

    var quietFor: Double? { collector?.quietFor }

    func finishRendering() {
        print("The synthesizer \(quietFor == nil ? "does not answer" : "went quiet without an end")")
        collector?.finish()
    }

    func reset() {
        live = AVSpeechSynthesizer()
        renderer = AVSpeechSynthesizer()
    }
}

/// Accumulates the synthesizer's callback buffers, which may arrive on any thread, as mono Float
/// samples. Completes exactly once: at the end-of-stream buffer, or when told to `finish`.
final class SampleCollector: @unchecked Sendable {
    private let completion: @Sendable (Recording?) -> Void
    private let lock = NSLock()
    private var samples: [Float] = []
    private var sampleRate: Double = 0
    private var lastBuffer: DispatchTime?
    private var finished = false
    private var broken = false

    init(completion: @escaping @Sendable (Recording?) -> Void) { self.completion = completion }

    /// Seconds since the last buffer arrived, whatever was in it; nil if none has.
    var quietFor: Double? {
        lock.lock()
        defer { lock.unlock() }
        let now = Double(DispatchTime.now().uptimeNanoseconds)
        return lastBuffer.map { (now - Double($0.uptimeNanoseconds)) / 1e9 }
    }

    func receive(_ buffer: AVAudioBuffer) {
        let pcm = buffer as? AVAudioPCMBuffer
        let chunk = pcm.map(Self.firstChannel) ?? []
        lock.lock()
        lastBuffer = .now()
        if let pcm, !chunk.isEmpty, !finished {
            // A mid-stream format change cannot be concatenated: the recording is of no use.
            if sampleRate != 0, sampleRate != pcm.format.sampleRate { broken = true }
            sampleRate = pcm.format.sampleRate
            samples += chunk
        }
        // The end is an empty buffer. One that comes before any samples says nothing, though: the
        // audio may still follow.
        let isEnd = pcm?.frameLength == 0 && !samples.isEmpty
        lock.unlock()
        if isEnd { finish() }
    }

    /// Completes with what has arrived so far. Does nothing if that has happened already.
    func finish() {
        lock.lock()
        let isFirst = !finished
        finished = true
        let recording = Recording(samples: broken ? [] : samples, sampleRate: sampleRate)
        samples = []
        lock.unlock()
        guard isFirst else { return }
        let hasSound = recording.sampleRate > 0
            && !PCM.trimmed(recording.samples, sampleRate: recording.sampleRate).isEmpty
        completion(hasSound ? recording : nil)
    }

    private static func firstChannel(of pcm: AVAudioPCMBuffer) -> [Float] {
        let count = Int(pcm.frameLength)
        let stride = pcm.stride
        // Voices may deliver Float32, Int16 or Int32.
        if let data = pcm.floatChannelData?[0] {
            return (0..<count).map { data[$0 * stride] }
        } else if let data = pcm.int16ChannelData?[0] {
            return (0..<count).map { Float(data[$0 * stride]) / 32768 }
        } else if let data = pcm.int32ChannelData?[0] {
            return (0..<count).map { Float(data[$0 * stride]) / 2_147_483_648 }
        }
        return []
    }
}
