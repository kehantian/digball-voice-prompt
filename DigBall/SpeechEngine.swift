import AVFoundation
import UIKit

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
///
/// Nothing the system leaves out may stop this for good: `OutputLifecycle` and `RenderQueue`
/// decide what to do about it, and `tick` asks them once a second.
@MainActor
final class SystemSpeechEngine: SpeechEngine {
    private let speech: SpeechSource
    private let makeOutput: (_ onEngineStopped: @escaping @Sendable () -> Void) -> CueOutput
    private let isAppActive: @MainActor () -> Bool
    private lazy var output = newOutput()
    private var prepareStarted = false
    private var warmedUp = false
    private var fallbackUsed = false  // since the last stop()

    private var lifecycle = OutputLifecycle()
    /// What the hardware is playing; a new one whenever its sample rate changes.
    private var sampler: CueSampler?

    private var rendering = RenderQueue()
    private var recordings: [Cue: Recording] = [:]
    /// Those the output has taken over: the sampler it plays contains every usable one.
    private var delivered: Set<Cue> = []

    // Status only. The sampler branch of `play` never touches it.
    private(set) var status: AudioStatus = .preparing(rendered: 0, total: Cue.allCases.count)
    var onStatusChange: (@MainActor (AudioStatus) -> Void)?

    /// Called in App.init, so nothing here touches any audio API yet. The parameters are for tests.
    init(
        speech: SpeechSource? = nil,
        makeOutput: ((_ onEngineStopped: @escaping @Sendable () -> Void) -> CueOutput)? = nil,
        isAppActive: (@MainActor () -> Bool)? = nil
    ) {
        self.speech = speech ?? SystemSpeech()
        self.makeOutput = makeOutput ?? { AudioOutput(slotCount: Cue.allCases.count, onEngineStopped: $0) }
        self.isAppActive = isAppActive ?? { UIApplication.shared.applicationState == .active }
    }

    /// Call once the UI is on screen (idempotent). Everything that can block runs on the
    /// output's own queue. Until everything is ready, presses use the live TTS fallback.
    func prepare() {
        guard !prepareStarted else { return }
        prepareStarted = true
        observeSystemAudio()
        handle(.foreground)
        scheduleTick()
    }

    // MARK: Press path (synchronous, main thread)

    func stop() {
        sampler?.stop()
        if fallbackUsed {  // a normal press never has to ask the synthesizer
            speech.stopSpeaking()
            fallbackUsed = false
        }
    }

    func play(_ cue: Cue) {
        let isLive = self.isLive
        if isLive, sampler?.trigger(cue.slot) == true { return }  // heard from the next IO cycle on
        speakFallback(cue.spokenText, volume: 1)
        if !isLive { handle(.pressWithoutStream) }  // after the cue is already on its way
    }

    /// Whether a press can be heard at once. The status goes by the same rule.
    private var isLive: Bool { lifecycle.state == .running && isStreaming }
    private var isStreaming: Bool { sampler?.isStreaming(at: CueSampler.now()) == true }

    private func speakFallback(_ text: String, volume: Float) {
        speech.speak(text, volume: volume)
        fallbackUsed = true
    }

    // MARK: Keeping the output alive

    /// Feeds the lifecycle and carries out what it decides. Ignored before `prepare`.
    func handle(_ event: OutputLifecycle.Event) {
        guard prepareStarted else { return }
        switch event {
        case .background:
            stop()  // or an unheard press would be played on return
            rendering.suspend()
        case .interruptionBegan:
            stop()
        case .mediaServicesReset:
            speech.reset()
            rendering.suspend()
        default: break
        }
        switch lifecycle.handle(event) {
        case .start(let request, let fromScratch, let onlyIfQuiet, let onNewOutput):
            if onNewOutput { replaceOutput() }
            start(request, fromScratch: fromScratch, onlyIfQuiet: onlyIfQuiet)
        case .stop:
            output.stop()
        case nil:
            break
        }
        refreshStatus()
    }

    private func start(_ request: Int, fromScratch: Bool, onlyIfQuiet: Bool) {
        let output = self.output
        output.start(fromScratch: fromScratch, onlyIfQuiet: onlyIfQuiet) { [weak self, weak output] sampler in
            guard let self, output === self.output else { return }  // too late, it has been replaced
            self.startFinished(request, sampler: sampler)
        }
    }

    private func startFinished(_ request: Int, sampler: CueSampler?) {
        if let sampler { self.sampler = sampler }
        if let delay = lifecycle.startFinished(request: request, succeeded: sampler != nil) {
            let retry: @Sendable () -> Void = { [weak self] in
                MainActor.assumeIsolated { self?.handle(.retry(request: request)) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { retry() }
        }
        rejectUnusableRecordings()
        refreshStatus()
        renderCues()
    }

    /// The output hangs in a system call, and with it everything on its queue. A new one gets a
    /// queue and audio objects of its own.
    private func replaceOutput() {
        print("Audio output does not answer; starting a new one")
        output.abandon()
        output = newOutput()
        delivered = []
        for (cue, recording) in recordings { deliver(recording, for: cue) }
    }

    private func newOutput() -> CueOutput {
        makeOutput { [weak self] in self?.post(.engineStopped) }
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

    // MARK: Once a second

    private func scheduleTick() {
        let next: @Sendable () -> Void = { [weak self] in
            MainActor.assumeIsolated {
                self?.tick()
                self?.scheduleTick()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { next() }
    }

    /// Notices whatever the system did not tell or never finished. Counting ticks instead of
    /// setting timers has the advantage that time spent suspended does not count.
    func tick() {
        let isWorking = isStreaming && delivered.count == recordings.count
        handle(.tick(isActive: isAppActive(), isWorking: isWorking))
        switch rendering.tick(quietFor: speech.quietFor) {
        case .render(let job): render(job)
        case .stopWaiting: speech.finishRendering()
        case nil: break
        }
        refreshStatus()
    }

    // MARK: Pre-rendering (one cue at a time)

    /// After the first attempt to start the output, whether it worked or not, and after each
    /// return from the background.
    private func renderCues() {
        guard lifecycle.state != .stopped else { return }  // the answer came too late
        if !warmedUp {
            warmedUp = true
            // Keeps the fallback synthesizer warm, unless a real cue is already being spoken.
            if !speech.isSpeaking { speakFallback("好", volume: 0) }
        }
        if let job = rendering.resume() { render(job) }
    }

    private func render(_ job: RenderQueue.Job) {
        speech.render(
            job.cue.spokenText, voice: job.voice, withNewSynthesizer: job.needsNewSynthesizer
        ) { [weak self] recording in
            self?.rendered(job, recording)
        }
    }

    private func rendered(_ job: RenderQueue.Job, _ recording: Recording?) {
        if let recording {
            recordings[job.cue] = recording
            deliver(recording, for: job.cue)
        }
        if let next = rendering.finish(job, succeeded: recording != nil) { render(next) }
        refreshStatus()
    }

    private func deliver(_ recording: Recording, for cue: Cue) {
        let output = self.output
        output.add(recording, slot: cue.slot) { [weak self, weak output] in
            guard let self, output === self.output else { return }
            self.delivered.insert(cue)
            self.rejectUnusableRecordings()
            self.refreshStatus()
        }
    }

    /// What the sampler lacks although the output has it cannot be converted to the hardware's
    /// sample rate. The cue would stay on live TTS for good, so make another recording.
    private func rejectUnusableRecordings() {
        guard lifecycle.state == .running, let sampler else { return }
        for cue in delivered where !sampler.isInstalled(cue.slot) {
            delivered.remove(cue)
            recordings[cue] = nil
            rendering.reject(cue)
        }
    }

    // MARK: Status (never on the sampler press path)

    private func refreshStatus() {
        // An output that runs but does not stream is as good as one that is still starting.
        let output = lifecycle.state == .running && !isStreaming ? .starting : lifecycle.state
        let next = AudioStatus.derive(
            total: Cue.allCases.count, rendered: sampler?.installedCount ?? recordings.count,
            failed: rendering.failedCount, output: output, timedOut: rendering.isLate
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

/// Used with the `-uiTesting` launch argument and as the unit-test host: makes no sound.
@MainActor
final class SilentSpeechEngine: SpeechEngine {
    let status: AudioStatus = .silent  // honest and deterministic: never "ready", never changes
    var onStatusChange: (@MainActor (AudioStatus) -> Void)?
    func stop() {}
    func play(_ cue: Cue) {}
}
