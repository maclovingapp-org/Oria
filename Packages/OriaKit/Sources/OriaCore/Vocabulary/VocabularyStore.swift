import Foundation

/// Reads and writes the user's dictionary as JSON. Import accepts Oria JSON or plain text
/// (one term per line, optionally "spoken form => Term").
public struct VocabularyStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    struct FileFormat: Codable {
        var version = 1
        var entries: [VocabularyEntry]
    }

    public func load() throws -> [VocabularyEntry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        return try Self.decode(data)
    }

    public func save(_ entries: [VocabularyEntry]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encode(entries).write(to: url, options: [.atomic])
    }

    public static func encode(_ entries: [VocabularyEntry]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(FileFormat(entries: entries))
    }

    public static func decode(_ data: Data) throws -> [VocabularyEntry] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let file = try? decoder.decode(FileFormat.self, from: data) { return file.entries }
        return try decoder.decode([VocabularyEntry].self, from: data)
    }

    /// Parses an import file. JSON is tried first, then the plain-text format.
    public static func parseImport(_ data: Data) -> [VocabularyEntry] {
        if let entries = try? decode(data) { return entries }
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        return text.components(separatedBy: .newlines).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
            if let arrow = trimmed.range(of: "=>") {
                let spoken = trimmed[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)
                let term = trimmed[arrow.upperBound...].trimmingCharacters(in: .whitespaces)
                guard !term.isEmpty else { return nil }
                return VocabularyEntry(term: term, spokenForms: spoken.isEmpty ? [] : [spoken])
            }
            return VocabularyEntry(term: trimmed)
        }
    }

    /// Adds imported entries, skipping terms that already exist (case-insensitive).
    public static func merge(_ existing: [VocabularyEntry], with imported: [VocabularyEntry]) -> [VocabularyEntry] {
        var result = existing
        var known = Set(existing.map { $0.term.lowercased() })
        for entry in imported where known.insert(entry.term.lowercased()).inserted {
            result.append(entry)
        }
        return result
    }
}
