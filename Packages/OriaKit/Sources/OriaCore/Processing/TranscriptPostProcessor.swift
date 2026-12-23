import Foundation

/// Turns a raw transcript into the exact text to insert.
///
/// Pipeline: spoken commands → dictionary → deterministic cleanup → optional AI cleanup
/// (validated by `OutputGuard`) → dictionary again → context-aware spacing/capitalization.
public struct TranscriptPostProcessor: Sendable {
    public struct Options: Sendable {
        public var mode: DictationMode
        public var aiCleanupEnabled: Bool
        public var spokenCommandsEnabled: Bool
        public var formatting: InsertionFormatter.Options

        public init(
            mode: DictationMode = .natural,
            aiCleanupEnabled: Bool = true,
            spokenCommandsEnabled: Bool = true,
            formatting: InsertionFormatter.Options = .init()
        ) {
            self.mode = mode
            self.aiCleanupEnabled = aiCleanupEnabled
            self.spokenCommandsEnabled = spokenCommandsEnabled
            self.formatting = formatting
        }
    }

    public struct Result: Sendable {
        /// Text ready to insert, including any leading/trailing spacing.
        public let insertionText: String
        /// Cleaned text without context spacing (stored in history).
        public let cleanedText: String
        /// Identifier of the stage that produced `cleanedText` ("rules" or an AI provider id).
        public let processorIdentifier: String
        public let aiLatency: TimeInterval?
        /// Why AI output was discarded, if it was.
        public let aiFallbackReason: String?
        /// Triggers of the snippets that were expanded.
        public let snippetsUsed: [String]
    }

    /// Dictations this short gain nothing from a language model.
    static let minimumWordsForAI = 3
    /// Longer dictations are cleaned with rules: an on-device model would take many seconds,
    /// and long outputs are where small models drift. (~3 minutes of speech.)
    static let maximumWordsForAI = 450

    /// Dictionary terms that occur in `text` (case-insensitively), in order of appearance, at
    /// most 20: the model is told to keep exactly these spellings. Sending the whole dictionary
    /// would bury the relevant terms (and the model can't use terms that aren't in the text).
    static func relevantTerms(_ terms: Set<String>, in text: String) -> [String] {
        let string = text as NSString
        return terms
            .compactMap { term -> (term: String, location: Int)? in
                let range = string.range(of: term, options: .caseInsensitive)
                return range.location == NSNotFound ? nil : (term, range.location)
            }
            .sorted { $0.location != $1.location ? $0.location < $1.location : $0.term < $1.term }
            .prefix(20)
            .map(\.term)
    }

    public let options: Options
    public let replacer: VocabularyReplacer
    public let snippets: SnippetExpander

    public init(
        options: Options,
        replacer: VocabularyReplacer = VocabularyReplacer(entries: []),
        snippets: SnippetExpander = SnippetExpander(snippets: [])
    ) {
        self.options = options
        self.replacer = replacer
        self.snippets = snippets
    }

    public func process(
        rawTranscript: String,
        provider: (any TextProcessingProvider)?,
        context: InsertionContext = .empty
    ) async throws -> Result {
        var text = RuleBasedCleaner.normalizeWhitespace(rawTranscript)

        // The whole dictation is a snippet trigger: insert the saved text exactly as written.
        if let snippet = snippets.wholeUtteranceMatch(text) {
            let formatter = InsertionFormatter(
                options: .init(smartCapitalization: false, insertTrailingSpace: options.formatting.insertTrailingSpace))
            return Result(
                insertionText: formatter.format(snippet.expansion, context: context),
                cleanedText: snippet.expansion,
                processorIdentifier: "snippet",
                aiLatency: nil,
                aiFallbackReason: nil,
                snippetsUsed: [snippet.trigger])
        }

        // Triggers inside a sentence become placeholders so cleanup can't alter the saved text.
        let protected = snippets.protect(text)
        text = protected.text
        let expansions = protected.expansions

        if options.spokenCommandsEnabled {
            text = SpokenCommands.apply(text)
        }
        text = replacer.apply(to: text)
        let baseline = RuleBasedCleaner.clean(text, mode: options.mode)

        var cleaned = baseline
        var processor = "rules"
        var aiLatency: TimeInterval?
        var fallbackReason: String?

        let wordCount = baseline.split(whereSeparator: { $0.isWhitespace }).count
        if options.aiCleanupEnabled, provider != nil, wordCount > Self.maximumWordsForAI {
            fallbackReason = "dictation too long for AI cleanup (\(wordCount) words)"
        } else if options.aiCleanupEnabled, let provider, wordCount >= Self.minimumWordsForAI {
            let request = TextProcessingRequest(
                text: baseline,
                mode: options.mode,
                vocabulary: Self.relevantTerms(replacer.protectedTerms, in: baseline),
                context: context
            )
            let started = Date()
            do {
                let output = try await provider.process(request)
                aiLatency = Date().timeIntervalSince(started)
                // The guard allows any dictionary word, not just those sent to the model.
                switch OutputGuard.validate(output: output, input: baseline, mode: options.mode, vocabulary: Array(replacer.protectedTerms)) {
                case .accept(let accepted) where expansions.keys.allSatisfy(accepted.contains):
                    cleaned = accepted
                    processor = provider.identifier
                case .accept:
                    fallbackReason = "snippet placeholder was altered"
                case .reject(let reason):
                    fallbackReason = reason
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                aiLatency = Date().timeIntervalSince(started)
                fallbackReason = error.localizedDescription
            }
        }

        try Task.checkCancellation()
        cleaned = replacer.apply(to: cleaned)
        if options.mode != .verbatim, options.mode != .developer {
            cleaned = TimeFormatter.format(cleaned)
        }
        if let bundle = context.bundleIdentifier, ApplicationRules.terminalBundleIdentifiers.contains(bundle) {
            // In a shell, `backticks` are command substitution — never type them.
            cleaned = cleaned.replacingOccurrences(of: "`", with: "")
        }
        // Rules never drop placeholders, so restoring can only fail on already-rejected AI output.
        cleaned = SnippetExpander.restore(cleaned, expansions: expansions)
            ?? SnippetExpander.restore(baseline, expansions: expansions) ?? cleaned
        // Snippet text keeps its own casing even at the start of the insertion.
        let snippetStarts = Set(expansions.values.compactMap { $0.split(separator: " ").first.map(String.init) })
        let formatter = InsertionFormatter(options: options.formatting, protectedTerms: replacer.protectedTerms.union(snippetStarts))
        let insertion = formatter.format(cleaned, context: context)
        return Result(
            insertionText: insertion,
            cleanedText: cleaned,
            processorIdentifier: processor,
            aiLatency: aiLatency,
            aiFallbackReason: fallbackReason,
            snippetsUsed: expansions.isEmpty ? [] : snippets.triggers(in: rawTranscript)
        )
    }
}
