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

/// Real engine. Each cue is rendered once to PCM after launch and played from memory by a
/// `CueSampler` that the audio hardware pulls without a break for as long as the app is on
/// screen. While that stream is down, or a cue has not been rendered (yet), a press falls back
/// to live AVSpeechSynthesizer speech.
@MainActor
final class SystemSpeechEngine: SpeechEngine {
    // All lazy: creating the engine in App.init must not touch any audio API.
    private lazy var output = AudioOutput(slotCount: Cue.allCases.count) { [weak self] in
        self?.post(.engineStopped)
    }
    private lazy var renderer = AVSpeechSynthesizer()  // only used for write(_:toBufferCallback:)
    private lazy var fallback = AVSpeechSynthesizer()  // only used for live speak
    private lazy var voice: AVSpeechSynthesisVoice? = SystemSpeechEngine.pickVoice()
    private var prepareStarted = false
    private var renderStarted = false
    private var fallbackUsed = false  // since the last stop()

    private var lifecycle = OutputLifecycle()
    /// What the hardware is playing; a new one whenever its sample rate changes.
    private var sampler: CueSampler?

    // Status only. The sampler branch of `play` never touches it.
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

    /// Call once the UI is on screen (idempotent). Everything that can block runs on the
    /// output's own queue. Until everything is ready, presses use the live TTS fallback.
    func prepare() {
        guard !prepareStarted else { return }
        prepareStarted = true
        observeSystemAudio()
        handle(.foreground)
        let watchdog: @Sendable () -> Void = { [weak self] in
            MainActor.assumeIsolated {
                self?.timedOut = true
                self?.refreshStatus()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.renderTimeout) { watchdog() }
    }

    // MARK: Press path (synchronous, main thread)

    func stop() {
        sampler?.stop()
        if fallbackUsed {  // a normal press never has to ask the synthesizer
            fallback.stopSpeaking(at: .immediate)
            fallbackUsed = false
        }
    }

    func play(_ cue: Cue) {
        let isStreaming = lifecycle.state == .running && sampler?.isStreaming(at: CueSampler.now()) == true
        if isStreaming, sampler?.trigger(cue.slot) == true { return }  // heard from the next IO cycle on
        speakFallback(cue.spokenText, volume: 1)
        if !isStreaming { handle(.pressWithoutStream) }  // after the cue is already on its way
    }

    private func speakFallback(_ text: String, volume: Float) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.volume = volume
        fallback.speak(utterance)
        fallbackUsed = true
    }

    // MARK: Keeping the output alive

    /// Feeds the lifecycle and carries out what it decides. Ignored before `prepare`.
    func handle(_ event: OutputLifecycle.Event) {
        guard prepareStarted else { return }
        switch event {
        case .background, .interruptionBegan: stop()  // or an unheard press would be played on return
        case .mediaServicesReset: fallback = AVSpeechSynthesizer()
        default: break
        }
        switch lifecycle.handle(event) {
        case .start(let request, let fromScratch):
            output.start(fromScratch: fromScratch) { [weak self] sampler in
                self?.startFinished(request, sampler: sampler)
            }
        case .stop:
            output.stop()
        case nil:
            break
        }
        refreshStatus()
    }

    private func startFinished(_ request: Int, sampler: CueSampler?) {
        if let sampler { self.sampler = sampler }
        if let delay = lifecycle.startFinished(request: request, succeeded: sampler != nil) {
            let retry: @Sendable () -> Void = { [weak self] in
                MainActor.assumeIsolated { self?.handle(.retry(request: request)) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { retry() }
        }
        refreshStatus()
        renderCues()
    }

    /// For notifications, which arrive on any thread. Handled after the notification has
    /// returned: the engine must not be touched from inside its own.
    private nonisolated func post(_ event: OutputLifecycle.Event) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.handle(event) }
        }
    }

    private func observeSystemAudio() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.post(.routeChanged)
        }
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] note in
            if let event = OutputLifecycle.Event(interruption: note.userInfo) { self?.post(event) }
        }
        center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil
        ) { [weak self] _ in
            self?.post(.mediaServicesReset)
        }
    }

    // MARK: Pre-rendering (one cue at a time)

    /// Once, after the first attempt to start the output, whether it worked or not.
    private func renderCues() {
        guard !renderStarted else { return }
        renderStarted = true
        // Keeps the fallback synthesizer warm, unless a real cue is already being spoken.
        if !fallback.isSpeaking { speakFallback("好", volume: 0) }
        render(Cue.allCases)
    }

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
        output.add(samples, sampleRate: sampleRate, slot: cue.slot) { [weak self] added in
            if !added {  // cue stays on the TTS fallback
                print("Pre-render failed for \(cue.rawValue); using live TTS")
                self?.failed.insert(cue)
            }
            self?.refreshStatus()
        }
    }

    // MARK: Status (never on the sampler press path)

    private func refreshStatus() {
        let next = AudioStatus.derive(
            total: Cue.allCases.count, rendered: sampler?.installedCount ?? 0, failed: failed.count,
            output: lifecycle.state, timedOut: timedOut
        )
        guard next != status else { return }
        status = next
        onStatusChange?(next)
    }
}

private extension Cue {
    /// Index of the cue in the sampler.
    var slot: Int { Cue.allCases.firstIndex(of: self)! }
}

extension OutputLifecycle.Event {
    /// From the `userInfo` of an `AVAudioSession.interruptionNotification`.
    init?(interruption userInfo: [AnyHashable: Any]?) {
        switch userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt {
        case AVAudioSession.InterruptionType.ended.rawValue:
            self = .interruptionEnded
        case AVAudioSession.InterruptionType.began.rawValue:
            // Lost headphones are nothing to wait out: carry on with the new route at once.
            let reason = userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
            let lostRoute = AVAudioSession.InterruptionReason.routeDisconnected.rawValue
            self = reason == lostRoute ? .engineStopped : .interruptionBegan
        default:
            return nil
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
