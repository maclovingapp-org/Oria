import AVFoundation
import Foundation
import OriaCore

/// Converts arbitrary PCM buffers to 16 kHz mono Float32. Not thread-safe: use from one queue.
public final class AudioResampler {
    public static let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: Double(AudioSamples.sampleRate),
        channels: 1,
        interleaved: false
    )!

    private let converter: AVAudioConverter
    private let inputFormat: AVAudioFormat

    public init?(inputFormat: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: inputFormat, to: Self.outputFormat) else { return nil }
        // Downmix by averaging channels rather than taking channel 0 only.
        converter.downmix = inputFormat.channelCount > 1
        converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        self.converter = converter
        self.inputFormat = inputFormat
    }

    /// Converts one buffer. Pass `endOfStream: true` for the final buffer to flush the resampler.
    public func convert(_ buffer: AVAudioPCMBuffer, endOfStream: Bool = false) throws -> [Float] {
        let ratio = Self.outputFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1024
        var output: [Float] = []
        output.reserveCapacity(Int(capacity))

        var consumed = false
        while true {
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: Self.outputFormat, frameCapacity: capacity) else { break }
            var conversionError: NSError?
            let status = converter.convert(to: outBuffer, error: &conversionError) { _, inputStatus in
                if consumed {
                    inputStatus.pointee = endOfStream ? .endOfStream : .noDataNow
                    return nil
                }
                consumed = true
                inputStatus.pointee = .haveData
                return buffer
            }
            if let conversionError { throw conversionError }
            if let channel = outBuffer.floatChannelData?[0], outBuffer.frameLength > 0 {
                output.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(outBuffer.frameLength)))
            }
            switch status {
            case .haveData:
                continue  // output buffer filled; drain more
            case .inputRanDry, .endOfStream, .error:
                return output
            @unknown default:
                return output
            }
        }
        return output
    }

    public func reset() {
        converter.reset()
    }
}
