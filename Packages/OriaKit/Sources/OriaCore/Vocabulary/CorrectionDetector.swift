import Foundation

/// Finds a dictionary-worthy correction the user made to text Oria inserted, e.g.
/// "Super Base" → "Supabase" or "next js" → "Next.js".
///
/// Only small, spelling-like fixes qualify. Rewrites of meaning ("Thursday" → "Friday") and
/// ordinary word swaps ("their" → "there") are ignored.
public enum CorrectionDetector {
    public struct Correction: Equatable, Sendable {
        /// What Oria wrote.
        public let heard: String
        /// What the user changed it to.
        public let corrected: String
    }

    static let maximumWords = 3

    /// - Parameters:
    ///   - inserted: the text Oria inserted.
    ///   - current: the text now found where it was inserted (may continue past it).
    public static func detect(inserted: String, current: String, knownTerms: Set<String> = []) -> Correction? {
        let original = words(inserted)
        let edited = words(current)
        guard !original.isEmpty, !edited.isEmpty else { return nil }

        // Common prefix and suffix; the user may have kept typing after the dictation, so the
        // suffix is matched against the end of the original only.
        var prefix = 0
        while prefix < original.count, prefix < edited.count, original[prefix] == edited[prefix] { prefix += 1 }
        guard prefix < original.count else { return nil }  // unchanged (maybe extended)

        var suffix = 0
        // Find where the original's tail reappears in the edited text.
        var bestEditedEnd: Int?
        for editedEnd in stride(from: edited.count, through: prefix, by: -1) {
            var matched = 0
            while matched < original.count - prefix, editedEnd - matched - 1 >= prefix,
                original[original.count - 1 - matched] == edited[editedEnd - 1 - matched]
            {
                matched += 1
            }
            if matched > suffix || (matched == suffix && bestEditedEnd == nil) {
                suffix = matched
                bestEditedEnd = editedEnd
            }
            if matched == original.count - prefix - 1 { break }
        }
        guard let editedEnd = bestEditedEnd else { return nil }

        let removed = Array(original[prefix..<(original.count - suffix)])
        let added = Array(edited[prefix..<(editedEnd - suffix)])
        guard !removed.isEmpty, !added.isEmpty, removed.count <= maximumWords, added.count <= maximumWords else { return nil }
        // The rest of the dictation must be intact, or this was a rewrite, not a fix.
        guard original.count - removed.count >= 1 || original.count <= maximumWords else { return nil }

        let heard = removed.joined(separator: " ")
        let corrected = added.joined(separator: " ")
        guard heard != corrected, !knownTerms.contains(corrected) else { return nil }
        guard isSpellingLike(heard, corrected), looksLikeTerm(corrected, replacing: heard) else { return nil }
        return Correction(heard: heard, corrected: corrected)
    }

    /// Words with surrounding punctuation trimmed, but inner punctuation kept ("Next.js").
    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",;:!?\"“”()[]{}").union(.whitespaces)) }
            .map { $0.hasSuffix(".") && $0.filter({ $0 == "." }).count == 1 ? String($0.dropLast()) : $0 }
            .filter { !$0.isEmpty }
    }

    /// Letters-only edit distance is small relative to length: it's the same word, respelled.
    static func isSpellingLike(_ a: String, _ b: String) -> Bool {
        let x = Array(a.lowercased().filter { $0.isLetter || $0.isNumber })
        let y = Array(b.lowercased().filter { $0.isLetter || $0.isNumber })
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }  // only spacing/casing/punctuation changed
        let distance = levenshtein(x, y)
        return Double(distance) / Double(max(x.count, y.count)) <= 0.4
    }

    /// The correction should look like a name or technical term, not everyday vocabulary.
    static func looksLikeTerm(_ corrected: String, replacing heard: String) -> Bool {
        if commonWords.contains(corrected.lowercased()) { return false }
        if corrected.contains(where: { ".-_/@0123456789".contains($0) }) { return true }
        // Internal capitals (Northwind, iOS) or capitalized words the recognizer lowercased.
        if corrected.dropFirst().contains(where: \.isUppercase) { return true }
        if corrected.first?.isUppercase == true, heard.first?.isLowercase == true { return true }
        // Words merged or split ("super base" → "Supabase").
        let heardCount = heard.split(separator: " ").count
        let correctedCount = corrected.split(separator: " ").count
        if heardCount != correctedCount, corrected.first?.isUppercase == true { return true }
        // A respelled proper noun ("Versal" → "Vercel").
        if corrected.first?.isUppercase == true, heard.first?.isUppercase == true,
            corrected.lowercased() != heard.lowercased()
        {
            return true
        }
        return false
    }

    /// Everyday words (and classic homophones) never become dictionary entries.
    static let commonWords: Set<String> = [
        "the", "a", "an", "and", "or", "but", "to", "too", "two", "of", "in", "on", "at", "for", "with", "by",
        "there", "their", "they're", "your", "you're", "its", "it's", "then", "than", "were", "where", "we're",
        "affect", "effect", "accept", "except", "lose", "loose", "whose", "who's", "which", "witch", "here", "hear",
        "know", "no", "now", "new", "knew", "right", "write", "weather", "whether", "our", "are", "hour",
        "four", "fore", "buy", "bye", "see", "sea", "meet", "meat", "week", "weak", "one", "won", "i", "is",
        "it", "this", "that", "these", "those", "he", "she", "we", "they", "you", "me", "him", "her", "them", "us",
        "do", "does", "did", "have", "has", "had", "be", "been", "being", "will", "would", "can", "could",
        "should", "shall", "may", "might", "must", "not", "yes", "ok", "okay", "hi", "hey", "hello", "thanks",
        "please", "sorry", "well", "so", "very", "just", "also", "all", "some", "any", "more", "most", "less",
    ]

    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
