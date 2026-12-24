import Foundation

/// Every location Oria writes to. All data lives under `~/Library/Application Support/Oria`.
public struct OriaPaths: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// The standard per-user location.
    public static var standard: OriaPaths {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return OriaPaths(root: base.appendingPathComponent("Oria", isDirectory: true))
    }

    public var models: URL { root.appendingPathComponent("Models", isDirectory: true) }
    public var speechModels: URL { models.appendingPathComponent("Speech", isDirectory: true) }
    public var languageModels: URL { models.appendingPathComponent("Language", isDirectory: true) }
    /// Records the installed version of each model (`ModelManifest`).
    public var modelManifest: URL { models.appendingPathComponent("installed.json") }
    /// Updates download here and replace the installed model only once they verify.
    public var modelStaging: URL { models.appendingPathComponent(".staging", isDirectory: true) }
    public var historyDatabase: URL { root.appendingPathComponent("History.sqlite") }
    public var recordings: URL { root.appendingPathComponent("Recordings", isDirectory: true) }
    public var vocabulary: URL { root.appendingPathComponent("Vocabulary.json") }
    public var snippets: URL { root.appendingPathComponent("Snippets.json") }

    @discardableResult
    public func ensureDirectory(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Free space on the volume holding Oria's data, for pre-download checks.
    public func availableCapacity() -> Int64? {
        let probe = FileManager.default.fileExists(atPath: root.path) ? root : root.deletingLastPathComponent()
        let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// Renames a data file that couldn't be read to `<name>.unreadable-<timestamp>.<ext>` next
    /// to it, so the next save can't overwrite (and lose) its contents. Returns the new location.
    @discardableResult
    public static func setAsideUnreadable(_ url: URL, now: Date = Date()) -> URL? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let stamp = Int(now.timeIntervalSince1970)
        let name = url.deletingPathExtension().lastPathComponent + ".unreadable-\(stamp)"
        let destination = url.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(url.pathExtension)
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        } catch {
            return nil
        }
    }

    /// Deletes the files directly inside `directory` that were last written before `date`.
    public static func removeFiles(in directory: URL, writtenBefore date: Date) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey])) ?? []
        for file in files {
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                values.isRegularFile == true, let written = values.contentModificationDate, written < date
            else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Total bytes used by a directory tree.
    public static func allocatedSize(of url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
        else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }
}
