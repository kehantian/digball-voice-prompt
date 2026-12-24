import AVFoundation
import XCTest
@testable import DigBall

/// Calls the render code the way the audio hardware would, one IO cycle at a time: no engine,
/// no session, no device.
final class CueSamplerTests: XCTestCase {
    private let cycle = 240  // 5 ms at 48 kHz, which is also how long a fade-out takes
    private let second: UInt64 = 1_000_000_000

    private func makeSampler(_ cues: [Int: [Float]] = [:]) -> CueSampler {
        let sampler = CueSampler(slotCount: 5, sampleRate: 48_000)
        for (slot, samples) in cues { sampler.install(samples, in: slot) }
        return sampler
    }

    private func level(_ value: Float, frames: Int) -> [Float] { [Float](repeating: value, count: frames) }

    /// Prefilled with NaN, so that a frame left unwritten fails every comparison.
    private func render(_ sampler: CueSampler, frames: Int = 240, at now: UInt64 = 1) -> [Float] {
        var output = [Float](repeating: .nan, count: frames)
        output.withUnsafeMutableBufferPointer {
            sampler.render(into: $0.baseAddress!, frameCount: frames, at: now)
        }
        return output
    }

    /// Equal except for the keep-alive noise.
    private func assertEqual(
        _ output: [Float], _ expected: [Float], file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(output.count, expected.count, file: file, line: line)
        let wrong = zip(output, expected).enumerated().first { !(abs($1.0 - $1.1) < 0.0002) }
        XCTAssertNil(wrong, "first difference (frame, (output, expected))", file: file, line: line)
    }

    // MARK: Keeping the stream alive

    func testIdleStreamIsInaudibleButNeverDigitalSilence() {
        XCTAssertLessThan(CueSampler.keepAliveLevel, 0.0001)  // below -80 dBFS even at its peak
        let sampler = makeSampler()
        for _ in 0..<200 {
            let output = render(sampler)
            XCTAssertTrue(output.allSatisfy { abs($0) <= CueSampler.keepAliveLevel })
            // Still there in 16-bit audio, which is what a Bluetooth codec may be fed with.
            XCTAssertTrue(output.contains { ($0 * 32768).rounded() != 0 })
        }
    }

    func testStreamStaysAliveAfterACueAndAfterStop() {
        let sampler = makeSampler([0: level(0.5, frames: 100)])
        XCTAssertTrue(sampler.trigger(0))
        _ = render(sampler)
        sampler.stop()
        _ = render(sampler)
        XCTAssertTrue(render(sampler).contains { ($0 * 32768).rounded() != 0 })
    }

    // MARK: Triggering

    func testCueStartsAtTheFirstFrameOfTheNextCycle() {
        let cue = (0..<240).map { Float($0 + 1) / 240 }
        let sampler = makeSampler([1: cue])
        assertEqual(render(sampler), level(0, frames: cycle))
        XCTAssertTrue(sampler.trigger(1))
        assertEqual(render(sampler), cue)
    }

    func testCueRunsAcrossCyclesOfAnyLengthAndEnds() {
        let cue = (0..<600).map { Float($0 + 1) / 600 }
        let sampler = makeSampler([0: cue])
        XCTAssertTrue(sampler.trigger(0))
        let output = render(sampler, frames: 240) + render(sampler, frames: 7) + render(sampler, frames: 512)
        assertEqual(output, cue + level(0, frames: 159))
        assertEqual(render(sampler), level(0, frames: cycle))  // once, not in a loop
    }

    func testSameCueAgainStartsOver() {
        let cue = (0..<480).map { Float($0 + 1) / 960 }
        let sampler = makeSampler([0: cue])
        XCTAssertTrue(sampler.trigger(0))
        _ = render(sampler)
        XCTAssertTrue(sampler.trigger(0))
        let output = render(sampler)
        // The old run fades from full volume to nothing under the new one.
        let fading = (0..<240).map { cue[240 + $0] * Float(240 - $0) / 240 }
        assertEqual(output, zip(cue, fading).map { $0 + $1 })
        assertEqual(render(sampler), Array(cue[240...]))
    }

    func testNewCueStartsAtOnceWhileTheOldOneFadesOut() {
        let sampler = makeSampler([0: level(0.5, frames: 4800), 1: level(0.25, frames: 4800)])
        XCTAssertTrue(sampler.trigger(0))
        _ = render(sampler)
        sampler.stop()  // as CuePlayer does for every press: stop, then play
        XCTAssertTrue(sampler.trigger(1))
        let output = render(sampler)
        XCTAssertEqual(output[0], 0.75, accuracy: 0.001)
        XCTAssertEqual(output[120], 0.5, accuracy: 0.001)
        assertEqual(render(sampler), level(0.25, frames: cycle))
    }

    func testStopFadesOutWithoutAClick() {
        let sampler = makeSampler([0: level(0.5, frames: 4800)])
        XCTAssertTrue(sampler.trigger(0))
        let before = render(sampler)
        sampler.stop()
        let output = [before[239]] + render(sampler, frames: 100) + render(sampler, frames: 140)
        for (previous, next) in zip(output, output.dropFirst()) {
            XCTAssertEqual(previous, next, accuracy: 0.003)  // no jump, not even between cycles
        }
        assertEqual(render(sampler), level(0, frames: cycle))
    }

    func testFadeOutOfACueThatIsAboutToEnd() {
        let sampler = makeSampler([0: level(0.5, frames: 250)])
        XCTAssertTrue(sampler.trigger(0))
        _ = render(sampler)
        sampler.stop()
        let output = render(sampler)
        XCTAssertEqual(output[0], 0.5, accuracy: 0.001)
        assertEqual(Array(output[10...]), level(0, frames: 230))
        assertEqual(render(sampler), level(0, frames: cycle))
    }

    func testLastPressWithinOneCycleWins() {
        let sampler = makeSampler([0: level(0.5, frames: 480), 1: level(0.25, frames: 480)])
        XCTAssertTrue(sampler.trigger(0))
        XCTAssertTrue(sampler.trigger(1))
        assertEqual(render(sampler), level(0.25, frames: cycle))
    }

    // MARK: Installing

    func testCueIsRefusedUntilItIsInstalled() {
        let sampler = makeSampler([0: [0.5]])
        XCTAssertFalse(sampler.trigger(1))
        XCTAssertFalse(sampler.trigger(-1))
        XCTAssertFalse(sampler.trigger(5))
        XCTAssertEqual((-1...5).filter(sampler.isInstalled), [0])
        assertEqual(render(sampler), level(0, frames: cycle))

        sampler.install(level(0.25, frames: 240), in: 1)  // while the stream is running
        XCTAssertEqual(sampler.installedCount, 2)
        XCTAssertEqual((-1...5).filter(sampler.isInstalled), [0, 1])
        XCTAssertTrue(sampler.trigger(1))
        assertEqual(render(sampler), level(0.25, frames: cycle))
    }

    func testASlotIsNeverOverwritten() {
        let sampler = makeSampler([0: level(0.5, frames: 240)])
        sampler.install(level(0.25, frames: 240), in: 0)
        sampler.install([], in: 1)
        sampler.install([0.5], in: 5)
        XCTAssertEqual(sampler.installedCount, 1)
        XCTAssertTrue(sampler.trigger(0))
        assertEqual(render(sampler), level(0.5, frames: cycle))
    }

    // MARK: Is anybody listening?

    func testIsStreamingOnlyWhileTheHardwarePulls() {
        let sampler = makeSampler()
        XCTAssertFalse(sampler.isStreaming(at: 100 * second))  // never started

        sampler.streamDidStart(at: 100 * second)
        XCTAssertTrue(sampler.isStreaming(at: 100 * second))

        _ = render(sampler, at: 200 * second)
        XCTAssertTrue(sampler.isStreaming(at: 200 * second + second / 2))
        // The render thread may be a moment ahead of the time the press looked at the clock.
        XCTAssertTrue(sampler.isStreaming(at: 200 * second - 1))
        XCTAssertFalse(sampler.isStreaming(at: 202 * second))  // stalled

        _ = render(sampler, at: 300 * second)
        sampler.streamDidStop()
        XCTAssertFalse(sampler.isStreaming(at: 300 * second))
    }

    func testRestartDropsTheRestOfACueButPlaysAnUnheardPress() {
        let sampler = makeSampler([0: level(0.5, frames: 4800), 1: level(0.25, frames: 240)])
        XCTAssertTrue(sampler.trigger(0))
        _ = render(sampler)
        sampler.streamDidStop()
        assertEqual(render(sampler), level(0, frames: cycle))

        XCTAssertTrue(sampler.trigger(1))  // the hardware went away before it could play this
        sampler.streamDidStop()
        assertEqual(render(sampler), level(0.25, frames: cycle))
    }

    // MARK: The block given to AVAudioSourceNode

    func testRenderBlockFillsTheHardwareBuffer() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 240))
        buffer.frameLength = 240
        let sampler = makeSampler([2: level(0.5, frames: 480)])
        XCTAssertTrue(sampler.trigger(2))

        let block = sampler.makeRenderBlock()
        var isSilence = ObjCBool(true)
        var time = AudioTimeStamp()
        XCTAssertEqual(block(&isSilence, &time, 240, buffer.mutableAudioBufferList), noErr)

        XCTAssertFalse(isSilence.boolValue)
        let data = try XCTUnwrap(buffer.floatChannelData)[0]
        assertEqual(Array(UnsafeBufferPointer(start: data, count: 240)), level(0.5, frames: cycle))
        XCTAssertTrue(sampler.isStreaming(at: CueSampler.now()))
    }
}
