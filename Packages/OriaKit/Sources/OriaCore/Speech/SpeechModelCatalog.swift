import Foundation

/// Internal identifiers for every speech model Oria knows about.
public enum SpeechModelID: String, Codable, CaseIterable, Sendable, Identifiable {
    case parakeetV2 = "parakeet-tdt-0.6b-v2"
    case parakeetUltra = "parakeet-ultra"
    case parakeetV3 = "parakeet-tdt-0.6b-v3"
    case whisperLargeV3Turbo = "whisper-large-v3-turbo"
    case cohereTranscribe = "cohere-transcribe-2b"
    /// Cloud models: audio is sent to the provider, with the user's own API key.
    case openAITranscribe = "openai-gpt-transcribe"
    case geminiTranscribe = "gemini-3.5-transcribe"

    public var id: String { rawValue }
}

public enum SpeechEngineKind: String, Codable, Sendable {
    case parakeet
    case whisper
    case cohere
    case openAI
    case gemini

    /// Cloud engines send audio to their provider and need an API key instead of a download.
    public var isCloud: Bool { cloudProvider != nil }

    public var cloudProvider: CloudSpeechProvider? {
        switch self {
        case .openAI: .openAI
        case .gemini: .gemini
        case .parakeet, .whisper, .cohere: nil
        }
    }

    /// Generative decoders can invent text ("Thank you.") from silence; Parakeet doesn't.
    public var hallucinatesOnSilence: Bool { self != .parakeet }
}

/// User-facing description of a speech model. Friendly names hide raw model names
/// unless Advanced settings are enabled.
public struct SpeechModelDescriptor: Sendable, Hashable, Identifiable {
    public let id: SpeechModelID
    public let friendlyName: String
    public let summary: String
    public let technicalName: String
    public let engine: SpeechEngineKind
    /// Approximate download size, shown before downloading.
    public let approximateDownloadBytes: Int64
    public let languages: Languages
    /// Whether this model is offered in the standard (non-advanced) model picker.
    public let isFeatured: Bool
    public let license: String
    public let sourceURL: URL

    public enum Languages: Sendable, Hashable {
        case englishOnly
        case european25
        case multilingual
        /// Cohere Transcribe: 14 languages, chosen rather than detected.
        case cohere14
        /// Cloud models: most languages, detected automatically.
        case cloud

        public var label: String {
            switch self {
            case .englishOnly: "English"
            case .european25: "English + 24 European languages"
            case .multilingual: "99 languages"
            case .cohere14: "14 languages"
            case .cloud: "Most languages"
            }
        }
    }
}

public enum SpeechModelCatalog {
    public static let all: [SpeechModelDescriptor] = [
        SpeechModelDescriptor(
            id: .parakeetV2,
            friendlyName: "Oria Balanced",
            summary: "Recommended. Excellent English accuracy with very low latency.",
            technicalName: "NVIDIA Parakeet TDT 0.6B v2 (Core ML)",
            engine: .parakeet,
            approximateDownloadBytes: 480_000_000,
            languages: .englishOnly,
            isFeatured: true,
            license: "CC-BY-4.0",
            sourceURL: URL(string: "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml")!
        ),
        SpeechModelDescriptor(
            id: .parakeetUltra,
            friendlyName: "Oria Accurate",
            summary: "Highest accuracy, including 24 European languages. Larger download.",
            technicalName: "Parakeet Ultra (post-trained Parakeet TDT 0.6B v3, Core ML)",
            engine: .parakeet,
            approximateDownloadBytes: 650_000_000,
            languages: .european25,
            isFeatured: true,
            license: "CC-BY-4.0",
            sourceURL: URL(string: "https://huggingface.co/FluidInference/parakeet-ultra-coreml")!
        ),
        SpeechModelDescriptor(
            id: .parakeetV3,
            friendlyName: "Parakeet v3",
            summary: "Multilingual Parakeet (25 European languages).",
            technicalName: "NVIDIA Parakeet TDT 0.6B v3 (Core ML)",
            engine: .parakeet,
            approximateDownloadBytes: 500_000_000,
            languages: .european25,
            isFeatured: false,
            license: "CC-BY-4.0",
            sourceURL: URL(string: "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml")!
        ),
        SpeechModelDescriptor(
            id: .whisperLargeV3Turbo,
            friendlyName: "Whisper Multilingual",
            summary: "99 languages with automatic language detection. Slower than Parakeet.",
            technicalName: "OpenAI Whisper large-v3-turbo (WhisperKit Core ML, 626 MB)",
            engine: .whisper,
            approximateDownloadBytes: 660_000_000,
            languages: .multilingual,
            isFeatured: true,
            license: "MIT",
            sourceURL: URL(string: "https://huggingface.co/argmaxinc/whisperkit-coreml")!
        ),
        SpeechModelDescriptor(
            id: .cohereTranscribe,
            friendlyName: "Oria Global",
            summary: "Top accuracy in 14 languages, including Chinese, Japanese, Korean and Arabic.",
            technicalName: "Cohere Transcribe 2B (MLX 5-bit)",
            engine: .cohere,
            approximateDownloadBytes: 1_550_000_000,
            languages: .cohere14,
            isFeatured: true,
            license: "Apache-2.0",
            sourceURL: URL(string: "https://huggingface.co/aufklarer/Cohere-Transcribe-2B-MLX-5bit")!
        ),
        SpeechModelDescriptor(
            id: .openAITranscribe,
            friendlyName: "OpenAI",
            summary: "Cloud transcription with your OpenAI API key. Audio is sent to OpenAI.",
            technicalName: "OpenAI gpt-transcribe",
            engine: .openAI,
            approximateDownloadBytes: 0,
            languages: .cloud,
            isFeatured: true,
            license: "OpenAI API terms",
            sourceURL: URL(string: "https://platform.openai.com/api-keys")!
        ),
        SpeechModelDescriptor(
            id: .geminiTranscribe,
            friendlyName: "Google Gemini",
            summary: "Cloud transcription with your Gemini API key. Audio is sent to Google.",
            technicalName: "Gemini 3.5 Transcribe",
            engine: .gemini,
            approximateDownloadBytes: 0,
            languages: .cloud,
            isFeatured: true,
            license: "Gemini API terms",
            sourceURL: URL(string: "https://aistudio.google.com/apikey")!
        ),
    ]

    /// Models that run on this Mac (downloaded), in the order Oria falls back to them.
    public static var local: [SpeechModelDescriptor] { all.filter { !$0.engine.isCloud } }
    public static var cloud: [SpeechModelDescriptor] { all.filter { $0.engine.isCloud } }

    public static let defaultModel: SpeechModelID = .parakeetV2

    public static func descriptor(for id: SpeechModelID) -> SpeechModelDescriptor {
        all.first { $0.id == id } ?? all[0]
    }

    public static func isAvailable(_ id: SpeechModelID) -> Bool {
        all.contains { $0.id == id }
    }
}
