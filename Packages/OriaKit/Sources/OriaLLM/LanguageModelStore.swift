import CryptoKit
import Foundation
import HuggingFace
import MLXLMCommon
import OriaCore

public enum LanguageModelError: Error, LocalizedError, Sendable {
    case invalidRepository(String)
    case notDownloaded
    case insufficientDiskSpace(required: Int64, available: Int64)
    case checksumMismatch(String)
    case downloadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRepository(let id): "Unknown model repository \(id)."
        case .notDownloaded: "The AI cleanup model isn't downloaded."
        case .insufficientDiskSpace(let required, let available):
            "Not enough disk space: the model needs \(ByteCountFormatter.string(fromByteCount: required, countStyle: .file)) but \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) is free."
        case .checksumMismatch(let file): "The downloaded file \(file) is damaged and was removed. Please download again."
        case .downloadFailed(let reason): "The download failed. \(reason)"
        }
    }
}

/// Downloads, verifies and deletes local language models under Oria's Models/Language folder.
/// Weights come from their original Hugging Face repositories, at the latest published revision.
public struct LanguageModelStore: Sendable {
    public let directory: URL
    private let paths: OriaPaths

    /// Files an MLX LLM needs.
    static let patterns = ["*.safetensors", "*.json", "*.jinja", "*.txt", "*.model"]

    public init(paths: OriaPaths = .standard) {
        self.paths = paths
        self.directory = paths.languageModels
    }

    /// `<dir>/models--org--name`
    func repositoryDirectory(_ descriptor: LanguageModelDescriptor) -> URL {
        directory.appendingPathComponent("models--" + descriptor.repository.replacingOccurrences(of: "/", with: "--"))
    }

    func snapshotDirectory(_ descriptor: LanguageModelDescriptor, revision: String? = nil) -> URL {
        repositoryDirectory(descriptor).appendingPathComponent("snapshots")
            .appendingPathComponent(revision ?? installedRevision(descriptor.id) ?? descriptor.revision)
    }

    static func isComplete(_ snapshot: URL) -> Bool {
        let required = ["config.json", "tokenizer.json", "model.safetensors"]
        return required.allSatisfy { FileManager.default.fileExists(atPath: snapshot.appendingPathComponent($0).path) }
    }

    /// The revision on disk. Oria follows the publisher's latest version, so this can differ
    /// from the catalog's revision (which is only what a fresh install starts from).
    public func installedRevision(_ id: LanguageModelID) -> String? {
        let descriptor = LanguageModelCatalog.descriptor(for: id)
        let snapshots = repositoryDirectory(descriptor).appendingPathComponent("snapshots")
        if Self.isComplete(snapshots.appendingPathComponent(descriptor.revision)) { return descriptor.revision }
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: snapshots.path)) ?? []
        return entries.sorted().first { Self.isComplete(snapshots.appendingPathComponent($0)) }
    }

    public func isDownloaded(_ id: LanguageModelID) -> Bool {
        installedRevision(id) != nil
    }

    public func installedFolder(_ id: LanguageModelID) -> URL {
        repositoryDirectory(LanguageModelCatalog.descriptor(for: id))
    }

    public func sizeOnDisk(_ id: LanguageModelID) -> Int64 {
        OriaPaths.allocatedSize(of: repositoryDirectory(LanguageModelCatalog.descriptor(for: id)))
    }

    public func download(_ id: LanguageModelID, progress: @escaping @Sendable (Double) -> Void) async throws {
        let descriptor = LanguageModelCatalog.descriptor(for: id)
        if isDownloaded(id) {
            progress(1)
            return
        }
        try paths.ensureDirectory(directory)
        if let available = paths.availableCapacity() {
            let required = descriptor.approximateDownloadBytes + 200_000_000
            if available < required { throw LanguageModelError.insufficientDiskSpace(required: required, available: available) }
        }
        let downloader = HubDownloader(cacheDirectory: directory, allowNetwork: true)
        do {
            _ = try await downloader.download(
                // The publisher's latest version; `ModelUpdates` keeps it current afterwards.
                id: descriptor.repository, revision: "main", matching: Self.patterns, useLatest: false
            ) { update in
                progress(min(max(update.fractionCompleted, 0), 0.99))
            }
        } catch {
            throw LanguageModelError.downloadFailed(error.localizedDescription)
        }
        try verify(id)
        progress(1)
    }

    // MARK: - Updates

    /// Downloads `revision` into `staging` and checks every weight file's SHA-256. The installed
    /// model keeps working until `commitUpdate`.
    public func stageUpdate(_ id: LanguageModelID, revision: String, staging: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let descriptor = LanguageModelCatalog.descriptor(for: id)
        try? FileManager.default.removeItem(at: staging)
        try paths.ensureDirectory(staging)
        if let available = paths.availableCapacity(), available < descriptor.approximateDownloadBytes + 200_000_000 {
            throw LanguageModelError.insufficientDiskSpace(required: descriptor.approximateDownloadBytes + 200_000_000, available: available)
        }
        let downloader = HubDownloader(cacheDirectory: staging, allowNetwork: true)
        do {
            let snapshot = try await downloader.download(
                id: descriptor.repository, revision: revision, matching: Self.patterns, useLatest: false
            ) { update in progress(min(max(update.fractionCompleted, 0), 0.99)) }
            guard Self.isComplete(snapshot) else { throw LanguageModelError.downloadFailed("Required files are missing.") }
            try Self.verifyChecksums(in: snapshot)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    /// Replaces the installed model with the staged one. Unload Oria Writer first.
    public func commitUpdate(_ id: LanguageModelID, staging: URL) throws {
        let fileManager = FileManager.default
        let destination = installedFolder(id)
        let staged = staging.appendingPathComponent(destination.lastPathComponent, isDirectory: true)
        let backup = staging.appendingPathComponent("previous", isDirectory: true)
        if fileManager.fileExists(atPath: destination.path) { try fileManager.moveItem(at: destination, to: backup) }
        do {
            try fileManager.moveItem(at: staged, to: destination)
        } catch {
            if fileManager.fileExists(atPath: backup.path) { try? fileManager.moveItem(at: backup, to: destination) }
            throw error
        }
        try? fileManager.removeItem(at: staging)
    }

    /// Hugging Face stores large (LFS) files under their SHA-256; re-hash to detect corruption.
    public func verify(_ id: LanguageModelID) throws {
        let snapshot = snapshotDirectory(LanguageModelCatalog.descriptor(for: id))
        do {
            try Self.verifyChecksums(in: snapshot)
        } catch {
            try? delete(id)
            throw error
        }
    }

    static func verifyChecksums(in snapshot: URL) throws {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: snapshot.path)) ?? []
        for name in files where name.hasSuffix(".safetensors") {
            let blob = snapshot.appendingPathComponent(name).resolvingSymlinksInPath()
            let expected = blob.lastPathComponent
            // Only LFS blobs are named by SHA-256 (64 hex characters).
            guard expected.count == 64, expected.allSatisfy(\.isHexDigit) else { continue }
            guard try sha256(of: blob) == expected else { throw LanguageModelError.checksumMismatch(name) }
        }
    }

    public func delete(_ id: LanguageModelID) throws {
        let repository = repositoryDirectory(LanguageModelCatalog.descriptor(for: id))
        if FileManager.default.fileExists(atPath: repository.path) {
            try FileManager.default.removeItem(at: repository)
        }
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 8 * 1_048_576), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
