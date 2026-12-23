import XCTest
@testable import DigBall

final class PCMTests: XCTestCase {
    func testEmptyHasNoSilence() {
        XCTAssertEqual(PCM.leadingSilenceCount([]), 0)
    }

    func testAllSilentReturnsCount() {
        XCTAssertEqual(PCM.leadingSilenceCount([0, 0.001, -0.001]), 3)
    }

    func testLoudFirstSampleReturnsZero() {
        XCTAssertEqual(PCM.leadingSilenceCount([0.5, 0, 0]), 0)
    }

    func testFindsFirstLoudSampleIncludingNegative() {
        XCTAssertEqual(PCM.leadingSilenceCount([0, 0.004, -0.3, 0.2]), 2)
    }

    func testCustomThreshold() {
        XCTAssertEqual(PCM.leadingSilenceCount([0.05, 0.2], threshold: 0.1), 1)
    }

    // MARK: Trimming (at 48 kHz a loudness window is 96 samples)

    /// 0.1 s of silence, then 0.1 s of sound.
    private func recording(level: Float = 0.5) -> [Float] {
        [Float](repeating: 0, count: 4800) + [Float](repeating: level, count: 4800)
    }

    func testTrimKeepsOneQuietWindowAndLeavesTheSoundIntact() {
        let speech = PCM.trimmed(recording(), sampleRate: 48_000)
        XCTAssertEqual(speech, Array(recording()[(4800 - 96)...]))
    }

    func testTrimIsNotFooledByASmallTick() {
        var samples = recording()
        samples[1000] = 0.02
        XCTAssertEqual(PCM.leadingSilenceCount(samples), 1000)
        XCTAssertEqual(PCM.trimmed(samples, sampleRate: 48_000).count, 4800 + 96)
    }

    func testTrimIsRelativeToTheLoudestPart() {
        // A soft consonant (3 % of the vowel) before the vowel is speech, however quiet the voice.
        for level: Float in [0.8, 0.05] {
            var samples = recording(level: level)
            for i in 3840..<4800 { samples[i] = level * 0.03 }
            XCTAssertEqual(PCM.trimmed(samples, sampleRate: 48_000).count, 4800 + 960 + 96, "\(level)")
        }
        // Noise at 0.4 % of a loud vowel is not.
        var samples = recording(level: 0.8)
        for i in 0..<4800 { samples[i] = 0.8 * 0.004 }
        XCTAssertEqual(PCM.trimmed(samples, sampleRate: 48_000).count, 4800 + 96)
    }

    func testTrimFadesInASoundThatStartsAtOnce() {
        let speech = PCM.trimmed([Float](repeating: 0.5, count: 480), sampleRate: 48_000)
        XCTAssertEqual(speech.count, 480)
        XCTAssertEqual(speech[0], 0)
        XCTAssertEqual(speech[48], 0.25, accuracy: 0.001)
        XCTAssertEqual(Array(speech[96...]), [Float](repeating: 0.5, count: 384))
    }

    func testTrimOfSilenceIsEmpty() {
        XCTAssertEqual(PCM.trimmed([], sampleRate: 48_000), [])
        XCTAssertEqual(PCM.trimmed([Float](repeating: 0.0005, count: 1000), sampleRate: 48_000), [])
    }

    // MARK: Conversion to the hardware's sample rate

    func testSameRateNeedsNoConversion() {
        XCTAssertEqual(PCM.resample([0.1, -0.2, 0.3], from: 48_000, to: 48_000), [0.1, -0.2, 0.3])
    }

    /// Both rates the hardware commonly runs at, from the rate many system voices use.
    func testClipKeepsPitchLevelAndLengthAndHasNoLeadIn() throws {
        let rate = 22_050.0
        let silence = [Float](repeating: 0, count: 2205)  // 0.1 s
        let tone = (0..<6615).map { Float(0.5 * sin(2 * Double.pi * 440 * Double($0) / rate)) }  // 0.3 s
        for outputRate in [48_000.0, 44_100.0] {
            let clip = try XCTUnwrap(PCM.clip(from: silence + tone, sampleRate: rate, outputRate: outputRate))
            XCTAssertEqual(Double(clip.count) / outputRate, 0.3, accuracy: 0.01)
            XCTAssertEqual(clip.map(abs).max() ?? 0, 0.5, accuracy: 0.05)
            let first = try XCTUnwrap(clip.firstIndex { abs($0) > 0.1 })
            XCTAssertLessThan(Double(first) / outputRate, 0.006)
            let loud = clip.filter { abs($0) > 0.1 }
            let crossings = zip(loud, loud.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
            XCTAssertEqual(Double(crossings), 2 * 440 * 0.3, accuracy: 6)
        }
    }

    func testClipNeedsSoundAndUsableRates() {
        XCTAssertNil(PCM.clip(from: [Float](repeating: 0, count: 2205), sampleRate: 22_050, outputRate: 48_000))
        XCTAssertNil(PCM.clip(from: [], sampleRate: 22_050, outputRate: 48_000))
        XCTAssertNil(PCM.clip(from: [0.5, 0.5], sampleRate: 0, outputRate: 48_000))
        XCTAssertNil(PCM.clip(from: [0.5, 0.5], sampleRate: 22_050, outputRate: 0))
    }
}
