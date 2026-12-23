import FluidAudio
import Foundation
import OriaCohere
@preconcurrency import WhisperKit
import OSLog
import OriaCore

/// Download state of a speech model on disk.
public enum SpeechModelInstallState: Sendable, Equatable {
    case notDownloaded
    case downloaded(sizeOnDisk: Int64)
}

public enum ModelStoreError: Error, LocalizedError, Sendable {
    case insufficientDiskSpace(required: Int64, available: Int64)
    case downloadFailed(String)
    case verificationFailed(String)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .insufficientDiskSpace(let required, let available):
            let formatter = ByteCountFormatter()
            return "Not enough disk space. The model needs \(formatter.string(fromByteCount: required)) but only \(formatter.string(fromByteCount: available)) is free."
        case .downloadFailed(let reason): return "The download failed. \(reason)"
        case .verificationFailed(let reason): return "The downloaded model is damaged and was removed. \(reason)"
        case .unsupported(let reason): return reason
        }
    }
}

/// Downloads, verifies and deletes speech models in Oria's Application Support folder.
///
/// Models are downloaded from their original Hugging Face repositories (see
/// THIRD_PARTY_NOTICES.md) — Oria does not redistribute model weights itself.
public actor SpeechModelStore {
    public nonisolated let directory: URL
    /// API keys for the cloud models, which are "installed" when their key is set.
    public nonisolated let keys: APIKeyStore
    private let paths: OriaPaths
    private let logger = OriaLog.logger(.model)

    public init(paths: OriaPaths = .standard, keys: APIKeyStore = .standard) {
        self.paths = paths
        self.directory = paths.speechModels
        self.keys = keys
    }

    public nonisolated func cohereLocation(for id: SpeechModelID) -> CohereModelLocation? {
        id == .cohereTranscribe ? CohereModelLocation(speechModelsDirectory: directory) : nil
    }

    /// The folder holding a local model's files (for its size and install date).
    public nonisolated func installedFolder(of id: SpeechModelID) -> URL? {
        if let location = location(for: id) { return location.filesDirectory }
        if let whisper = whisperLocation(for: id) { return whisper.modelFolder }
        if let cohere = cohereLocation(for: id) { return cohere.repositoryDirectory }
        return nil
    }

    public nonisolated func location(for id: SpeechModelID) -> ParakeetModelLocation? {
        ParakeetModelLocation(modelID: id, speechModelsDirectory: directory)
    }

    public nonisolated func whisperLocation(for id: SpeechModelID) -> WhisperModelLocation? {
        WhisperModelLocation(modelID: id, speechModelsDirectory: directory)
    }

    public nonisolated func installState(of id: SpeechModelID) -> SpeechModelInstallState {
        if let provider = SpeechModelCatalog.descriptor(for: id).engine.cloudProvider {
            return keys.hasKey(for: provider) ? .downloaded(sizeOnDisk: 0) : .notDownloaded
        }
        if let cohere = cohereLocation(for: id), cohere.isDownloaded {
            return .downloaded(sizeOnDisk: OriaPaths.allocatedSize(of: cohere.repositoryDirectory))
        }
        if let location = location(for: id), location.isDownloaded {
            return .downloaded(sizeOnDisk: OriaPaths.allocatedSize(of: location.filesDirectory))
        }
        if let whisper = whisperLocation(for: id), whisper.isDownloaded {
            return .downloaded(sizeOnDisk: OriaPaths.allocatedSize(of: whisper.base))
        }
        return .notDownloaded
    }

    public nonisolated func isDownloaded(_ id: SpeechModelID) -> Bool {
        if case .downloaded = installState(of: id) { return true }
        return false
    }

    /// Downloads a model if needed. `progress` receives values in 0...1 on an arbitrary queue.
    public func download(_ id: SpeechModelID, progress: @escaping @Sendable (Double) -> Void) async throws {
        if isDownloaded(id) {
            progress(1)
            return
        }
        let descriptor = SpeechModelCatalog.descriptor(for: id)
        if let provider = descriptor.engine.cloudProvider { throw SpeechRecognitionError.missingAPIKey(provider) }
        try paths.ensureDirectory(directory)
        if let available = paths.availableCapacity() {
            // Require headroom beyond the model itself for Core ML compilation caches.
            let required = descriptor.approximateDownloadBytes + 300_000_000
            if available < required {
                throw ModelStoreError.insufficientDiskSpace(required: required, available: available)
            }
        }
        if let whisper = whisperLocation(for: id) {
            try await downloadWhisper(whisper, id: id, progress: progress)
            return
        }
        if let cohere = cohereLocation(for: id) {
            logger.info("Downloading \(id.rawValue, privacy: .public)")
            do {
                let snapshot = try await CohereModelLocation.download(revision: "main", into: cohere.base, progress: progress)
                try await CohereModelLocation.verify(snapshot)
            } catch {
                try? delete(id)
                logger.error("Cohere download failed: \(error.localizedDescription, privacy: .public)")
                throw ModelStoreError.downloadFailed(error.localizedDescription)
            }
            progress(1)
            return
        }
        guard let location = location(for: id) else {
            throw ModelStoreError.unsupported("\(descriptor.friendlyName) can't be downloaded yet.")
        }

        logger.info("Downloading \(id.rawValue, privacy: .public)")
        do {
            _ = try await AsrModels.download(to: location.loadDirectory, version: location.version) { update in
                progress(min(max(update.fractionCompleted, 0), 1))
            }
        } catch {
            logger.error("Download failed for \(id.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw ModelStoreError.downloadFailed(error.localizedDescription)
        }

        try await verify(id)
        progress(1)
    }

    private func downloadWhisper(_ location: WhisperModelLocation, id: SpeechModelID, progress: @escaping @Sendable (Double) -> Void) async throws {
        logger.info("Downloading \(id.rawValue, privacy: .public)")
        do {
            _ = try await WhisperKit.download(
                variant: location.variant, downloadBase: location.base, from: WhisperModelLocation.repository
            ) { update in
                progress(min(max(update.fractionCompleted, 0), 1) * 0.95)
            }
            // Loading once fetches the tokenizer and confirms the model works; later loads are offline.
            let whisper = try await WhisperKit(location.makeConfig(download: false))
            await whisper.unloadModels()
        } catch {
            logger.error("Whisper download failed: \(error.localizedDescription, privacy: .public)")
            throw ModelStoreError.downloadFailed(error.localizedDescription)
        }
        guard location.isDownloaded else {
            try? delete(id)
            throw ModelStoreError.verificationFailed("Required files are missing.")
        }
        progress(1)
    }

    /// Confirms the model loads. A model that fails to load is deleted so it can be re-downloaded.
    public func verify(_ id: SpeechModelID) async throws {
        guard let location = location(for: id) else { return }
        guard location.isDownloaded else {
            throw ModelStoreError.verificationFailed("Required files are missing.")
        }
        do {
            _ = try await AsrModels.load(from: location.loadDirectory, version: location.version)
        } catch {
            logger.error("Verification failed for \(id.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            try? delete(id)
            throw ModelStoreError.verificationFailed(error.localizedDescription)
        }
    }

    public func delete(_ id: SpeechModelID) throws {
        if let cohere = cohereLocation(for: id) {
            if FileManager.default.fileExists(atPath: cohere.base.path) {
                try FileManager.default.removeItem(at: cohere.base)
            }
            return
        }
        if let whisper = whisperLocation(for: id) {
            if FileManager.default.fileExists(atPath: whisper.base.path) {
                try FileManager.default.removeItem(at: whisper.base)
            }
            return
        }
        guard let location = location(for: id) else { return }
        if FileManager.default.fileExists(atPath: location.filesDirectory.path) {
            try FileManager.default.removeItem(at: location.filesDirectory)
            logger.info("Deleted \(id.rawValue, privacy: .public)")
        }
    }

    // MARK: - Updates

    /// Where a local model is published, for update checks.
    public nonisolated func source(of id: SpeechModelID) -> PublishedModelSource? {
        switch id {
        case .parakeetV2: PublishedModelSource(repository: "FluidInference/parakeet-tdt-0.6b-v2-coreml")
        case .parakeetV3: PublishedModelSource(repository: "FluidInference/parakeet-tdt-0.6b-v3-coreml")
        case .parakeetUltra: PublishedModelSource(repository: "FluidInference/parakeet-ultra-coreml")
        case .whisperLargeV3Turbo:
            whisperLocation(for: id).map { PublishedModelSource(repository: WhisperModelLocation.repository, folder: $0.variant) }
        case .cohereTranscribe: PublishedModelSource(repository: CohereModelLocation.repository)
        case .openAITranscribe, .geminiTranscribe: nil
        }
    }

    /// A newer version, downloaded and verified next to the installed one.
    public struct StagedUpdate: Sendable {
        public let id: SpeechModelID
        let staged: URL
        let destination: URL
        let stagingRoot: URL
    }

    /// Downloads the latest published version of `id` into the staging folder and checks that it
    /// loads. The installed model keeps working until `commit` swaps them.
    public func stageUpdate(_ id: SpeechModelID, revision: String, progress: @escaping @Sendable (Double) -> Void) async throws -> StagedUpdate {
        let descriptor = SpeechModelCatalog.descriptor(for: id)
        let stagingRoot = paths.modelStaging.appendingPathComponent(id.rawValue, isDirectory: true)
        try? FileManager.default.removeItem(at: stagingRoot)
        try paths.ensureDirectory(stagingRoot)
        if let available = paths.availableCapacity(), available < descriptor.approximateDownloadBytes + 300_000_000 {
            throw ModelStoreError.insufficientDiskSpace(required: descriptor.approximateDownloadBytes + 300_000_000, available: available)
        }
        do {
            if let location = location(for: id) {
                let staged = stagingRoot.appendingPathComponent(location.filesDirectory.lastPathComponent, isDirectory: true)
                _ = try await AsrModels.download(to: staged, version: location.version) { update in
                    progress(min(max(update.fractionCompleted, 0), 0.99))
                }
                _ = try await AsrModels.load(from: staged, version: location.version)
                return StagedUpdate(id: id, staged: staged, destination: location.filesDirectory, stagingRoot: stagingRoot)
            }
            if let whisper = whisperLocation(for: id) {
                _ = try await WhisperKit.download(
                    variant: whisper.variant, downloadBase: stagingRoot, from: WhisperModelLocation.repository
                ) { update in
                    progress(min(max(update.fractionCompleted, 0), 0.99))
                }
                let staged = stagingRoot.appendingPathComponent("models/\(WhisperModelLocation.repository)/\(whisper.variant)", isDirectory: true)
                let check = WhisperKitConfig(
                    model: whisper.variant, modelFolder: staged.path, tokenizerFolder: whisper.tokenizerFolder,
                    verbose: false, logLevel: .error, prewarm: false, load: true, download: false)
                let loaded = try await WhisperKit(check)
                await loaded.unloadModels()
                return StagedUpdate(id: id, staged: staged, destination: whisper.modelFolder, stagingRoot: stagingRoot)
            }
            if let cohere = cohereLocation(for: id) {
                let snapshot = try await CohereModelLocation.download(revision: revision, into: stagingRoot, progress: progress)
                try await CohereModelLocation.verify(snapshot)
                let staged = stagingRoot.appendingPathComponent(cohere.repositoryDirectory.lastPathComponent, isDirectory: true)
                return StagedUpdate(id: id, staged: staged, destination: cohere.repositoryDirectory, stagingRoot: stagingRoot)
            }
        } catch {
            try? FileManager.default.removeItem(at: stagingRoot)
            logger.error("Update of \(id.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            throw ModelStoreError.downloadFailed(error.localizedDescription)
        }
        throw ModelStoreError.unsupported("\(descriptor.friendlyName) can’t be updated.")
    }

    /// Replaces the installed model with a staged update. Unload the model first.
    public func commit(_ update: StagedUpdate) throws {
        let fileManager = FileManager.default
        let backup = update.stagingRoot.appendingPathComponent("previous", isDirectory: true)
        if fileManager.fileExists(atPath: update.destination.path) {
            try fileManager.moveItem(at: update.destination, to: backup)
        }
        do {
            try fileManager.createDirectory(at: update.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.moveItem(at: update.staged, to: update.destination)
        } catch {
            // Put the working version back.
            if fileManager.fileExists(atPath: backup.path) { try? fileManager.moveItem(at: backup, to: update.destination) }
            throw error
        }
        try? fileManager.removeItem(at: update.stagingRoot)
        logger.info("Updated \(update.id.rawValue, privacy: .public)")
    }

    public func discard(_ update: StagedUpdate) {
        try? FileManager.default.removeItem(at: update.stagingRoot)
    }
}
