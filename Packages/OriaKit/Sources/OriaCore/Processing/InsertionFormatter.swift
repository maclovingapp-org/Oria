import Foundation

/// Adapts final text to the text surrounding the cursor: leading/trailing spaces and
/// the capitalization of the first word.
public struct InsertionFormatter: Sendable {
    public struct Options: Sendable, Equatable {
        public var smartCapitalization: Bool
        public var insertTrailingSpace: Bool

        public init(smartCapitalization: Bool = true, insertTrailingSpace: Bool = true) {
            self.smartCapitalization = smartCapitalization
            self.insertTrailingSpace = insertTrailingSpace
        }
    }

    public var options: Options
    /// Terms whose casing must never be changed (from the user's dictionary).
    public var protectedTerms: Set<String>

    public init(options: Options = Options(), protectedTerms: Set<String> = []) {
        self.options = options
        self.protectedTerms = protectedTerms
    }

    /// Common words that start sentences but should be lowercased when continuing one.
    static let continuationWords: Set<String> = [
        "the", "a", "an", "and", "but", "or", "so", "then", "it", "it's", "this", "that", "these", "those", "we",
        "we're", "you", "you're", "they", "they're", "he", "she", "my", "our", "your", "their", "there", "here",
        "if", "when", "because", "also", "maybe", "just", "to", "for", "with", "in", "on", "at", "of", "is", "are",
        "was", "were", "can", "could", "would", "should", "will", "what", "how", "why", "where", "who", "which",
        "not", "some", "all", "as", "by", "from", "about", "into", "like", "please", "let's", "yes", "no", "yeah",
        "okay", "ok", "thanks", "thank", "do", "does", "did", "have", "has", "had", "be", "been", "more", "less",
        "very", "really", "too", "even", "still", "only", "now", "today", "tomorrow", "yesterday", "each", "every",
        "one", "two", "three", "since", "until", "while", "though", "although", "unless", "whether", "than",
    ]

    enum Position {
        case unknown
        case startOfField
        case startOfLine
        case afterSentence(needsSpace: Bool)
        case midSentence(needsSpace: Bool)
        case afterOpening  // "(", quote, bracket
    }

    public func format(_ text: String, context: InsertionContext) -> String {
        var body = text.trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty else { return "" }

        let position = Self.position(before: context.textBefore)

        if options.smartCapitalization {
            switch position {
            case .startOfField, .startOfLine, .afterSentence, .unknown, .afterOpening:
                // The cleanup stage already capitalizes sentences; leave casing alone.
                break
            case .midSentence:
                body = lowercasingFirstWordIfCommon(body)
                if let after = context.textAfter, Self.startsWithLowercaseWord(after) {
                    body = Self.droppingTerminalPeriod(body)
                }
            }
        }

        var leading = ""
        switch position {
        case .afterSentence(let needsSpace), .midSentence(let needsSpace):
            if needsSpace, !Self.startsWithClosingPunctuation(body) { leading = " " }
        default:
            break
        }

        var trailing = ""
        let endsWithNewline = body.last?.isNewline ?? false
        if options.insertTrailingSpace, !endsWithNewline {
            // Add a space unless the next character already separates or punctuates.
            if let first = context.textAfter?.first {
                if !first.isWhitespace, !",.;:!?)]}\"'".contains(first) { trailing = " " }
            } else {
                trailing = " "
            }
        } else if let after = context.textAfter, let first = after.first, first.isLetter || first.isNumber, !endsWithNewline {
            // Never glue the dictation onto the following word.
            trailing = " "
        }

        return leading + body + trailing
    }

    // MARK: - Helpers

    static func position(before: String?) -> Position {
        guard let before else { return .unknown }
        if before.isEmpty { return .startOfField }
        guard let last = before.last else { return .startOfField }
        if last.isNewline { return .startOfLine }
        if "([{\"'“‘".contains(last) { return .afterOpening }

        let trimmed = before.trimmingCharacters(in: .whitespaces)
        let endsWithSpace = last.isWhitespace
        guard let lastNonSpace = trimmed.last else { return .startOfLine }
        if lastNonSpace.isNewline { return .startOfLine }
        if ".?!…".contains(lastNonSpace) { return .afterSentence(needsSpace: !endsWithSpace) }
        // Closing quote/bracket after a sentence end: treat as sentence end.
        if "\"')”’]".contains(lastNonSpace) {
            let beforeClosing = trimmed.dropLast().last
            if let beforeClosing, ".?!".contains(beforeClosing) { return .afterSentence(needsSpace: !endsWithSpace) }
        }
        return .midSentence(needsSpace: !endsWithSpace)
    }

    func lowercasingFirstWordIfCommon(_ text: String) -> String {
        guard let firstWordRange = text.range(of: #"^[\p{L}']+"#, options: .regularExpression) else { return text }
        let word = String(text[firstWordRange])
        if protectedTerms.contains(word) { return text }
        guard Self.continuationWords.contains(word.lowercased()) else { return text }
        // "I" stays uppercase.
        if word == "I" || word.hasPrefix("I'") { return text }
        return text.replacingCharacters(in: firstWordRange, with: word.lowercased())
    }

    static func startsWithLowercaseWord(_ text: String) -> Bool {
        let trimmed = text.drop(while: { $0 == " " })
        guard let first = trimmed.first else { return false }
        return first.isLetter && first.isLowercase
    }

    static func droppingTerminalPeriod(_ text: String) -> String {
        guard text.hasSuffix("."), !text.hasSuffix("...") else { return text }
        return String(text.dropLast())
    }

    static func startsWithClosingPunctuation(_ text: String) -> Bool {
        guard let first = text.first else { return false }
        return ",.;:!?)]}".contains(first)
    }
}
