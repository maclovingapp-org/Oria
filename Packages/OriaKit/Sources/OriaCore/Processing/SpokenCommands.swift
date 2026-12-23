import Foundation

/// Converts spoken formatting commands ("new paragraph", "comma", "scratch that") into text.
///
/// Runs on recognizer output, which already contains automatic punctuation, so every command
/// absorbs the punctuation the recognizer placed around it.
public enum SpokenCommands {
    struct PunctuationCommand {
        let phrases: [String]
        let symbol: String
        /// Symbol attaches to the previous word ("word,") rather than the next ("(word").
        let attachesLeft: Bool
    }

    static let punctuation: [PunctuationCommand] = [
        PunctuationCommand(phrases: ["question mark"], symbol: "?", attachesLeft: true),
        PunctuationCommand(phrases: ["exclamation mark", "exclamation point"], symbol: "!", attachesLeft: true),
        PunctuationCommand(phrases: ["full stop"], symbol: ".", attachesLeft: true),
        PunctuationCommand(phrases: ["comma"], symbol: ",", attachesLeft: true),
        PunctuationCommand(phrases: ["semicolon", "semi colon", "semi-colon"], symbol: ";", attachesLeft: true),
        PunctuationCommand(phrases: ["colon"], symbol: ":", attachesLeft: true),
        PunctuationCommand(phrases: ["ellipsis", "dot dot dot"], symbol: "…", attachesLeft: true),
        PunctuationCommand(
            phrases: ["close parenthesis", "close parentheses", "close paren", "closed parenthesis", "right parenthesis"],
            symbol: ")", attachesLeft: true),
        PunctuationCommand(
            phrases: ["open parenthesis", "open parentheses", "open paren", "left parenthesis"],
            symbol: "(", attachesLeft: false),
        PunctuationCommand(phrases: ["close bracket", "closed bracket"], symbol: "]", attachesLeft: true),
        PunctuationCommand(phrases: ["open bracket"], symbol: "[", attachesLeft: false),
        PunctuationCommand(phrases: ["close quote", "end quote", "unquote", "closed quote"], symbol: "\"", attachesLeft: true),
        PunctuationCommand(phrases: ["open quote", "begin quote"], symbol: "\"", attachesLeft: false),
    ]

    /// Words that make a following "period" a noun ("a trial period") rather than a command.
    static let periodNounQualifiers: Set<String> = [
        "a", "an", "the", "this", "that", "each", "every", "any", "per", "same", "whole", "entire", "trial",
        "grace", "waiting", "cooling", "probation", "probationary", "notice", "billing", "reporting", "time",
        "some", "one", "two", "three", "short", "long", "first", "second", "third", "last", "next", "free",
        "holiday", "transition", "honeymoon", "rest", "my", "her", "his", "their", "our", "your", "its",
    ]

    public static func apply(_ text: String) -> String {
        var result = text
        result = applyScratchThat(result)
        result = applyLineBreaks(result)
        result = applyPeriod(result)
        for command in punctuation {
            for phrase in command.phrases {
                result = replace(phrase: phrase, with: command.symbol, attachesLeft: command.attachesLeft, in: result)
            }
        }
        result = tidy(result)
        return result
    }

    // MARK: - Scratch that

    static let scratchPattern = #"(?i)[,.;:!?]?\s*\b(scratch that|delete that|strike that)\b[,.;:!?]?"#

    static func applyScratchThat(_ text: String) -> String {
        var result = text
        guard let regex = try? NSRegularExpression(pattern: scratchPattern) else { return text }
        // Repeat so multiple "scratch that"s each remove their own preceding phrase.
        while let match = regex.firstMatch(in: result, range: NSRange(result.startIndex..., in: result)),
            let range = Range(match.range, in: result)
        {
            let before = String(result[..<range.lowerBound])
            let after = String(result[range.upperBound...])
            let kept = dropLastPhrase(before)
            result = kept + (kept.isEmpty || kept.hasSuffix("\n") ? "" : " ") + after.trimmingCharacters(in: .whitespaces)
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// Removes the last sentence (or the last clause if the sentence ended right before the command).
    static func dropLastPhrase(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "" }
        // Search for the boundary that precedes the phrase being scratched.
        var body = Substring(trimmed)
        // If the phrase itself ends in terminal punctuation, skip it so we remove that whole sentence.
        while let last = body.last, ".?!".contains(last) { body = body.dropLast() }
        if let boundary = body.lastIndex(where: { ".?!\n".contains($0) }) {
            return String(body[...boundary]).trimmingCharacters(in: .whitespaces)
        }
        return ""
    }

    // MARK: - Line breaks

    static func applyLineBreaks(_ text: String) -> String {
        var result = text
        let rules: [(String, String)] = [
            // Only pause punctuation (",", ".", ";") before a command is absorbed; "?", "!" and ":" are kept.
            (#"(?i)[,.;]?\s*\bnew paragraph\b[,.;:!?]?\s*"#, "\n\n"),
            (#"(?i)[,.;]?\s*\b(new line|newline|next line)\b[,.;:!?]?\s*"#, "\n"),
            (#"(?i)[,.;]?\s*\b(bullet point|new bullet|next bullet)\b[,.;:!?]?\s*"#, "\n- "),
        ]
        for (pattern, template) in rules {
            result = result.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        // A leading bullet shouldn't start with an empty line.
        if result.hasPrefix("\n- ") { result.removeFirst() }
        return result
    }

    // MARK: - Period

    static func applyPeriod(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(?i)[,;:]?\s*\bperiod\b[.,;:!?]?"#) else { return text }
        var result = text
        var searchStart = result.startIndex
        while searchStart < result.endIndex,
            let match = regex.firstMatch(in: result, range: NSRange(searchStart..., in: result)),
            let range = Range(match.range, in: result)
        {
            let before = result[..<range.lowerBound]
            let previousWord = before.split(whereSeparator: { $0.isWhitespace }).last.map {
                $0.trimmingCharacters(in: .punctuationCharacters).lowercased()
            }
            let after = result[range.upperBound...].trimmingCharacters(in: .whitespaces)
            let atEnd = after.isEmpty
            let nextStartsSentence = after.first.map { $0.isUppercase || $0 == "\n" } ?? true
            if let previousWord, !previousWord.isEmpty, !periodNounQualifiers.contains(previousWord),
                atEnd || nextStartsSentence
            {
                let replacement = "."
                result.replaceSubrange(range, with: replacement)
                searchStart = result.index(range.lowerBound, offsetBy: replacement.count, limitedBy: result.endIndex) ?? result.endIndex
            } else {
                searchStart = range.upperBound
            }
        }
        return result
    }

    // MARK: - Generic punctuation

    static func replace(phrase: String, with symbol: String, attachesLeft: Bool, in text: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: phrase).replacingOccurrences(of: " ", with: #"[\s-]+"#)
        let pattern = #"(?i)[,.;:]?\s*\b"# + escaped + #"\b[,.;:!?]?"#
        let template = attachesLeft ? NSRegularExpression.escapedTemplate(for: symbol) : " " + NSRegularExpression.escapedTemplate(for: symbol)
        return text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }

    static func tidy(_ text: String) -> String {
        var result = text
        let rules: [(String, String)] = [
            (#"([(\[])\s+"#, "$1"),  // "( word" → "(word"
            (#"\"\s+(?=[^\"]*\"(?:\s|$))"#, "\""),  // opening quote hugs the next word
            (#"[ \t]+\n"#, "\n"),
            (#"\n[ \t]+(?!- )"#, "\n"),
            (#"[ \t]{2,}"#, " "),
            (#"([,;:])(?=[\p{L}\p{N}])"#, "$1 "),
            (#"([.?!])(?=[\p{Lu}])"#, "$1 "),
        ]
        for (pattern, template) in rules {
            result = result.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return result.trimmingCharacters(in: .whitespaces)
    }
}
