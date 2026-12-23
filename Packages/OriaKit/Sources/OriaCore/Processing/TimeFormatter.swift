import Foundation

/// Writes clock times the way people type them: "around three" / "around 3" → "around 3:00"
/// when the sentence is clearly about a time ("meet", "Friday", "afternoon", …).
public enum TimeFormatter {
    static let hourWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "eleven": 11, "twelve": 12,
    ]

    /// Words that make a bare number after "at"/"around" a time of day.
    static let timeContext: [String] = [
        "meet", "meeting", "call", "calls", "sync", "standup", "lunch", "dinner", "breakfast", "appointment",
        "morning", "afternoon", "evening", "tonight", "today", "tomorrow", "o'clock", "monday", "tuesday",
        "wednesday", "thursday", "friday", "saturday", "sunday", "schedule", "scheduled", "pick up", "arrive",
    ]

    /// Any time-context word, as a whole word (compiled once).
    static let contextRegex: NSRegularExpression = {
        let words = timeContext.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        return try! NSRegularExpression(pattern: #"\b(?:"# + words + #")\b"#, options: .caseInsensitive)
    }()

    /// Preposition + hour, not followed by a decimal (".5"), more digits, ":", "%" or a unit
    /// ("3 people"), optionally followed by "o'clock" (compiled once).
    static let timeRegex: NSRegularExpression = {
        let hours = (hourWords.keys.sorted { $0.count > $1.count } + [#"1[0-2]|[1-9]"#]).joined(separator: "|")
        let pattern = #"(?i)\b(at|around|by|before|after|until|till|from|about)\s+("# + hours
            + #")\b(?!\.\d|\s*(?::|%|\d|people|minutes|mins|hours|hrs|days|weeks|times|of|percent|dollars|[ap]\.?m\b))(\s*(?:o'clock))?"#
        return try! NSRegularExpression(pattern: pattern)
    }()

    public static func format(_ text: String) -> String {
        // Work sentence by sentence so context from one sentence doesn't leak into another. A
        // period only ends a sentence before whitespace or the end ("1.5", "3.30" stay whole).
        var sentences: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            let atBoundary = index + 1 == characters.count || characters[index + 1].isWhitespace
            if character == "\n" || (".?!".contains(character) && atBoundary) {
                sentences.append(current)
                current = ""
            }
        }
        if !current.isEmpty { sentences.append(current) }
        return sentences.map(formatSentence).joined()
    }

    static func formatSentence(_ sentence: String) -> String {
        let range = NSRange(location: 0, length: (sentence as NSString).length)
        guard contextRegex.firstMatch(in: sentence, range: range) != nil else { return sentence }
        let mutable = NSMutableString(string: sentence)
        for match in timeRegex.matches(in: sentence, range: range).reversed() {
            let preposition = mutable.substring(with: match.range(at: 1))
            let hourText = mutable.substring(with: match.range(at: 2)).lowercased()
            guard let hour = Int(hourText) ?? hourWords[hourText] else { continue }
            mutable.replaceCharacters(in: match.range, with: "\(preposition) \(hour):00")
        }
        return mutable as String
    }
}
