import Foundation

/// Resolves explicit spoken self-corrections deterministically:
///
///     "Let's meet Thursday afternoon, actually Friday afternoon." → "Let's meet Friday afternoon."
///     "I'll send it tomorrow. Actually send it today."           → "I'll send it today."
///
/// A correction is applied only when the phrase after the marker clearly replaces a slot in
/// the phrase before it: either its first word repeats a word from that phrase, or both
/// share a category (weekday, month, number, time of day, colour, relative day). Anything
/// less certain is left for the language model.
public enum SelfCorrectionResolver {
    enum Category: CaseIterable {
        case weekday, month, number, relativeDay, partOfDay, color

        func contains(_ word: String) -> Bool {
            let lower = word.lowercased()
            switch self {
            case .weekday: return SelfCorrectionResolver.weekdays.contains(lower)
            case .month: return SelfCorrectionResolver.months.contains(lower)
            case .number:
                return lower.first?.isNumber == true || SelfCorrectionResolver.numberWords.contains(lower)
            case .relativeDay: return SelfCorrectionResolver.relativeDays.contains(lower)
            case .partOfDay: return SelfCorrectionResolver.partsOfDay.contains(lower)
            case .color: return SelfCorrectionResolver.colors.contains(lower)
            }
        }

        static func of(_ word: String) -> Category? {
            allCases.first { $0.contains(word) }
        }
    }

    static let weekdays: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    static let months: Set<String> = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november",
        "december",
    ]
    static let numberWords: Set<String> = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "fifteen",
        "twenty", "thirty", "forty", "fifty", "hundred", "noon", "midnight",
    ]
    static let relativeDays: Set<String> = ["today", "tomorrow", "tonight", "yesterday"]
    static let partsOfDay: Set<String> = ["morning", "afternoon", "evening", "night"]
    static let colors: Set<String> = [
        "red", "blue", "green", "black", "white", "yellow", "orange", "purple", "pink", "gray", "grey", "brown",
    ]

    /// Markers that may introduce a correction without surrounding punctuation.
    static let inlineMarkers = ["actually", "i mean", "or rather", "make that", "sorry"]
    /// Markers that must follow punctuation (",", ".", "—") to count as a correction.
    static let punctuatedMarkers = ["actually", "no", "wait", "sorry", "i mean", "or rather", "make that", "no wait", "actually wait", "actually no"]

    static let stopWords: Set<String> = [
        "the", "a", "an", "it", "to", "and", "i", "we", "you", "is", "at", "on", "in", "for", "of", "that", "this",
    ]

    public static func resolve(_ text: String) -> String {
        var result = text
        // Each pass resolves one correction; cap passes to avoid pathological loops.
        for _ in 0..<4 {
            guard let resolved = resolveFirst(in: result) else { break }
            result = resolved
        }
        return result
    }

    static func resolveFirst(in text: String) -> String? {
        let markers = (punctuatedMarkers + inlineMarkers).sorted { $0.count > $1.count }
        let alternation = markers.map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: #",?\s+"#) }
            .joined(separator: "|")
        let pattern = #"(?i)(?<punct>[,.;!?—-]\s*|\s+)(?<marker>\b(?:"# + alternation + #")\b)[,.]?\s+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsText = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            let punct = nsText.substring(with: match.range(withName: "punct"))
            let marker = nsText.substring(with: match.range(withName: "marker")).lowercased()
                .replacingOccurrences(of: #",?\s+"#, with: " ", options: .regularExpression)
            let hasPunctuation = punct.contains(where: { ",.;!?—-".contains($0) })
            if !hasPunctuation, !inlineMarkers.contains(marker) { continue }

            let beforeRange = NSRange(location: 0, length: match.range.location)
            let before = nsText.substring(with: beforeRange)
            let afterStart = match.range.location + match.range.length
            let after = nsText.substring(from: afterStart)

            // The phrase being corrected: text since the previous sentence boundary.
            let clauseStart = lastSentenceBoundary(in: before)
            let clausePrefix = String(before[..<clauseStart])
            let clause = String(before[clauseStart...])
            let clauseWords = words(clause)
            guard let firstReplacement = words(after).first else { continue }

            // 1) Repeated word: "send it tomorrow. Actually send it today."
            if !stopWords.contains(firstReplacement.lowercased()), hasPunctuation,
                let index = clauseWords.lastIndex(where: { $0.lowercased() == firstReplacement.lowercased() })
            {
                return splice(prefix: clausePrefix, clause: clause, clauseWords: clauseWords, cutAt: index, replacement: after, keepTail: false)
            }
            // 2) Same category: "Thursday afternoon, actually Friday afternoon".
            if let category = Category.of(firstReplacement),
                let index = clauseWords.lastIndex(where: { category.contains($0) })
            {
                // A one-word correction replaces just that word: "two kids, actually three" → "three kids".
                return splice(prefix: clausePrefix, clause: clause, clauseWords: clauseWords, cutAt: index, replacement: after, keepTail: words(after).count == 1)
            }
        }
        return nil
    }

    static func splice(
        prefix: String, clause: String, clauseWords: [String], cutAt wordIndex: Int, replacement: String, keepTail: Bool
    ) -> String {
        // Locate the chosen word inside the clause.
        var searchStart = clause.startIndex
        var cut = clause.endIndex
        var wordEnd = clause.endIndex
        for (index, word) in clauseWords.enumerated() {
            guard let range = clause.range(of: word, range: searchStart..<clause.endIndex) else { break }
            if index == wordIndex {
                cut = range.lowerBound
                wordEnd = range.upperBound
                break
            }
            searchStart = range.upperBound
        }
        let kept = String(clause[..<cut])
        var fixedReplacement = replacement
        let firstWord = words(fixedReplacement).first ?? ""
        // Lowercase an ordinary first word when it continues the kept text ("Actually send" → "send").
        if !kept.trimmingCharacters(in: .whitespaces).isEmpty, let first = fixedReplacement.first, first.isUppercase,
            Category.of(firstWord) == nil, firstWord != "I", !firstWord.allSatisfy({ $0.isUppercase })
        {
            fixedReplacement = first.lowercased() + fixedReplacement.dropFirst()
        }
        if keepTail {
            let tail = String(clause[wordEnd...]).trimmingCharacters(in: CharacterSet(charactersIn: ",;:").union(.whitespaces))
            let trailingPunctuation = String(fixedReplacement.reversed().prefix(while: { ".?!,;:".contains($0) }).reversed())
            let core = String(fixedReplacement.dropLast(trailingPunctuation.count))
            fixedReplacement = core + (tail.isEmpty ? "" : " " + tail) + trailingPunctuation
        }
        let joiner = kept.isEmpty || kept.hasSuffix(" ") ? "" : " "
        return prefix + kept + joiner + fixedReplacement
    }

    static func lastSentenceBoundary(in text: String) -> String.Index {
        var index = text.endIndex
        while index > text.startIndex {
            let previous = text.index(before: index)
            let character = text[previous]
            // A boundary is terminal punctuation followed by whitespace, or a newline.
            if character.isNewline { return index }
            if ".?!".contains(character), index < text.endIndex, text[index].isWhitespace {
                return text[index...].firstIndex(where: { !$0.isWhitespace }) ?? text.endIndex
            }
            index = previous
        }
        return text.startIndex
    }

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace })
            .map { $0.trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'"))) }
            .filter { !$0.isEmpty }
    }
}
