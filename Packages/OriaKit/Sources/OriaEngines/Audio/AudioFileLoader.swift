import AVFoundation
import Foundation
import OriaCore

/// Decodes any audio file AVFoundation understands into 16 kHz mono Float32 samples.
public enum AudioFileLoader {
    public enum LoadError: Error, LocalizedError {
        case unreadable(String)

        public var errorDescription: String? {
            switch self {
            case .unreadable(let reason): "Couldn't read audio file: \(reason)"
            }
        }
    }

    public static func load(_ url: URL) throws -> AudioSamples {
        let file = try AVAudioFile(forReading: url)
        let inputFormat = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw LoadError.unreadable("buffer allocation failed")
        }
        try file.read(into: buffer)
        let converter = AudioResampler(inputFormat: inputFormat)
        guard let converter else { throw LoadError.unreadable("unsupported format \(inputFormat)") }
        return AudioSamples(samples: try converter.convert(buffer, endOfStream: true))
    }
}
