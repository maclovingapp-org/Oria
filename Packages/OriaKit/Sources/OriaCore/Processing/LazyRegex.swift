import Foundation
import os

/// A dictionary or snippet pattern that is compiled the first time it could match.
///
/// Compiling a regex costs about half a millisecond, and a large dictionary has thousands of
/// patterns, almost none of which match any given dictation. `anchor` is the first word every
/// match must contain (case-folded); checking it against the text's words (`Words`) skips the
/// regex when it can't match. It never skips a pattern that could, so results are unchanged.
final class LazyRegex: Sendable {
    let pattern: String
    let anchor: String
    private let compiled = OSAllocatedUnfairLock<NSRegularExpression??>(initialState: nil)

    /// `literal` is the first word of the pattern as written; its first alphanumeric run
    /// becomes the anchor.
    init(pattern: String, firstWord literal: String) {
        self.pattern = pattern
        self.anchor = Words.tokens(in: literal).first ?? ""
    }

    var regex: NSRegularExpression? {
        compiled.withLock { cached in
            if let cached { return cached }
            let regex = try? NSRegularExpression(pattern: pattern)
            cached = .some(regex)
            return regex
        }
    }

    /// Whether this pattern could match text whose words are `words`.
    func mightMatch(_ words: Set<String>) -> Bool {
        !anchor.isEmpty && words.contains(anchor)
    }
}

/// Case-folded alphanumeric runs of a text, for `LazyRegex` prefiltering.
enum Words {
    private static let separators = CharacterSet.alphanumerics.inverted

    static func tokens(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive], locale: nil)
            .components(separatedBy: separators)
            .filter { !$0.isEmpty }
    }

    static func set(in text: String) -> Set<String> {
        Set(tokens(in: text))
    }
}
