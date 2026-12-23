import FluidAudio
import Foundation
import OriaCore

/// Silero voice activity detection (FluidAudio, Core ML) over 256 ms chunks.
///
/// Runs only while recording. The small model (~2 MB) is downloaded alongside the speech model.
public actor VoiceActivityDetector {
    public static let chunkSize = VadManager.chunkSize
    public static var chunkDuration: TimeInterval { Double(chunkSize) / Double(AudioSamples.sampleRate) }

    /// FluidAudio keeps the model in `<directory>/Models/<repo>/`.
    public nonisolated let directory: URL
    private var manager: VadManager?
    private var state: VadStreamState?
    private let logger = OriaLog.logger(.audio)

    public init(paths: OriaPaths = .standard) {
        directory = paths.speechModels.appendingPathComponent("VAD", isDirectory: true)
    }

    /// FluidAudio chooses the folder name under `Models/`, so look for the model file itself.
    public nonisolated var isDownloaded: Bool {
        let models = directory.appendingPathComponent("Models", isDirectory: true)
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: models.path)) ?? []
        return folders.contains { folder in
            FileManager.default.fileExists(
                atPath: models.appendingPathComponent(folder).appendingPathComponent(ModelNames.VAD.sileroVadFile).path)
        }
    }

    /// Loads the model, downloading it first if needed (and `allowDownload`).
    public func prepare(allowDownload: Bool = false) async throws {
        guard manager == nil else { return }
        guard isDownloaded || allowDownload else { throw SpeechRecognitionError.modelNotDownloaded(.parakeetV2) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        manager = try await VadManager(config: VadConfig(defaultThreshold: 0.5), modelDirectory: directory)
        logger.info("Voice activity detection ready")
    }

    public var isLoaded: Bool { manager != nil }

    /// Starts a new recording's stream state.
    public func reset() {
        state = nil
    }

    /// Speech probability for one chunk of `chunkSize` samples (shorter chunks are zero-padded).
    public func probability(of chunk: [Float]) async throws -> Float {
        guard let manager else { throw SpeechRecognitionError.modelLoadFailed("VAD not loaded") }
        var samples = chunk
        if samples.count < Self.chunkSize {
            samples.append(contentsOf: repeatElement(0, count: Self.chunkSize - samples.count))
        }
        let current: VadStreamState
        if let state {
            current = state
        } else {
            current = await manager.makeStreamState()
        }
        let result = try await manager.processStreamingChunk(samples, state: current)
        state = result.state
        return result.probability
    }

    public func unload() {
        manager = nil
        state = nil
    }
}
