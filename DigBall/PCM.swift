import AVFoundation

/// Offline sample maths: unit-testable without audio hardware, never used on the render thread.
enum PCM {
    /// Number of leading samples whose magnitude is at or below `threshold`.
    static func leadingSilenceCount(_ samples: [Float], threshold: Float = 0.005) -> Int {
        samples.firstIndex { abs($0) > threshold } ?? samples.count
    }

    /// What the sampler plays: speech at the hardware's own rate, so that nothing is resampled
    /// during playback, starting right at the first sound. nil if there is none.
    static func clip(from samples: [Float], sampleRate: Double, outputRate: Double) -> [Float]? {
        guard let converted = resample(samples, from: sampleRate, to: outputRate) else { return nil }
        // Trimmed last, so that a converter's own lead-in could not add latency either.
        let speech = trimmed(converted, sampleRate: outputRate)
        return speech.isEmpty ? nil : speech
    }

    /// Cuts the silence before the speech, which would be heard as latency. It compares the
    /// loudness of 2 ms windows with the loudest one (-40 dB), so the cut depends neither on
    /// how loud the voice is nor on a small tick in the silence. One quiet window is kept and
    /// faded in: no click, and the first consonant stays intact. Empty if there is no sound.
    static func trimmed(_ samples: [Float], sampleRate: Double) -> [Float] {
        let window = max(1, Int(sampleRate * 0.002))
        let loudness = stride(from: 0, to: samples.count, by: window).map { start -> Float in
            let end = min(start + window, samples.count)
            let energy = samples[start..<end].reduce(0) { $0 + $1 * $1 }
            return (energy / Float(end - start)).squareRoot()
        }
        let threshold = max(0.001, (loudness.max() ?? 0) * 0.01)
        let quietWindows = leadingSilenceCount(loudness, threshold: threshold)
        guard quietWindows < loudness.count else { return [] }

        var speech = Array(samples[(max(0, quietWindows - 1) * window)...])
        for i in 0..<min(window, speech.count) { speech[i] *= Float(i) / Float(window) }
        return speech
    }

    /// Mono sample-rate conversion. nil if the rates are unusable or the conversion fails.
    static func resample(_ samples: [Float], from sourceRate: Double, to targetRate: Double) -> [Float]? {
        guard sourceRate > 0, targetRate > 0 else { return nil }
        guard sourceRate != targetRate, !samples.isEmpty else { return samples }
        let expected = (Double(samples.count) * targetRate / sourceRate).rounded(.up)
        guard let sourceFormat = AVAudioFormat(standardFormatWithSampleRate: sourceRate, channels: 1),
              let targetFormat = AVAudioFormat(standardFormatWithSampleRate: targetRate, channels: 1),
              let converter = AVAudioConverter(from: sourceFormat, to: targetFormat),
              let input = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: AVAudioFrameCount(expected) + 1024),
              let inputData = input.floatChannelData?[0],
              let outputData = output.floatChannelData?[0] else { return nil }
        inputData.update(from: samples, count: samples.count)
        input.frameLength = AVAudioFrameCount(samples.count)
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue

        let source = SingleBuffer(input)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            let next = source.take()
            inputStatus.pointee = next == nil ? .endOfStream : .haveData
            return next
        }
        guard status != .error, output.frameLength > 0 else { return nil }
        return Array(UnsafeBufferPointer(start: outputData, count: Int(output.frameLength)))
    }

    /// Hands a buffer to the converter's input block exactly once.
    private final class SingleBuffer: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?
        init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }

        func take() -> AVAudioPCMBuffer? {
            defer { buffer = nil }
            return buffer
        }
    }
}
