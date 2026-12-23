import Foundation

/// A user-defined word or phrase Oria should always spell a specific way.
public struct VocabularyEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// The correctly spelled term, e.g. "Supabase" or "Next.js".
    public var term: String
    /// Optional hint describing how it sounds, e.g. "soo-pa-base". Also used as a spoken form.
    public var pronunciation: String?
    /// Optional explicit spoken forms that should become `output`, e.g. ["super base"].
    public var spokenForms: [String]
    /// Optional replacement text. When nil, `term` is inserted.
    public var replacement: String?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        term: String,
        pronunciation: String? = nil,
        spokenForms: [String] = [],
        replacement: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.term = term
        self.pronunciation = pronunciation
        self.spokenForms = spokenForms
        self.replacement = replacement
        self.createdAt = createdAt
    }

    /// Text inserted whenever this entry matches.
    public var output: String {
        if let replacement, !replacement.trimmingCharacters(in: .whitespaces).isEmpty { return replacement }
        return term
    }

    /// Every phrase that should be rewritten to `output`, lowercased, longest first.
    ///
    /// Includes automatic variants so "Next.js" also matches "next js" / "nextjs" and
    /// "Northwind" also matches "up merch".
    public var matchPhrases: [String] {
        var phrases = Set<String>()
        func add(_ phrase: String) {
            let normalized = phrase.lowercased()
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if normalized.count >= 2 { phrases.insert(normalized) }
        }
        add(term)
        spokenForms.forEach(add)
        if let pronunciation { add(pronunciation.replacingOccurrences(of: "-", with: "")) }
        if replacement != nil { add(term) }

        // "Next.js" → "next js", "nextjs", "next dot js"; "shadcn/ui" → "shadcn ui".
        let separators = CharacterSet(charactersIn: ".-_/")
        if term.rangeOfCharacter(from: separators) != nil {
            let parts = term.components(separatedBy: separators).filter { !$0.isEmpty }
            add(parts.joined(separator: " "))
            add(parts.joined())
            if term.contains(".") {
                add(term.replacingOccurrences(of: ".", with: " dot "))
            }
        }
        // "Northwind" → "up merch"; "PostgreSQL" → "postgre sql".
        let camelSplit = term.replacingOccurrences(
            of: #"(?<=[a-z0-9])(?=[A-Z])"#, with: " ", options: .regularExpression)
        if camelSplit != term { add(camelSplit) }
        return phrases.sorted { $0.count > $1.count }
    }
}
