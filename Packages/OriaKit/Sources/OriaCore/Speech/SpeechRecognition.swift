import Foundation

/// 16 kHz mono Float32 PCM, the format every Oria speech engine consumes.
public struct AudioSamples: Sendable {
    public static let sampleRate = 16_000

    public var samples: [Float]

    public init(samples: [Float]) {
        self.samples = samples
    }

    public var duration: TimeInterval { Double(samples.count) / Double(Self.sampleRate) }
    public var isEmpty: Bool { samples.isEmpty }

    /// Root-mean-square level, useful for "no speech" checks.
    public var rms: Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples { sum += sample * sample }
        return (sum / Float(samples.count)).squareRoot()
    }

    public var peak: Float {
        samples.reduce(0) { max($0, abs($1)) }
    }

    /// Pads with silence up to `minimumDuration` so very short utterances still decode.
    public func padded(toMinimumDuration minimumDuration: TimeInterval, trailingSilence: TimeInterval = 0) -> AudioSamples {
        let minimumCount = Int(minimumDuration * Double(Self.sampleRate))
        var padded = samples
        let trailing = Int(trailingSilence * Double(Self.sampleRate))
        if trailing > 0 { padded.append(contentsOf: repeatElement(0, count: trailing)) }
        if padded.count < minimumCount {
            padded.append(contentsOf: repeatElement(0, count: minimumCount - padded.count))
        }
        return AudioSamples(samples: padded)
    }
}

public struct Transcript: Sendable, Equatable {
    public var text: String
    public var confidence: Float?
    public var audioDuration: TimeInterval
    public var processingTime: TimeInterval
    public var modelID: SpeechModelID

    public init(text: String, confidence: Float?, audioDuration: TimeInterval, processingTime: TimeInterval, modelID: SpeechModelID) {
        self.text = text
        self.confidence = confidence
        self.audioDuration = audioDuration
        self.processingTime = processingTime
        self.modelID = modelID
    }
}

public struct TranscriptionOptions: Sendable, Equatable {
    /// BCP-47 language code, or nil for automatic detection (multilingual engines only).
    public var languageCode: String?
    /// Dictionary terms. Cloud engines use them to spell names and jargon correctly.
    public var vocabulary: [String]

    public init(languageCode: String? = nil, vocabulary: [String] = []) {
        self.languageCode = languageCode
        self.vocabulary = vocabulary
    }
}

/// A local speech-to-text engine.
///
/// Implementations own their model lifecycle: `load()` is idempotent and keeps the model warm
/// until `unload()`. The dictation pipeline never loads a model on the hot path if it can avoid it.
public protocol SpeechRecognitionProvider: Actor {
    nonisolated var modelID: SpeechModelID { get }
    var isLoaded: Bool { get }
    func load() async throws
    func transcribe(_ audio: AudioSamples, options: TranscriptionOptions) async throws -> Transcript
    func unload() async
}

public enum SpeechRecognitionError: Error, LocalizedError, Sendable, Equatable {
    case modelNotDownloaded(SpeechModelID)
    case modelLoadFailed(String)
    case audioTooShort
    case noSpeechDetected
    case transcriptionFailed(String)
    case unsupportedEngine(String)
    case missingAPIKey(CloudSpeechProvider)
    case cloudUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotDownloaded(let id):
            "The \(SpeechModelCatalog.descriptor(for: id).friendlyName) speech model isn't downloaded yet."
        case .modelLoadFailed(let reason): "The speech model couldn't be loaded. \(reason)"
        case .audioTooShort: "The recording was too short."
        case .noSpeechDetected: "No speech detected."
        case .transcriptionFailed(let reason): "Transcription failed. \(reason)"
        case .unsupportedEngine(let reason): reason
        case .missingAPIKey(let provider): "Add your \(provider.displayName) API key in Settings › Models."
        case .cloudUnavailable(let reason): reason
        }
    }
}
