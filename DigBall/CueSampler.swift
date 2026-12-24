import Foundation
import Synchronization

/// Plays the pre-rendered cues on the audio render thread and keeps the stream alive in between.
///
/// Three threads use it, without any lock:
/// - the audio queue copies each cue in, once (`install`);
/// - the main thread starts and stops cues (`trigger`, `stop`), each a single atomic store;
/// - the render thread (`render`) picks up the newest command at the start of every IO cycle.
///
/// `render` only does arithmetic on memory allocated beforehand: no locks, no allocation, no
/// Objective-C, no lazily initialised statics. Its state sits behind a pointer, so Swift adds
/// no exclusivity checks either.
final class CueSampler: @unchecked Sendable {
    /// Peak of the noise under everything: 2 steps of 16-bit audio, about -89 dBFS RMS. Far too
    /// quiet to hear, but never digital silence, on which a Bluetooth link or the headphones
    /// may go to sleep and then need a moment to wake up for the next cue.
    static let keepAliveLevel: Float = 2 / 32768
    /// The stream counts as dead once nothing has pulled it for this long.
    static let timeout: UInt64 = 1_000_000_000

    /// Nanoseconds of uptime. Safe on the render thread.
    static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    let sampleRate: Double

    /// A run of samples: a whole cue, or what is left of it while it plays.
    private struct Clip {
        var start: UnsafeMutablePointer<Float>?
        var count = 0

        mutating func advance(by frames: Int) {
            if let start { self.start = start + frames }
            count -= frames
        }
    }

    private struct Playback {
        var command: UInt64 = 0
        var current = Clip()
        var fading = Clip()
        var fadeLeft = 0
        var noise: UInt32 = 0x9E37_79B9
    }

    private let slotCount: Int
    private let slots: UnsafeMutablePointer<Clip>
    private let playback: UnsafeMutablePointer<Playback>  // render thread only while the stream runs
    private let fadeFrames: Int
    private let noiseScale: Float

    /// Bit n is set once slot n may be played.
    private let installed = Atomic<UInt64>(0)
    /// Newest command: a counter in the upper 56 bits (so that the same cue twice is two
    /// commands), slot + 1 in the lower 8, or 0 there for "stop". Being a single word, it is
    /// always consistent and the last press wins.
    private let command = Atomic<UInt64>(0)
    /// When the render thread last asked for samples; 0 while no engine is running.
    private let lastRender = Atomic<UInt64>(0)

    init(slotCount: Int, sampleRate: Double) {
        precondition(slotCount > 0 && slotCount <= 64)
        self.slotCount = slotCount
        self.sampleRate = sampleRate
        fadeFrames = max(1, Int(sampleRate * 0.005))
        noiseScale = Self.keepAliveLevel / 2_147_483_648
        slots = .allocate(capacity: slotCount)
        slots.initialize(repeating: Clip(), count: slotCount)
        playback = .allocate(capacity: 1)
        playback.initialize(to: Playback())
    }

    deinit {
        for slot in 0..<slotCount { slots[slot].start?.deallocate() }
        slots.deallocate()
        playback.deallocate()
    }

    // MARK: Audio queue

    /// Copies a cue in. Only the first call per slot counts: from then on it may be playing.
    func install(_ samples: [Float], in slot: Int) {
        guard slot >= 0, slot < slotCount, slots[slot].start == nil, !samples.isEmpty else { return }
        let start = UnsafeMutablePointer<Float>.allocate(capacity: samples.count)
        start.initialize(from: samples, count: samples.count)
        slots[slot] = Clip(start: start, count: samples.count)
        installed.bitwiseOr(1 << UInt64(slot), ordering: .releasing)
    }

    /// The engine has started: presses count from now on, even if the first IO cycle is still
    /// to come.
    func streamDidStart(at now: UInt64) { lastRender.store(now, ordering: .relaxed) }

    /// After the engine has stopped, so the render thread is out of the way. A cut-off cue is
    /// dropped instead of finishing after a restart; a press nobody has rendered yet is kept.
    func streamDidStop() {
        lastRender.store(0, ordering: .relaxed)
        playback.pointee.current = Clip()
        playback.pointee.fading = Clip()
        playback.pointee.fadeLeft = 0
    }

    // MARK: Main thread

    var installedCount: Int { installed.load(ordering: .acquiring).nonzeroBitCount }

    func isInstalled(_ slot: Int) -> Bool {
        slot >= 0 && slot < slotCount && installed.load(ordering: .acquiring) & (1 << UInt64(slot)) != 0
    }

    /// Whether an engine is pulling this sampler, i.e. whether a triggered cue will be heard.
    func isStreaming(at now: UInt64) -> Bool {
        let last = lastRender.load(ordering: .relaxed)
        return last != 0 && last &+ Self.timeout > now  // `last` may be newer than `now`
    }

    /// Starts a cue with the next IO cycle, in place of whatever is playing. False if it has
    /// not been installed.
    func trigger(_ slot: Int) -> Bool {
        guard isInstalled(slot) else { return false }
        send(UInt64(slot) + 1)
        return true
    }

    func stop() { send(0) }

    private func send(_ code: UInt64) {
        // Only the main thread writes, so load + store is enough.
        let count = (command.load(ordering: .relaxed) >> 8) &+ 1
        command.store((count << 8) | code, ordering: .releasing)
    }

    // MARK: Render thread

    /// Fills `output` completely. A new command takes effect at its first frame. Generic library
    /// functions (`min`, `Float(Int32)`, ranges) are avoided: in debug builds they are calls into
    /// the Swift runtime, which may lock and allocate the first time.
    func render(into output: UnsafeMutablePointer<Float>, frameCount: Int, at now: UInt64) {
        lastRender.store(now, ordering: .relaxed)
        var state = playback.pointee

        let newest = command.load(ordering: .acquiring)
        if newest != state.command {
            state.command = newest
            if state.current.count > 0 {  // fade it out under the new cue; a hard cut would click
                state.fading = state.current
                state.fadeLeft = fadeFrames
            }
            let slot = Int(newest & 0xFF) - 1
            state.current = slot >= 0 ? slots[slot] : Clip()
        }

        var frame = 0
        while frame < frameCount {
            state.noise ^= state.noise &<< 13  // xorshift32
            state.noise ^= state.noise &>> 17
            state.noise ^= state.noise &<< 5
            output[frame] = Float(Int(Int32(bitPattern: state.noise))) * noiseScale
            frame += 1
        }

        if let samples = state.current.start {
            let count = shorter(frameCount, state.current.count)
            frame = 0
            while frame < count {
                output[frame] += samples[frame]
                frame += 1
            }
            state.current.advance(by: count)
        }

        if state.fadeLeft > 0, let samples = state.fading.start {
            let count = shorter(frameCount, shorter(state.fadeLeft, state.fading.count))
            frame = 0
            while frame < count {
                output[frame] += samples[frame] * Float(state.fadeLeft - frame) / Float(fadeFrames)
                frame += 1
            }
            state.fading.advance(by: count)
            state.fadeLeft = state.fading.count > 0 ? state.fadeLeft - count : 0
        }

        playback.pointee = state
    }
}

private func shorter(_ a: Int, _ b: Int) -> Int { a < b ? a : b }
