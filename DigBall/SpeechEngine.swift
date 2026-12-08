import AVFoundation

@MainActor
protocol SpeechEngine: AnyObject {
    /// Current audio readiness, shown in the status capsule. Never read on the press path.
    var status: AudioStatus { get }
    /// Called on the main actor whenever `status` changes.
    var onStatusChange: (@MainActor (AudioStatus) -> Void)? { get set }
    func stop()
    func play(_ cue: Cue)
}

/// Pure sample maths, unit-testable without audio hardware.
enum PCM {
    /// Number of leading samples whose magnitude is at or below `threshold`.
    static func leadingSilenceCount(_ samples: [Float], threshold: Float = 0.005) -> Int {
        samples.firstIndex { abs($0) > threshold } ?? samples.count
    }
}

/// Real engine. Each cue is rendered once to PCM after launch and played from memory
/// through an always-running AVAudioEngine; until a cue's buffer is ready (or if
/// rendering failed) it falls back to live AVSpeechSynthesizer speech.
@MainActor
final class SystemSpeechEngine: SpeechEngine {
    // All lazy: creating the engine in App.init must not touch any audio API.
    private lazy var audioEngine = AVAudioEngine()
    private lazy var playerNode = AVAudioPlayerNode()
    private lazy var renderer = AVSpeechSynthesizer()  // only used for write(_:toBufferCallback:)
    private lazy var fallback = AVSpeechSynthesizer()  // only used for live speak
    private lazy var voice: AVSpeechSynthesisVoice? = SystemSpeechEngine.pickVoice()
    private var prepareStarted = false
    private var format: AVAudioFormat?  // set once the player node is connected
    private var buffers: [Cue: AVAudioPCMBuffer] = [:]

    // Status only. The buffer branch of `play` never touches it.
    private(set) var status: AudioStatus = .preparing(rendered: 0, total: Cue.allCases.count)
    var onStatusChange: (@MainActor (AudioStatus) -> Void)?
    private var failed: Set<Cue> = []
    private var timedOut = false
    /// Watchdog for a synthesizer that never sends its end-of-stream buffer.
    private static let renderTimeout: TimeInterval = 10

    /// zh-CN -> any zh voice -> nil (system default). Never crashes.
    private static func pickVoice() -> AVSpeechSynthesisVoice? {
        if let voice = AVSpeechSynthesisVoice(language: "zh-CN") { return voice }
        return AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix("zh") }
    }

    /// Call once the UI is on screen (idempotent). The audio session calls can block,
    /// so they run on a background queue; the rest continues on the main thread.
    /// Until everything is ready, presses use the live TTS fallback.
    func prepare() {
        guard !prepareStarted else { return }
        prepareStarted = true
        Self.activateSession { [weak self] in
            self?.finishPrepare()
        }
        let watchdog: @Sendable () -> Void = { [weak self] in
            MainActor.assumeIsolated {
                self?.timedOut = true
                self?.refreshStatus()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.renderTimeout) { watchdog() }
    }

    /// nonisolated so the background closure is not main-actor-isolated.
    private nonisolated static func activateSession(then completion: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playback, mode: .default, options: [])  // ignores the silent switch
                try? session.setPreferredIOBufferDuration(0.005)  // a preference; must not block activation
                try session.setActive(true)
            } catch {
                print("Audio session setup failed: \(error)")
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion() }
            }
        }
    }

    private func finishPrepare() {
        audioEngine.attach(playerNode)
        observeRestarts()
        // Keeps the fallback synthesizer warm, unless a real cue is already being spoken.
        if !fallback.isSpeaking { speakFallback("好", volume: 0) }
        render(Cue.allCases)
    }

    // MARK: Press path (synchronous, main thread)

    func stop() {
        if format != nil { playerNode.stop() }  // only once the node is connected
        if fallback.isSpeaking { fallback.stopSpeaking(at: .immediate) }
    }

    func play(_ cue: Cue) {
        if let buffer = buffers[cue], audioEngine.isRunning {
            playerNode.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            playerNode.play()
        } else {
            speakFallback(cue.spokenText, volume: 1)
            resume()  // after the cue is already on its way
        }
    }

    private func speakFallback(_ text: String, volume: Float) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.volume = volume
        fallback.speak(utterance)
    }

    // MARK: Pre-rendering (one cue at a time)

    private func render(_ cues: [Cue]) {
        guard let cue = cues.first else { return }
        let utterance = AVSpeechUtterance(string: cue.spokenText)
        utterance.voice = voice
        Self.write(utterance, with: renderer) { [weak self] samples, sampleRate in
            self?.store(samples, sampleRate: sampleRate, for: cue)
            self?.render(Array(cues.dropFirst()))
        }
    }

    /// nonisolated so the buffer callback is not main-actor-isolated: the synthesizer
    /// may call it on any thread. Samples are copied out under a lock and handed to
    /// the main actor once, when the zero-length end-of-stream buffer arrives.
    private nonisolated static func write(
        _ utterance: AVSpeechUtterance,
        with synthesizer: AVSpeechSynthesizer,
        completion: @escaping @MainActor @Sendable ([Float], Double) -> Void
    ) {
        let collector = SampleCollector()
        synthesizer.write(utterance) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength > 0 {
                collector.append(pcm)
            } else if let result = collector.finish() {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { completion(result.samples, result.sampleRate) }
                }
            }
        }
    }

    private func store(_ samples: [Float], sampleRate: Double, for cue: Cue) {
        let trimmed = Array(samples.dropFirst(PCM.leadingSilenceCount(samples)))
        guard !trimmed.isEmpty, sampleRate > 0 else {  // cue stays on the TTS fallback
            print("Pre-render failed for \(cue.rawValue); using live TTS")
            markFailed(cue)
            return
        }
        if format == nil {
            // No usable output device (e.g. headless simulator): stay on TTS rather than risk an exception.
            let output = audioEngine.outputNode.outputFormat(forBus: 0)
            guard output.sampleRate > 0, output.channelCount > 0,
                  let newFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
                print("No usable audio output for \(cue.rawValue); using live TTS")
                markFailed(cue)
                return
            }
            // Connect with the rendered format BEFORE starting the engine.
            audioEngine.connect(playerNode, to: audioEngine.mainMixerNode, format: newFormat)
            format = newFormat
            resume()
        }
        // All buffers must share the connected format; a mismatching cue stays on TTS.
        guard let format, format.sampleRate == sampleRate,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(trimmed.count)),
              let channel = buffer.floatChannelData?[0] else {
            print("Buffer rejected for \(cue.rawValue); using live TTS")
            markFailed(cue)
            return
        }
        for (index, sample) in trimmed.enumerated() { channel[index] = sample }
        buffer.frameLength = AVAudioFrameCount(trimmed.count)
        buffers[cue] = buffer
        print("Pre-rendered \(cue.rawValue): \(trimmed.count) frames at \(sampleRate) Hz")
        refreshStatus()
    }

    private func markFailed(_ cue: Cue) {
        failed.insert(cue)
        refreshStatus()
    }

    // MARK: Status (never on the buffer press path)

    private func refreshStatus() {
        let connected = format != nil
        let next = AudioStatus.derive(
            total: Cue.allCases.count, rendered: buffers.count, failed: failed.count,
            connected: connected,
            engineRunning: connected && audioEngine.isRunning,  // no lazy engine before connecting
            timedOut: timedOut
        )
        guard next != status else { return }
        status = next
        onStatusChange?(next)
    }

    // MARK: Keeping the engine alive

    /// (Re)start the engine if it is connected but not running.
    private func resume() {
        defer { refreshStatus() }  // after any restart attempt; also reflects a stopped engine
        guard format != nil, !audioEngine.isRunning else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            audioEngine.prepare()
            try audioEngine.start()
        } catch {
            print("Audio engine start failed: \(error)")
        }
    }

    private func observeRestarts() {
        let center = NotificationCenter.default
        let resumeOnMain: @Sendable () -> Void = { [weak self] in
            // Async hop: never restart the engine from inside its own notification.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.resume() }
            }
        }
        center.addObserver(forName: .AVAudioEngineConfigurationChange, object: audioEngine, queue: nil) { _ in
            resumeOnMain()
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { _ in
            resumeOnMain()
        }
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if raw == AVAudioSession.InterruptionType.ended.rawValue { resumeOnMain() }
        }
    }
}

/// Accumulates the synthesizer's callback buffers as mono Float samples.
private final class SampleCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var sampleRate: Double = 0
    private var finished = false
    private var broken = false

    func append(_ pcm: AVAudioPCMBuffer) {
        let count = Int(pcm.frameLength)
        let stride = pcm.stride
        var chunk = [Float](repeating: 0, count: count)
        // First channel only; voices may deliver Float32, Int16 or Int32.
        if let data = pcm.floatChannelData?[0] {
            for i in 0..<count { chunk[i] = data[i * stride] }
        } else if let data = pcm.int16ChannelData?[0] {
            for i in 0..<count { chunk[i] = Float(data[i * stride]) / 32768 }
        } else if let data = pcm.int32ChannelData?[0] {
            for i in 0..<count { chunk[i] = Float(data[i * stride]) / 2_147_483_648 }
        } else {
            return
        }
        lock.lock()
        defer { lock.unlock() }
        // A mid-stream format change cannot be concatenated: give up (cue stays on TTS).
        if sampleRate != 0, sampleRate != pcm.format.sampleRate { broken = true }
        sampleRate = pcm.format.sampleRate
        samples += chunk
    }

    /// Returns the collected samples the first time it is called, nil afterwards.
    func finish() -> (samples: [Float], sampleRate: Double)? {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return nil }
        finished = true
        return (broken ? [] : samples, sampleRate)
    }
}

/// Used with the `-uiTesting` launch argument and as the unit-test host: makes no sound.
@MainActor
final class SilentSpeechEngine: SpeechEngine {
    let status: AudioStatus = .silent  // honest and deterministic: never "ready", never changes
    var onStatusChange: (@MainActor (AudioStatus) -> Void)?
    func stop() {}
    func play(_ cue: Cue) {}
}
