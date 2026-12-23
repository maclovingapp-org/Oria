import Foundation

/// Applies dictionary replacements to text. Build once per vocabulary change; reuse across dictations.
public struct VocabularyReplacer: Sendable {
    struct Rule: Sendable {
        let regex: LazyRegex
        let template: String
        let output: String
    }

    private let rules: [Rule]
    /// Output spellings, used to protect casing during later formatting.
    public let protectedTerms: Set<String>

    public init(entries: [VocabularyEntry]) {
        var pairs: [(phrase: String, output: String)] = []
        for entry in entries where !entry.term.trimmingCharacters(in: .whitespaces).isEmpty {
            for phrase in entry.matchPhrases {
                pairs.append((phrase, entry.output))
            }
        }
        // Longest phrases first so "next js" wins over "js".
        pairs.sort { $0.phrase.count > $1.phrase.count }

        var seen = Set<String>()
        var rules: [Rule] = []
        for pair in pairs where seen.insert(pair.phrase).inserted {
            let phraseWords = pair.phrase.split(separator: " ").map(String.init)
            let body = phraseWords.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: #"[\s\-]+"#)
            // Not inside a larger word, URL, email or path.
            let pattern = #"(?i)(?<![\p{L}\p{N}@/_.])"# + body + #"(?![\p{L}\p{N}_]|\.[\p{L}\p{N}]|@)"#
            rules.append(Rule(
                regex: LazyRegex(pattern: pattern, firstWord: phraseWords.first ?? ""),
                template: NSRegularExpression.escapedTemplate(for: pair.output),
                output: pair.output))
        }
        self.rules = rules
        self.protectedTerms = Set(entries.map(\.output))
    }

    public func apply(to text: String) -> String {
        guard !rules.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        // Same rules, same order as always; rules whose first word isn't in the text are skipped
        // without compiling or running their regex. Words a replacement inserts are added, so a
        // later rule still sees them.
        var words = Words.set(in: text)
        for rule in rules where rule.regex.mightMatch(words) {
            guard let regex = rule.regex.regex else { continue }
            let count = regex.replaceMatches(
                in: mutable, range: NSRange(location: 0, length: mutable.length), withTemplate: rule.template)
            if count > 0 { words.formUnion(Words.set(in: rule.output)) }
        }
        return mutable as String
    }
}
