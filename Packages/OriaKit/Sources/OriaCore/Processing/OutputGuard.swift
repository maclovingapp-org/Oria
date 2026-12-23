import Foundation

/// Validates language-model output against the dictation it was derived from.
///
/// Oria transforms text; it never answers it. Small models occasionally respond to a dictated
/// question, continue a request ("write me a poem…"), or add preambles. This guard detects
/// those cases so the pipeline can fall back to deterministic cleanup.
public enum OutputGuard {
    public enum Verdict: Equatable, Sendable {
        case accept(String)
        case reject(reason: String)
    }

    static let preamblePatterns = [
        #"(?is)^\s*(here is|here's|sure[,!.]?|okay[,!.]?|certainly[,!.]?)[^\n:]{0,60}:\s*\n?"#,
        #"(?i)^\s*(cleaned|corrected|output|result|final)( text| version)?\s*:\s*"#,
    ]

    public static func validate(output rawOutput: String, input: String, mode: DictationMode, vocabulary: [String] = []) -> Verdict {
        var output = sanitize(rawOutput, input: input)
        if output.isEmpty {
            return input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .accept("") : .reject(reason: "empty output")
        }

        let inputWords = words(in: input)
        let outputWords = words(in: output)
        guard !inputWords.isEmpty else { return .accept(output) }

        // Length: cleanup shortens or keeps length; it never balloons.
        let ratio = Double(outputWords.count) / Double(inputWords.count)
        let maxRatio: Double = mode == .professional ? 1.6 : 1.3
        let slack = inputWords.count < 6 ? 3 : 0  // tiny inputs: allow "3pm" → "3:00 p.m." style growth
        if outputWords.count > Int((Double(inputWords.count) * maxRatio).rounded(.up)) + slack {
            return .reject(reason: "output too long (ratio \(String(format: "%.2f", ratio)))")
        }
        if inputWords.count >= 8, ratio < 0.25 {
            return .reject(reason: "output too short (ratio \(String(format: "%.2f", ratio)))")
        }

        // Novel content: words that appear nowhere in the dictation.
        let allowed = allowedWords(input: inputWords, vocabulary: vocabulary)
        let novel = outputWords.filter { word in
            !allowed.contains(word) && !stopWords.contains(word) && !word.allSatisfy({ $0.isNumber || $0 == ":" || $0 == "." })
        }
        let novelLimit: Int = {
            switch mode {
            case .professional: max(3, outputWords.count / 4)
            case .message: max(2, outputWords.count / 6)
            case .natural, .developer: max(2, outputWords.count / 8)
            case .verbatim: max(1, outputWords.count / 12)
            }
        }()
        if novel.count > novelLimit {
            return .reject(reason: "too many new words (\(novel.count))")
        }

        // A dictated question must stay a question.
        let inputIsQuestion = input.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
        if inputIsQuestion, !output.contains("?") {
            return .reject(reason: "question was not preserved")
        }

        output = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return .accept(output)
    }

    /// Validates an edit of selected text: non-empty, not a runaway generation.
    public static func validateRewrite(output rawOutput: String, selection: String) -> Verdict {
        var output = sanitize(rawOutput, input: selection)
        output = output.replacingOccurrences(of: #"</?(selection|instruction)>"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Markdown hard breaks ("  " at line ends) aren't wanted in plain text fields.
        output = output.components(separatedBy: "\n").map { $0.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) }
            .joined(separator: "\n")
        guard !output.isEmpty else { return .reject(reason: "empty output") }
        let limit = max(selection.count * 4, selection.count + 600)
        guard output.count <= limit else { return .reject(reason: "output too long") }
        return .accept(output)
    }

    /// Removes wrapper artifacts models sometimes emit: tags, quotes, preambles. A preamble is
    /// only removed when the dictation (`input`) didn't itself start with those words, so
    /// "Here's the plan: …" survives when the user said it.
    public static func sanitize(_ text: String, input: String? = nil) -> String {
        var result = text
        // Qwen-style reasoning blocks.
        result = result.replacingOccurrences(of: #"(?s)<think>.*?</think>"#, with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: #"</?(dictation|text|output|cleaned)>"#, with: "", options: [.regularExpression, .caseInsensitive])
        let inputWords = input.map { words(in: $0) } ?? []
        for pattern in preamblePatterns {
            guard let range = result.range(of: pattern, options: .regularExpression) else { continue }
            let preambleWords = words(in: String(result[range]))
            if !preambleWords.isEmpty, Array(inputWords.prefix(preambleWords.count)) == preambleWords { continue }
            result.removeSubrange(range)
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        // Whole-output quotes.
        for (open, close) in [("\"", "\""), ("“", "”"), ("'", "'"), ("`", "`")] where result.count > 2 {
            if result.hasPrefix(open), result.hasSuffix(close) {
                let inner = result.dropFirst(open.count).dropLast(close.count)
                if !inner.contains(open) && !inner.contains(close) {
                    result = String(inner).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        return result
    }

    // MARK: - Word analysis

    static func words(in text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }

    static func allowedWords(input: [String], vocabulary: [String]) -> Set<String> {
        var allowed = Set(input)
        // Joined neighbours: "fluid audio" → "fluidaudio", "speech recognition manager" → one identifier.
        for size in 2...4 where input.count >= size {
            for start in 0...(input.count - size) {
                allowed.insert(input[start..<(start + size)].joined())
            }
        }
        for word in input {
            // Contractions and simple inflections the cleanup may produce.
            allowed.insert(word + "s")
            allowed.insert(word + "'s")
            if word.hasSuffix("s") { allowed.insert(String(word.dropLast())) }
            if let digits = numberWords[word] { allowed.insert(digits) }
        }
        for term in vocabulary { words(in: term).forEach { allowed.insert($0) } }
        return allowed
    }

    static let numberWords: [String: String] = [
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7",
        "eight": "8", "nine": "9", "ten": "10", "eleven": "11", "twelve": "12", "twenty": "20", "thirty": "30",
        "hundred": "100", "thousand": "1000",
    ]

    /// Function words and contraction pieces the model may legitimately add or change.
    static let stopWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "to", "of", "in", "on", "at", "for", "with", "is", "are", "was",
        "were", "be", "it", "its", "it's", "that", "this", "as", "i", "i'm", "i'll", "i've", "i'd", "we", "we're",
        "we'll", "you", "you're", "let's", "let", "us", "am", "pm", "a.m", "p.m", "s", "t", "ll", "ve", "re", "d", "m",
        "don't", "doesn't", "isn't", "aren't", "can't", "won't", "didn't", "wasn't", "there's", "that's", "what's",
        "o'clock", "also", "then", "about", "please", "just", "will", "would", "can", "could", "should", "have",
        "has", "had", "do", "does", "did", "not", "no", "yes", "hi", "hey", "hello", "thanks", "thank", "regards",
        "best", "dear", "etc", "e.g", "i.e", "via", "per", "into", "from", "by", "up", "out", "if", "when",
    ]
}
