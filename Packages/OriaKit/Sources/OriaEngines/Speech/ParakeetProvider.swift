@preconcurrency import CoreML
import FluidAudio
import Foundation
import OSLog
import OriaCore

/// NVIDIA Parakeet TDT via FluidAudio (Core ML, Apple Neural Engine).
public actor ParakeetProvider: SpeechRecognitionProvider {
    public nonisolated let modelID: SpeechModelID
    private let location: ParakeetModelLocation
    private var manager: AsrManager?
    private let logger = Logger(subsystem: OriaLog.subsystem, category: OriaLog.Category.stt.rawValue)

    /// Parakeet needs at least ~1 s of audio to decode reliably; short clips are padded with silence.
    static let minimumDecodeDuration: TimeInterval = 1.0
    /// A short silence tail keeps the final word from being clipped when the user releases early.
    static let trailingSilence: TimeInterval = 0.25

    public init(modelID: SpeechModelID, speechModelsDirectory: URL) throws {
        guard let location = ParakeetModelLocation(modelID: modelID, speechModelsDirectory: speechModelsDirectory) else {
            throw SpeechRecognitionError.unsupportedEngine("\(modelID.rawValue) is not a Parakeet model.")
        }
        self.modelID = modelID
        self.location = location
    }

    public var isLoaded: Bool { manager != nil }

    public func load() async throws {
        guard manager == nil else { return }
        guard location.isDownloaded else { throw SpeechRecognitionError.modelNotDownloaded(modelID) }
        let started = Date()
        do {
            let models = try await AsrModels.load(from: location.loadDirectory, version: location.version)
            let asr = AsrManager(config: .default)
            try await asr.loadModels(models)
            manager = asr
            // Prime the Neural Engine so the first real dictation doesn't pay for graph setup.
            var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
            _ = try? await asr.transcribe([Float](repeating: 0, count: AudioSamples.sampleRate), decoderState: &state)
            logger.info("Loaded \(self.modelID.rawValue, privacy: .public) in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s")
        } catch {
            logger.error("Failed to load \(self.modelID.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw SpeechRecognitionError.modelLoadFailed(error.localizedDescription)
        }
    }

    public func transcribe(_ audio: AudioSamples, options: TranscriptionOptions) async throws -> Transcript {
        if manager == nil { try await load() }
        guard let manager else { throw SpeechRecognitionError.modelLoadFailed("Model unavailable.") }
        guard audio.duration >= 0.15 else { throw SpeechRecognitionError.audioTooShort }

        let prepared = audio.padded(toMinimumDuration: Self.minimumDecodeDuration, trailingSilence: Self.trailingSilence)
        let started = Date()
        do {
            var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
            let result = try await manager.transcribe(prepared.samples, decoderState: &state)
            return Transcript(
                text: result.text.trimmingCharacters(in: .whitespacesAndNewlines),
                confidence: result.confidence,
                audioDuration: audio.duration,
                processingTime: Date().timeIntervalSince(started),
                modelID: modelID
            )
        } catch {
            throw SpeechRecognitionError.transcriptionFailed(error.localizedDescription)
        }
    }

    public func unload() async {
        await manager?.cleanup()
        manager = nil
    }
}

/// Where a Parakeet model lives on disk and how FluidAudio refers to it.
public struct ParakeetModelLocation: Sendable {
    public let version: AsrModelVersion
    /// Directory handed to FluidAudio. FluidAudio stores files in a sibling named after the repo.
    public let loadDirectory: URL
    /// The directory that actually contains the model files.
    public let filesDirectory: URL

    public init?(modelID: SpeechModelID, speechModelsDirectory: URL) {
        let version: AsrModelVersion
        switch modelID {
        case .parakeetV2: version = .v2
        case .parakeetV3: version = .v3
        case .parakeetUltra: version = .ultra
        case .whisperLargeV3Turbo, .cohereTranscribe, .openAITranscribe, .geminiTranscribe: return nil
        }
        self.version = version
        let folderName = AsrModels.defaultCacheDirectory(for: version).lastPathComponent
        self.filesDirectory = speechModelsDirectory.appendingPathComponent(folderName, isDirectory: true)
        self.loadDirectory = filesDirectory
    }

    public var isDownloaded: Bool {
        AsrModels.modelsExist(at: loadDirectory, version: version)
    }
}
