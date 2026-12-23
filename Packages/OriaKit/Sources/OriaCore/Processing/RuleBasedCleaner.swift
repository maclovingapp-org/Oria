import Foundation

/// Fast, deterministic cleanup of speech-recognizer output.
///
/// Parakeet already emits punctuated, capitalized text, so these rules only repair what the
/// recognizer leaves behind: hesitation sounds, stutters, spacing and sentence capitals.
public enum RuleBasedCleaner {
    /// Hesitation sounds that never carry meaning.
    static let hesitations: Set<String> = [
        "um", "umm", "ummm", "uh", "uhh", "uhm", "erm", "hmm", "hm", "mmm",
        "euh", "äh", "ähm", "öhm",  // French, German
    ]

    /// Words people legitimately repeat ("that that", "very very").
    static let legitimateRepeats: Set<String> = [
        "that", "had", "is", "very", "really", "so", "no", "yes", "yeah", "ha", "bye", "well",
        "now", "too", "far", "more", "many", "much", "again", "over", "round", "on", "off",
        "go", "knock", "hey", "please", "tick", "tock", "blah", "la", "bla", "boo", "chop",
    ]

    public static func clean(_ text: String, mode: DictationMode) -> String {
        var result = normalizeWhitespace(text)
        if mode.removesFillers {
            result = removeHesitations(result)
            result = removeStutters(result)
            result = SelfCorrectionResolver.resolve(result)
        }
        result = fixPunctuationSpacing(result)
        result = fixStandaloneI(result)
        result = capitalizeSentences(result)
        if mode == .natural || mode == .professional {
            result = ensureTerminalPunctuation(result)
        }
        return result
    }

    // MARK: - Steps

    public static func normalizeWhitespace(_ text: String) -> String {
        // Collapse runs of spaces/tabs but keep intentional line breaks.
        let lines = text.components(separatedBy: "\n").map { line in
            line.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespaces)
    }

    static func removeHesitations(_ text: String) -> String {
        var output: [String] = []
        let tokens = text.components(separatedBy: " ")
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            let (core, trailing) = splitTrailingPunctuation(token)
            let lowered = core.lowercased()
            let isEr = (lowered == "er") && (core == "er" || trailing.contains(","))
            if hesitations.contains(lowered) || isEr {
                // Keep sentence-ending punctuation that was attached to the filler.
                let terminal = trailing.filter { ".?!".contains($0) }
                if !terminal.isEmpty, var last = output.popLast() {
                    last = stripTrailingCommas(last) + String(terminal)
                    output.append(last)
                } else if trailing.contains(","), let last = output.last, last.hasSuffix(","),
                    last.first?.isLowercase == true
                {
                    // "are you, uh, free" → "are you free": the commas only marked the pause.
                    // A capitalized word keeps its comma ("Hey Kevin, um, I…" → "Hey Kevin, I…").
                    output[output.count - 1] = stripTrailingCommas(last)
                }
                index += 1
                continue
            }
            output.append(token)
            index += 1
        }
        return output.joined(separator: " ")
    }

    static func removeStutters(_ text: String) -> String {
        var output: [String] = []
        for token in text.components(separatedBy: " ") {
            if let previous = output.last {
                let (prevCore, prevTrailing) = splitTrailingPunctuation(previous)
                let (core, _) = splitTrailingPunctuation(token)
                let a = prevCore.lowercased()
                let b = core.lowercased()
                // Only collapse immediate repeats with no punctuation between them ("the the"),
                // or a repeat separated only by a comma ("I, I think").
                if !a.isEmpty, a == b, !legitimateRepeats.contains(a),
                    prevTrailing.isEmpty || prevTrailing == ","
                {
                    output.removeLast()
                    // Keep the capitalization of the first occurrence (sentence start).
                    if prevCore.first?.isUppercase == true, let first = token.first, first.isLowercase {
                        output.append(token.prefix(1).uppercased() + token.dropFirst())
                    } else {
                        output.append(token)
                    }
                    continue
                }
            }
            output.append(token)
        }
        return output.joined(separator: " ")
    }

    static func fixPunctuationSpacing(_ text: String) -> String {
        var result = text
        let replacements: [(String, String)] = [
            (#"[ \t]+([,.;:!?)\]}])"#, "$1"),  // no space before closing punctuation
            (#"([(\[{])[ \t]+"#, "$1"),  // no space after opening brackets
            (#",\s*,+"#, ","),  // doubled commas
            (#",\s*([.!?])"#, "$1"),  // comma immediately followed by terminal punctuation
            (#"([.!?])\s*,"#, "$1"),  // terminal punctuation followed by a stray comma
            (#"\.{4,}"#, "..."),
            (#"(?<![.])\.\.(?![.])"#, "."),
            (#"^[,;:\s]+"#, ""),  // leading orphan punctuation
            (#"([,;:])(?=[A-Za-z])"#, "$1 "),  // missing space after comma/colon
            (#"([.!?])(?=[A-Z][a-z])"#, "$1 "),  // missing space between sentences
            (#"[ \t]{2,}"#, " "),
        ]
        for (pattern, template) in replacements {
            result = result.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    static func fixStandaloneI(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"(?<![\p{L}\p{N}_'./-])i(?=('m|'d|'ll|'ve)?(?![\p{L}\p{N}_./-]))"#,
            with: "I",
            options: .regularExpression
        )
    }

    public static func capitalizeSentences(_ text: String) -> String {
        var characters = Array(text)
        var capitalizeNext = true
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if capitalizeNext, character.isLetter {
                if character.isLowercase, !startsTechnicalToken(characters, at: index) {
                    // Some letters uppercase to two ("ﬁ" → "FI"); keep those as they are.
                    let upper = String(character).uppercased()
                    if upper.count == 1 { characters[index] = Character(upper) }
                }
                capitalizeNext = false
            } else if capitalizeNext, character.isNumber {
                capitalizeNext = false
            } else if ".?!".contains(character) {
                // Only treat as a sentence boundary if followed by whitespace (not "Next.js", "3.5").
                let nextIndex = index + 1
                if nextIndex >= characters.count || characters[nextIndex].isWhitespace {
                    capitalizeNext = true
                }
            } else if character == "\n" {
                capitalizeNext = true
            }
            index += 1
        }
        return String(characters)
    }

    /// Words like "iOS", "macOS", "npm", "eBay" keep their lowercase first letter.
    static func startsTechnicalToken(_ characters: [Character], at index: Int) -> Bool {
        var end = index
        while end < characters.count, !characters[end].isWhitespace { end += 1 }
        let word = String(characters[index..<end])
        let core = word.trimmingCharacters(in: .punctuationCharacters)
        if core.isEmpty { return false }
        if core.dropFirst().contains(where: { $0.isUppercase }) { return true }  // iOS, macOS, eBay
        if core.contains(where: { "./_@$#".contains($0) }) { return true }  // npm.js, snake_case, @user
        return lowercaseLeadingTerms.contains(core)
    }

    static let lowercaseLeadingTerms: Set<String> = ["npm", "git", "ls", "cd", "sudo", "pnpm", "yarn", "brew", "http", "https", "www"]

    static func ensureTerminalPunctuation(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return text }
        if ".?!:;…\"')]}".contains(last) || last.isNewline { return text }
        // Don't punctuate fragments like a single word or a URL.
        let wordCount = trimmed.split(separator: " ").count
        if wordCount < 3 { return text }
        if let lastWord = trimmed.split(separator: " ").last, lastWord.contains("/") || lastWord.contains("@") {
            return text
        }
        return trimmed + "."
    }

    // MARK: - Helpers

    static func splitTrailingPunctuation(_ token: String) -> (core: String, trailing: String) {
        var core = Substring(token)
        var trailing = ""
        while let last = core.last, ",.;:!?".contains(last) {
            trailing = String(last) + trailing
            core = core.dropLast()
        }
        return (String(core), trailing)
    }

    static func stripTrailingCommas(_ token: String) -> String {
        var token = token
        while token.last == "," || token.last == ";" { token.removeLast() }
        return token
    }
}
