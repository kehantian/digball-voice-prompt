import AVFoundation
import XCTest
@testable import DigBall

/// Feeds the collector what a synthesizer might send. Needs no synthesizer and no audio hardware.
final class SampleCollectorTests: XCTestCase {
    /// The answers a collector has given: must be exactly one in the end.
    private final class Answers: @unchecked Sendable { var all: [Recording?] = [] }

    private func makeCollector() -> (SampleCollector, Answers) {
        let answers = Answers()
        return (SampleCollector { answers.all.append($0) }, answers)
    }

    private func buffer(
        _ level: Double, frames: Int = 480, rate: Double = 22_050, format: AVAudioCommonFormat = .pcmFormatFloat32
    ) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(
            AVAudioFormat(commonFormat: format, sampleRate: rate, channels: 1, interleaved: false)
        )
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
        buffer.frameLength = AVAudioFrameCount(frames)
        for frame in 0..<frames {
            buffer.floatChannelData?[0][frame] = Float(level)
            buffer.int16ChannelData?[0][frame] = Int16(level * 32768)
            buffer.int32ChannelData?[0][frame] = Int32(level * 2_147_483_648)
        }
        return buffer
    }

    private func end() throws -> AVAudioPCMBuffer { try buffer(0, frames: 0) }

    func testCompletesAtTheEndBufferWithAllSamples() throws {
        let (collector, answers) = makeCollector()
        collector.receive(try buffer(0.5))
        collector.receive(try buffer(0.25, frames: 100))
        XCTAssertEqual(answers.all.count, 0)
        collector.receive(try end())
        let samples = [Float](repeating: 0.5, count: 480) + [Float](repeating: 0.25, count: 100)
        XCTAssertEqual(answers.all, [Recording(samples: samples, sampleRate: 22_050)])
    }

    func testIntegerVoices() throws {
        for format in [AVAudioCommonFormat.pcmFormatInt16, .pcmFormatInt32] {
            let (collector, answers) = makeCollector()
            collector.receive(try buffer(-0.5, format: format))
            collector.receive(try end())
            XCTAssertEqual(answers.all.first??.samples, [Float](repeating: -0.5, count: 480))
        }
    }

    /// Used to count as an empty recording, and the cue as failed for good.
    func testEmptyBufferBeforeTheAudioIsNotTheEnd() throws {
        let (collector, answers) = makeCollector()
        collector.receive(try end())
        XCTAssertEqual(answers.all.count, 0)
        collector.receive(try buffer(0.5))
        collector.receive(try end())
        XCTAssertEqual(answers.all.first??.samples.count, 480)
    }

    func testAnswersOnlyOnce() throws {
        let (collector, answers) = makeCollector()
        collector.receive(try buffer(0.5))
        collector.receive(try end())
        collector.receive(try end())
        collector.receive(try buffer(0.5))
        collector.receive(try end())
        collector.finish()
        XCTAssertEqual(answers.all.count, 1)
        XCTAssertEqual(answers.all.first??.samples.count, 480)
    }

    /// For the synthesizer that never says it is done: the audio is there, so use it.
    func testFinishTakesWhatHasArrived() throws {
        let (collector, answers) = makeCollector()
        collector.receive(try buffer(0.5))
        collector.finish()
        XCTAssertEqual(answers.all.first??.samples.count, 480)
    }

    func testNothingUsableIsNoRecording() throws {
        let useless: [[AVAudioPCMBuffer]] = [
            [],
            [try end()],
            [try buffer(0)],  // silence
            [try buffer(0.5, format: .pcmFormatFloat64)],  // samples in a format no voice is known to use
            [try buffer(0.5), try buffer(0.5, rate: 24_000)],  // cannot be joined
        ]
        for (index, buffers) in useless.enumerated() {
            let (collector, answers) = makeCollector()
            buffers.forEach(collector.receive)
            collector.receive(try end())
            collector.finish()
            XCTAssertEqual(answers.all, [nil], "\(index)")
        }
    }

    func testEveryBufferIsASignOfLife() throws {
        for buffer in [try end(), try buffer(0.5), try buffer(0.5, format: .pcmFormatFloat64)] {
            let (collector, _) = makeCollector()
            XCTAssertNil(collector.quietFor)
            collector.receive(buffer)
            XCTAssertLessThan(try XCTUnwrap(collector.quietFor), 5)
        }
    }
}

final class VoiceTests: XCTestCase {
    private let voices = [
        (identifier: "com.apple.eloquence.zh-CN.Eddy", language: "zh-CN"),
        (identifier: "com.apple.voice.compact.zh-HK.Sinji", language: "zh-HK"),
        (identifier: "com.apple.ttsbundle.siri_Yu-shu_zh-CN_compact", language: "zh-CN"),
        (identifier: "com.apple.voice.compact.zh-TW.Meijia", language: "zh-TW"),
        (identifier: "com.apple.voice.compact.en-US.Samantha", language: "en-US"),
        (identifier: "com.apple.voice.compact.zh-CN.Tingting", language: "zh-CN"),
    ]

    /// For when the preferred voice cannot be rendered. Whatever is picked must speak Mandarin.
    func testAlternativesAreNaturalMandarinVoicesFirst() {
        XCTAssertEqual(
            SystemSpeech.alternatives(to: "com.apple.ttsbundle.siri_Yu-shu_zh-CN_compact", among: voices),
            ["com.apple.voice.compact.zh-CN.Tingting", "com.apple.voice.compact.zh-TW.Meijia"]
        )
        XCTAssertEqual(
            SystemSpeech.alternatives(to: "com.apple.voice.compact.zh-CN.Tingting", among: voices),
            ["com.apple.voice.compact.zh-TW.Meijia", "com.apple.eloquence.zh-CN.Eddy"]
        )
        XCTAssertEqual(SystemSpeech.alternatives(to: nil, among: [voices[1], voices[4]]), [])
    }
}
