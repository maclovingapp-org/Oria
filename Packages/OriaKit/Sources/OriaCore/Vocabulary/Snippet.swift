import Foundation

/// A voice shortcut: saying `trigger` inserts `expansion` exactly as saved.
public struct Snippet: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// Phrase to say, e.g. "my calendar link".
    public var trigger: String
    /// Text to insert, e.g. "https://cal.com/alex/30min". May span several lines.
    public var expansion: String
    public var createdAt: Date

    public init(id: UUID = UUID(), trigger: String, expansion: String, createdAt: Date = Date()) {
        self.id = id
        self.trigger = trigger
        self.expansion = expansion
        self.createdAt = createdAt
    }

    /// Why a snippet can't be saved as-is, or nil when it's fine.
    public static func validationMessage(trigger: String, expansion: String, existing: [Snippet], editingID: UUID? = nil) -> String? {
        let words = SnippetExpander.words(trigger)
        if words.isEmpty { return "Enter a phrase to say." }
        if expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter the text to insert." }
        if words.count == 1, SnippetExpander.commonWords.contains(words[0]) {
            return "“\(trigger)” is too common a word — you'd trigger it by accident. Use a phrase like “my \(words[0])”."
        }
        let normalized = words.joined(separator: " ")
        if existing.contains(where: { $0.id != editingID && SnippetExpander.words($0.trigger).joined(separator: " ") == normalized }) {
            return "Another snippet already uses this phrase."
        }
        return nil
    }
}

/// Finds snippet triggers in dictated text.
///
/// Expansions are protected from AI cleanup by swapping each trigger for a placeholder token
/// before cleanup and restoring the saved text afterwards, so a model can never reword them.
public struct SnippetExpander: Sendable {
    struct Rule: Sendable {
        let snippet: Snippet
        let regex: LazyRegex
    }

    private let rules: [Rule]
    private let wholePhrases: [String: Snippet]

    public init(snippets: [Snippet]) {
        // Longest triggers first so "my work email" wins over "my email" (stable for ties).
        let sorted = snippets
            .filter { !$0.expansion.isEmpty }
            .map { (snippet: $0, words: Self.words($0.trigger)) }
            .filter { !$0.words.isEmpty }
            .enumerated()
            .sorted { $0.element.words.count != $1.element.words.count ? $0.element.words.count > $1.element.words.count : $0.offset < $1.offset }
            .map(\.element)
        var rules: [Rule] = []
        var whole: [String: Snippet] = [:]
        for (snippet, words) in sorted {
            let key = words.joined(separator: " ")
            whole[key] = whole[key] ?? snippet
            // Words may be separated by spaces or recognizer punctuation ("my, calendar link").
            let body = words.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: #"[\s,.;:!?-]+"#)
            let pattern = #"(?i)(?<![\p{L}\p{N}])"# + body + #"(?![\p{L}\p{N}])"#
            rules.append(Rule(snippet: snippet, regex: LazyRegex(pattern: pattern, firstWord: words[0])))
        }
        self.rules = rules
        self.wholePhrases = whole
    }

    /// The snippet when the entire dictation is just its trigger ("My calendar link.").
    public func wholeUtteranceMatch(_ text: String) -> Snippet? {
        wholePhrases[Self.words(text).joined(separator: " ")]
    }

    /// Triggers found in `text` (for history and diagnostics).
    public func triggers(in text: String) -> [String] {
        let words = Words.set(in: text)
        let range = NSRange(location: 0, length: (text as NSString).length)
        return rules.filter { rule in
            rule.regex.mightMatch(words) && rule.regex.regex?.firstMatch(in: text, range: range) != nil
        }.map(\.snippet.trigger)
    }

    /// Placeholder for the snippet at `index`, e.g. "[[S1]]".
    public static func placeholder(_ index: Int) -> String { "[[S\(index + 1)]]" }

    /// Replaces triggers with placeholders. Returns the text and the placeholder → expansion map.
    public func protect(_ text: String) -> (text: String, expansions: [String: String]) {
        guard !rules.isEmpty else { return (text, [:]) }
        let mutable = NSMutableString(string: text)
        var expansions: [String: String] = [:]
        // Placeholders never create trigger words, so the text's words don't change.
        let words = Words.set(in: text)
        for rule in rules where rule.regex.mightMatch(words) {
            guard let regex = rule.regex.regex else { continue }
            // Replace from the end so earlier ranges stay valid.
            let matches = regex.matches(in: mutable as String, range: NSRange(location: 0, length: mutable.length))
            for match in matches.reversed() {
                let token = Self.placeholder(expansions.count)
                expansions[token] = rule.snippet.expansion
                mutable.replaceCharacters(in: match.range, with: token)
            }
        }
        return (mutable as String, expansions)
    }

    /// Puts the saved text back. Returns nil if a placeholder went missing (e.g. a model dropped it).
    public static func restore(_ text: String, expansions: [String: String]) -> String? {
        var result = text
        for (token, expansion) in expansions {
            guard result.contains(token) else { return nil }
            result = result.replacingOccurrences(of: token, with: expansion)
        }
        return result
    }

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted)
            .filter { !$0.isEmpty }
    }

    /// Single words too common to be safe triggers.
    static let commonWords: Set<String> = [
        "the", "a", "an", "and", "or", "but", "yes", "no", "ok", "okay", "hi", "hey", "hello", "thanks", "please",
        "email", "address", "phone", "name", "link", "signature", "time", "date", "today", "tomorrow", "here",
        "there", "this", "that", "it", "is", "me", "my", "you", "we", "i",
    ]
}

/// Reads and writes snippets as JSON.
public struct SnippetStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    struct FileFormat: Codable {
        var version = 1
        var snippets: [Snippet]
    }

    public func load() throws -> [Snippet] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try Self.decode(Data(contentsOf: url))
    }

    public func save(_ snippets: [Snippet]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encode(snippets).write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func encode(_ snippets: [Snippet]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(FileFormat(snippets: snippets))
    }

    public static func decode(_ data: Data) throws -> [Snippet] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let file = try? decoder.decode(FileFormat.self, from: data) { return file.snippets }
        return try decoder.decode([Snippet].self, from: data)
    }

    /// Adds imported snippets whose trigger isn't already used.
    public static func merge(_ existing: [Snippet], with imported: [Snippet]) -> [Snippet] {
        var result = existing
        var known = Set(existing.map { SnippetExpander.words($0.trigger).joined(separator: " ") })
        for snippet in imported where known.insert(SnippetExpander.words(snippet.trigger).joined(separator: " ")).inserted {
            result.append(snippet)
        }
        return result
    }
}
