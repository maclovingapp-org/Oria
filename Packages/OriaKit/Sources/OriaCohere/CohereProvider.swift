import Foundation
import HuggingFace
import MLX
import OriaCore
import OSLog

/// Where Cohere Transcribe's weights live: a Hugging Face cache under Models/Speech/Cohere.
/// There is only ever one snapshot; an update replaces the whole folder.
public struct CohereModelLocation: Sendable {
    public static let repository = "aufklarer/Cohere-Transcribe-2B-MLX-5bit"
    public static let patterns = ["*.safetensors", "*.json", "tokenizer.model"]

    /// The Hugging Face cache directory (`<base>/models--org--name/snapshots/<revision>`).
    public let base: URL

    public init(speechModelsDirectory: URL) {
        base = speechModelsDirectory.appendingPathComponent("Cohere", isDirectory: true)
    }

    public var repositoryDirectory: URL {
        base.appendingPathComponent("models--" + Self.repository.replacingOccurrences(of: "/", with: "--"), isDirectory: true)
    }

    /// The installed snapshot, if complete.
    public var snapshot: URL? {
        let snapshots = repositoryDirectory.appendingPathComponent("snapshots", isDirectory: true)
        let entries = (try? FileManager.default.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil)) ?? []
        return entries.first { Self.isComplete($0) }
    }

    public var isDownloaded: Bool { snapshot != nil }

    static func isComplete(_ directory: URL) -> Bool {
        let fileManager = FileManager.default
        let required = ["config.json", "tokenizer.model", "tokenizer_config.json"]
        guard required.allSatisfy({ fileManager.fileExists(atPath: directory.appendingPathComponent($0).path) }) else { return false }
        let files = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.contains { $0.hasSuffix(".safetensors") }
    }

    /// Downloads `revision` into a cache rooted at `base` and returns the snapshot folder.
    public static func download(
        revision: String, into base: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        guard let repo = Repo.ID(rawValue: repository) else {
            throw SpeechRecognitionError.unsupportedEngine("Unknown Cohere repository.")
        }
        let client = HubClient(cache: HubCache(cacheDirectory: base))
        let snapshot = try await client.downloadSnapshot(
            of: repo, revision: revision, matching: patterns,
            progressHandler: { @MainActor update in progress(min(max(update.fractionCompleted, 0), 0.99)) })
        guard isComplete(snapshot) else {
            throw SpeechRecognitionError.modelLoadFailed("Required files are missing.")
        }
        return snapshot
    }

    /// Loads the model once to confirm the files work.
    public static func verify(_ snapshot: URL) async throws {
        let model = try await Task.detached(priority: .utility) {
            try CohereTranscribeModel.fromDirectory(snapshot)
        }.value
        _ = model
        MLX.Memory.clearCache()
    }
}

/// Cohere Transcribe 2B on MLX (GPU). 14 languages; the language is chosen, not detected.
public actor CohereProvider: SpeechRecognitionProvider {
    public nonisolated let modelID: SpeechModelID = .cohereTranscribe
    private let location: CohereModelLocation
    private var model: CohereTranscribeModel?
    private let logger = OriaLog.logger(.stt)

    public init(speechModelsDirectory: URL) {
        location = CohereModelLocation(speechModelsDirectory: speechModelsDirectory)
    }

    public var isLoaded: Bool { model != nil }

    public func load() async throws {
        guard model == nil else { return }
        guard let snapshot = location.snapshot else { throw SpeechRecognitionError.modelNotDownloaded(modelID) }
        let started = Date()
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                let model = try CohereTranscribeModel.fromDirectory(snapshot)
                // Warm the GPU kernels so the first dictation doesn't pay for compilation.
                _ = model.transcribe(audio: [Float](repeating: 0, count: AudioSamples.sampleRate), sampleRate: AudioSamples.sampleRate, language: "en")
                return model
            }.value
            model = loaded
            logger.info("Loaded \(self.modelID.rawValue, privacy: .public) in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s")
        } catch {
            throw SpeechRecognitionError.modelLoadFailed(error.localizedDescription)
        }
    }

    public func transcribe(_ audio: AudioSamples, options: TranscriptionOptions) async throws -> Transcript {
        if model == nil { try await load() }
        guard let model else { throw SpeechRecognitionError.modelLoadFailed("Model unavailable.") }
        guard audio.duration >= 0.15 else { throw SpeechRecognitionError.audioTooShort }
        let language = DictationLanguages.cohereLanguage(chosen: options.languageCode)
        let prepared = audio.padded(toMinimumDuration: 1.0, trailingSilence: 0.2)
        let started = Date()
        let text = await Task.detached(priority: .userInitiated) {
            model.transcribe(audio: prepared.samples, sampleRate: AudioSamples.sampleRate, language: language)
        }.value
        return Transcript(
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            confidence: nil,
            audioDuration: audio.duration,
            processingTime: Date().timeIntervalSince(started),
            modelID: modelID)
    }

    public func unload() async {
        model = nil
        MLX.Memory.clearCache()
    }
}
