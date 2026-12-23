import CryptoKit
import Foundation

/// Which version of each downloaded model is installed, so Oria can tell when its publisher has
/// released a newer one. Stored as `Models/installed.json`.
public struct ModelManifest: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable {
        /// Hash of the published files (see `ModelFingerprint`).
        public var fingerprint: String
        /// Hugging Face commit the files came from, when Oria downloads by revision.
        public var revision: String?
        public var installedAt: Date
        public var lastChecked: Date?

        public init(fingerprint: String, revision: String? = nil, installedAt: Date = Date(), lastChecked: Date? = nil) {
            self.fingerprint = fingerprint
            self.revision = revision
            self.installedAt = installedAt
            self.lastChecked = lastChecked
        }
    }

    public var entries: [String: Entry] = [:]

    public init(entries: [String: Entry] = [:]) {
        self.entries = entries
    }

    public static func load(from url: URL) -> ModelManifest {
        guard let data = try? Data(contentsOf: url) else { return ModelManifest() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ModelManifest.self, from: data)) ?? ModelManifest()
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

/// A file as listed by the Hugging Face tree API.
public struct PublishedFile: Sendable, Equatable, Decodable {
    public let path: String
    public let type: String
    /// Git object ID; for large (LFS) files Oria prefers the LFS SHA-256.
    public let oid: String
    public let lfs: LFS?

    public struct LFS: Sendable, Equatable, Decodable {
        public let oid: String
    }

    public init(path: String, type: String = "file", oid: String, lfs: LFS? = nil) {
        self.path = path
        self.type = type
        self.oid = oid
        self.lfs = lfs
    }
}

/// Identifies a published model version by its files' content, ignoring documentation, so a
/// README edit doesn't trigger a re-download.
public enum ModelFingerprint {
    public static func isDocumentation(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        if name == ".gitattributes" || name.hasPrefix("readme") { return true }
        return [".md", ".png", ".jpg", ".jpeg", ".gif", ".svg"].contains { name.hasSuffix($0) }
    }

    public static func of(_ files: [PublishedFile]) -> String {
        let lines = files
            .filter { $0.type == "file" && !isDocumentation($0.path) }
            .map { "\($0.path) \($0.lfs?.oid ?? $0.oid)" }
            .sorted()
        let digest = SHA256.hash(data: Data(lines.joined(separator: "\n").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// When to look for model updates.
public enum ModelUpdateSchedule {
    /// Oria checks each downloaded model at most once a day.
    public static let interval: TimeInterval = 24 * 60 * 60

    public static func isDue(lastChecked: Date?, now: Date = Date()) -> Bool {
        guard let lastChecked else { return true }
        return now.timeIntervalSince(lastChecked) >= interval
    }
}
