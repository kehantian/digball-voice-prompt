import AVFoundation

/// The output as `SystemSpeechEngine` uses it. Replaced by a fake in the unit tests.
protocol CueOutput: AnyObject, Sendable {
    /// Brings the output up, or confirms that it is running. `completion` receives the sampler
    /// that is being played, or nil if the output cannot run right now. `onlyIfQuiet`: it cannot
    /// while another app is playing.
    func start(
        fromScratch: Bool, onlyIfQuiet: Bool, completion: @escaping @MainActor @Sendable (CueSampler?) -> Void
    )
    /// Stops the output and gives the audio session back, e.g. to music in another app.
    func stop()
    /// For an output that hangs and is being replaced: should it ever get going again, it must
    /// neither play along nor touch the session, which is its successor's by then.
    func abandon()
    /// Adds the recording of one cue, for the current sampler and all later ones. One that cannot
    /// be converted is left out: see `CueSampler.isInstalled`.
    func add(_ recording: Recording, slot: Int, completion: @escaping @MainActor @Sendable () -> Void)
}

/// The hardware side of playback: audio session, engine, and the source node through which the
/// engine pulls a `CueSampler`.
///
/// All of it runs on one serial queue. Activating the session or starting the engine can block
/// for hundreds of milliseconds while a Bluetooth link comes up; on the main thread that would
/// hold up the next press.
final class AudioOutput: CueOutput, @unchecked Sendable {
    private enum Failure: Error { case noOutputDevice }

    private let queue = DispatchQueue(label: "com.kehantian.digball.audio", qos: .userInitiated)
    private let slotCount: Int
    private let onEngineStopped: @Sendable () -> Void

    // Only used on `queue`. No audio object exists before the first `start`.
    private var engine: AVAudioEngine?
    private var engineObserver: NSObjectProtocol?
    private var source: AVAudioSourceNode?
    private var sampler: CueSampler?
    /// As synthesized; converted again whenever the hardware's sample rate changes.
    private var recordings: [Int: Recording] = [:]

    /// `onEngineStopped` may be called on any thread, when the engine stops by itself.
    init(slotCount: Int, onEngineStopped: @escaping @Sendable () -> Void) {
        self.slotCount = slotCount
        self.onEngineStopped = onEngineStopped
    }

    func start(
        fromScratch: Bool, onlyIfQuiet: Bool, completion: @escaping @MainActor @Sendable (CueSampler?) -> Void
    ) {
        queue.async {
            let running = self.bringUp(fromScratch: fromScratch, onlyIfQuiet: onlyIfQuiet)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(running) }
            }
        }
    }

    func stop() {
        queue.async {
            self.halt()
            do {
                try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            } catch {
                print("Audio session deactivation failed: \(error)")
            }
        }
    }

    func abandon() {
        queue.async { self.tearDown() }
    }

    func add(_ recording: Recording, slot: Int, completion: @escaping @MainActor @Sendable () -> Void) {
        queue.async {
            self.recordings[slot] = recording
            // Without a sampler (output not up yet) it is converted when there is one.
            if let sampler = self.sampler { self.install(slot, in: sampler) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion() }
            }
        }
    }

    // MARK: On `queue`

    private func bringUp(fromScratch: Bool, onlyIfQuiet: Bool) -> CueSampler? {
        var isStalled = false
        if !fromScratch, let engine, let sampler, engine.isRunning {
            // Fine, e.g. after a route change that kept the hardware format.
            if sampler.isStreaming(at: CueSampler.now()) { return sampler }
            isStalled = true  // claims to run, yet nothing pulls it: do not trust that engine again
        }
        if onlyIfQuiet, AVAudioSession.sharedInstance().isOtherAudioPlaying { return nil }
        if fromScratch || isStalled { tearDown() }
        do {
            halt()
            try activateSession()
            let engine = self.engine ?? makeEngine()
            // Without a usable device (e.g. a headless simulator) connecting could raise an exception.
            let hardware = engine.outputNode.outputFormat(forBus: 0)
            guard hardware.sampleRate > 0, hardware.channelCount > 0 else { throw Failure.noOutputDevice }
            if sampler?.sampleRate != hardware.sampleRate {
                try connectNewSampler(to: engine, sampleRate: hardware.sampleRate)
            }
            engine.prepare()
            try engine.start()  // over Bluetooth this alone can take a good part of a second
            sampler?.streamDidStart(at: CueSampler.now())
            logRoute()
            return sampler
        } catch {
            print("Audio output start failed: \(error)")
            return nil
        }
    }

    private func halt() {
        engine?.stop()
        sampler?.streamDidStop()
    }

    private func tearDown() {
        halt()
        source = nil
        engine = nil
        sampler = nil
    }

    private func activateSession() throws {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback {  // the first time, or after a media services reset
            // Output only: Bluetooth stays on A2DP, never HFP. Also ignores the silent switch.
            try session.setCategory(.playback, mode: .default, options: [])
        }
        try? session.setPreferredIOBufferDuration(0.005)  // a preference; must not block activation
        try session.setActive(true)
    }

    private func makeEngine() -> AVAudioEngine {
        let engine = AVAudioEngine()
        let center = NotificationCenter.default
        if let engineObserver { center.removeObserver(engineObserver) }
        engineObserver = center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [onEngineStopped] _ in
            onEngineStopped()
        }
        self.engine = engine
        return engine
    }

    /// Source node, mixer and hardware all run at `sampleRate`, so nothing is resampled while
    /// playing. The mixer only copies mono to all channels; the engine itself keeps the format
    /// between mixer and output up to date, because it is never set here.
    private func connectNewSampler(to engine: AVAudioEngine, sampleRate: Double) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            throw Failure.noOutputDevice
        }
        let sampler = CueSampler(slotCount: slotCount, sampleRate: sampleRate)
        for slot in recordings.keys.sorted() { install(slot, in: sampler) }

        if let source { engine.detach(source) }
        let source = AVAudioSourceNode(format: format, renderBlock: sampler.makeRenderBlock())
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        self.source = source
        self.sampler = sampler
    }

    private func install(_ slot: Int, in sampler: CueSampler) {
        guard let recording = recordings[slot],
              let clip = PCM.clip(
                from: recording.samples, sampleRate: recording.sampleRate, outputRate: sampler.sampleRate
              ) else { return }
        sampler.install(clip, in: slot)
        let cut = Double(recording.samples.count) / recording.sampleRate - Double(clip.count) / sampler.sampleRate
        print("Cue \(slot): \(recording.sampleRate) Hz -> \(sampler.sampleRate) Hz, "
            + "\(clip.count) frames, \(Int((cut * 1000).rounded())) ms of leading silence cut")
    }

    /// The figures to look at when judging latency on a device. `outputLatency` is what iOS
    /// itself reports for the route; over Bluetooth it is the part no app can remove.
    private func logRoute() {
        func ms(_ seconds: Double) -> Double { (seconds * 10_000).rounded() / 10 }
        let session = AVAudioSession.sharedInstance()
        let ports = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: "+")
        print("Audio output running: \(ports), \(session.sampleRate) Hz, "
            + "IO buffer \(ms(session.ioBufferDuration)) ms, "
            + "reported output latency \(ms(session.outputLatency)) ms")
    }
}

extension CueSampler {
    /// Called by the engine on the render thread. Made outside any actor, so that the block is
    /// not isolated to one, and capturing nothing but the sampler.
    func makeRenderBlock() -> AVAudioSourceNodeRenderBlock {
        { [self] isSilence, _, frameCount, outputData in
            // The source format is mono, hence exactly one buffer.
            guard let output = outputData.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            render(into: output, frameCount: Int(frameCount), at: CueSampler.now())
            isSilence.pointee = false  // never let anything downstream treat this stream as idle
            return noErr
        }
    }
}
