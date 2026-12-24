import Foundation
import OriaCore
@preconcurrency import WhisperKit

/// Where a WhisperKit model and its tokenizer live under Oria's Models/Speech folder.
public struct WhisperModelLocation: Sendable {
    public static let repository = "argmaxinc/whisperkit-coreml"

    public let variant: String
    /// Download base handed to WhisperKit (Hugging Face layout underneath).
    public let base: URL
    public let tokenizerFolder: URL

    public init?(modelID: SpeechModelID, speechModelsDirectory: URL) {
        switch modelID {
        case .whisperLargeV3Turbo: variant = "openai_whisper-large-v3-v20240930_626MB"
        default: return nil
        }
        base = speechModelsDirectory.appendingPathComponent("Whisper", isDirectory: true)
        tokenizerFolder = base.appendingPathComponent("tokenizers", isDirectory: true)
    }

    public var modelFolder: URL {
        base.appendingPathComponent("models/\(Self.repository)/\(variant)", isDirectory: true)
    }

    public var isDownloaded: Bool {
        let fileManager = FileManager.default
        let components = ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"]
        let modelsPresent = components.allSatisfy {
            fileManager.fileExists(atPath: modelFolder.appendingPathComponent($0).path)
        }
        return modelsPresent && hasTokenizer
    }

    /// WhisperKit fetches the tokenizer on first load; Oria does that at install time so later
    /// loads work offline.
    public var hasTokenizer: Bool {
        guard let enumerator = FileManager.default.enumerator(at: tokenizerFolder, includingPropertiesForKeys: nil) else {
            return false
        }
        for case let url as URL in enumerator where url.lastPathComponent == "tokenizer.json" { return true }
        return false
    }

    func makeConfig(download: Bool) -> WhisperKitConfig {
        WhisperKitConfig(
            model: variant,
            downloadBase: base,
            modelRepo: Self.repository,
            modelFolder: modelFolder.path,
            tokenizerFolder: tokenizerFolder,
            verbose: false,
            logLevel: .error,
            prewarm: false,
            load: true,
            download: download)
    }
}

/// OpenAI Whisper via WhisperKit (Core ML). Multilingual with automatic language detection.
public actor WhisperProvider: SpeechRecognitionProvider {
    public nonisolated let modelID: SpeechModelID
    private let location: WhisperModelLocation
    private var whisper: WhisperKit?
    private let logger = OriaLog.logger(.stt)

    public init(modelID: SpeechModelID, speechModelsDirectory: URL) throws {
        guard let location = WhisperModelLocation(modelID: modelID, speechModelsDirectory: speechModelsDirectory) else {
            throw SpeechRecognitionError.unsupportedEngine("\(modelID.rawValue) is not a Whisper model.")
        }
        self.modelID = modelID
        self.location = location
    }

    public var isLoaded: Bool { whisper != nil }

    public func load() async throws {
        guard whisper == nil else { return }
        guard location.isDownloaded else { throw SpeechRecognitionError.modelNotDownloaded(modelID) }
        let started = Date()
        do {
            whisper = try await WhisperKit(location.makeConfig(download: false))
            logger.info("Loaded \(self.modelID.rawValue, privacy: .public) in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s")
        } catch {
            throw SpeechRecognitionError.modelLoadFailed(error.localizedDescription)
        }
    }

    public func transcribe(_ audio: AudioSamples, options: TranscriptionOptions) async throws -> Transcript {
        if whisper == nil { try await load() }
        guard let whisper else { throw SpeechRecognitionError.modelLoadFailed("Model unavailable.") }
        guard audio.duration >= 0.15 else { throw SpeechRecognitionError.audioTooShort }

        let decodeOptions = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: options.languageCode,
            temperature: 0,
            usePrefillPrompt: options.languageCode != nil,
            detectLanguage: options.languageCode == nil,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            // Dictations can exceed Whisper's 30 s window; split on silence.
            chunkingStrategy: .vad)
        let prepared = audio.padded(toMinimumDuration: 1.0, trailingSilence: 0.2)
        let started = Date()
        do {
            let results = try await transcribeWindows(prepared.samples, with: whisper, options: decodeOptions)
            let text = results.map(\.text).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Transcript(
                text: text,
                confidence: nil,
                audioDuration: audio.duration,
                processingTime: Date().timeIntervalSince(started),
                modelID: modelID)
        } catch {
            throw SpeechRecognitionError.transcriptionFailed(error.localizedDescription)
        }
    }

    /// Splits long audio into Whisper's 30-second windows and transcribes them. WhisperKit's own version leaves
    /// out a window that fails and returns the rest as if it were complete, so words would go missing
    /// silently. This one tries a failed window once more, then throws.
    private func transcribeWindows(
        _ samples: [Float], with whisper: WhisperKit, options: DecodingOptions
    ) async throws -> [TranscriptionResult] {
        let chunker = VADAudioChunker(vad: whisper.voiceActivityDetector ?? EnergyVAD())
        let windows = try await chunker.chunkAll(
            audioArray: samples, maxChunkLength: whisper.featureExtractor.windowSamples ?? 480_000, decodeOptions: options)
        var results = await whisper.transcribeWithOptions(
            audioArrays: windows.map(\.audioSamples), decodeOptionsArray: Array(repeating: options, count: windows.count))
        try Task.checkCancellation()
        for index in results.indices {
            guard case .failure = results[index] else { continue }
            results[index] = .success(try await whisper.transcribe(audioArray: windows[index].audioSamples, decodeOptions: options))
        }
        return chunker.updateSeekOffsetsForResults(chunkedResults: results, audioChunks: windows)
    }

    public func unload() async {
        await whisper?.unloadModels()
        whisper = nil
    }
}
