import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import OriaCore

/// AI cleanup with a local MLX language model ("Oria Writer").
///
/// Latency comes from two things: the model stays loaded between dictations (it's unloaded
/// after a period of inactivity or on memory pressure), and the system prompt + worked
/// examples for each mode are prefilled once into a KV cache. A dictation then only
/// tokenizes and prefills its own words before greedy decoding.
public actor MLXCleanupProvider: TextRewritingProvider {
    public nonisolated let identifier: String
    public nonisolated let displayName: String

    private let descriptor: LanguageModelDescriptor
    private let store: LanguageModelStore
    private let idleTimeout: Duration
    private var container: ModelContainer?
    private var loading: Task<ModelContainer, Error>?
    private var prefixes: [PrefixKey: PrefixCache] = [:]
    /// Least recently used first.
    private var prefixOrder: [PrefixKey] = []
    /// Prefixes being built, so concurrent requests (key-down warm-up and key-up cleanup)
    /// share one prefill instead of running two.
    private var building: [PrefixKey: Task<PrefixCache, Error>] = [:]
    /// Bumped by `unload()`, so a load or prefix build that finishes afterwards is discarded
    /// instead of bringing the model back.
    private var generation = 0
    private var idleTask: Task<Void, Never>?

    /// Each prefix is a prefilled KV cache of the instructions and examples (~100 MB for this
    /// model); keep the two most recently used modes.
    private static let maximumPrefixes = 2
    private let logger = OriaLog.logger(.ai)

    /// The cached prompt depends only on the mode; dictionary terms for a dictation go in its
    /// own (uncached) message, so editing the dictionary never invalidates the cache.
    struct PrefixKey: Hashable {
        let mode: DictationMode
    }

    public init(model: LanguageModelID = LanguageModelCatalog.defaultModel, store: LanguageModelStore, idleTimeout: Duration = .seconds(15 * 60)) {
        let descriptor = LanguageModelCatalog.descriptor(for: model)
        self.descriptor = descriptor
        self.identifier = descriptor.id.rawValue
        self.displayName = descriptor.friendlyName
        self.store = store
        self.idleTimeout = idleTimeout
    }

    public func prepare() async throws {
        try await prepare(mode: .natural)
    }

    /// Loads the model and prefills the prompt prefix for `mode` so the next dictation is fast.
    public func prepare(mode: DictationMode) async throws {
        let container = try await loadedContainer()
        _ = try await prefix(for: PrefixKey(mode: mode), container: container)
        scheduleIdleUnload()
    }

    public func process(_ request: TextProcessingRequest) async throws -> String {
        let container = try await loadedContainer()
        let key = PrefixKey(mode: request.mode)
        let cached = try await prefix(for: key, container: container)
        try Task.checkCancellation()

        let dictation = request.text
        let spellings = request.vocabulary
        // Cleanup never makes text much longer: stop as soon as the output runs past what the
        // output guard would accept anyway, instead of decoding to the token limit.
        let inputWords = dictation.split(whereSeparator: \.isWhitespace).count
        let wordLimit = Int((Double(inputWords) * 1.6).rounded(.up)) + 8
        let started = Date()
        let output: String = try await container.perform { context in
            let dictationTokens = context.tokenizer.encode(text: dictation, addSpecialTokens: false).count
            let suffix = context.tokenizer.encode(
                text: cached.userHead(spellings: spellings) + dictation + cached.userTail, addSpecialTokens: false)
            // Room for the cleaned text (about as long as the dictation) plus formatting.
            let parameters = GenerateParameters(maxTokens: dictationTokens * 3 / 2 + 48, temperature: 0)
            let cache = cached.cache.map { $0.copy() }
            var text = ""
            var stopReason: GenerateStopReason?
            let stream = try MLXLMCommon.generate(
                input: LMInput(tokens: MLXArray(suffix)), cache: cache, parameters: parameters, context: context)
            for await event in stream {
                switch event {
                case .chunk(let piece):
                    text += piece
                    if piece.contains(where: \.isWhitespace), text.split(whereSeparator: \.isWhitespace).count > wordLimit {
                        // Ending the loop cancels generation.
                        throw TextProcessingError.generationFailed("output ran longer than the dictation")
                    }
                case .info(let info):
                    stopReason = info.stopReason
                default:
                    break
                }
            }
            // Hitting the token limit means the text was cut off; never hand back a fragment.
            if stopReason == .length {
                throw TextProcessingError.generationFailed("output was cut off")
            }
            return text
        }
        logger.info("Oria Writer cleaned \(OriaLog.redacted(dictation), privacy: .public) in \(Int(Date().timeIntervalSince(started) * 1000))ms")
        scheduleIdleUnload()
        return Self.stripArtifacts(output)
    }

    /// Edits `selection` per a spoken instruction. Not prefix-cached: edits are occasional.
    public func rewrite(_ selection: String, instruction: String) async throws -> String {
        let container = try await loadedContainer()
        var messages: [Chat.Message] = [.system(CleanupPrompts.rewriteInstructions)]
        for example in CleanupPrompts.rewriteExamples {
            messages.append(.user(CleanupPrompts.rewriteMessage(selection: example.selection, instruction: example.instruction)))
            messages.append(.assistant(example.output))
        }
        messages.append(.user(CleanupPrompts.rewriteMessage(selection: selection, instruction: instruction)))
        let input = UserInput(chat: messages, additionalContext: descriptor.disablesThinking ? ["enable_thinking": false] : nil)
        let parameters = GenerateParameters(maxTokens: min(2048, selection.count / 2 + 256), temperature: 0)
        let started = Date()
        let output: String = try await container.perform(nonSendable: input) { context, input in
            let prepared = try await context.processor.prepare(input: input)
            var text = ""
            for await event in try MLXLMCommon.generate(input: prepared, parameters: parameters, context: context) {
                if case .chunk(let piece) = event { text += piece }
            }
            return text
        }
        logger.info("Oria Writer edited \(OriaLog.redacted(selection), privacy: .public) in \(Int(Date().timeIntervalSince(started) * 1000))ms")
        scheduleIdleUnload()
        return Self.stripArtifacts(output)
    }

    public func unload() async {
        generation += 1
        idleTask?.cancel()
        idleTask = nil
        loading?.cancel()
        loading = nil
        building.values.forEach { $0.cancel() }
        building = [:]
        prefixes = [:]
        prefixOrder = []
        container = nil
        Memory.clearCache()
        logger.info("Oria Writer unloaded")
    }

    // MARK: - Loading

    private func loadedContainer() async throws -> ModelContainer {
        if let container { return container }
        if let loading { return try await loading.value }
        guard store.isDownloaded(descriptor.id) else { throw LanguageModelError.notDownloaded }

        let descriptor = self.descriptor
        let directory = store.directory
        let revision = store.installedRevision(descriptor.id) ?? descriptor.revision
        let task = Task<ModelContainer, Error> {
            // Keep MLX's buffer cache small so an idle Oria doesn't hold extra GPU memory.
            Memory.cacheLimit = 64 * 1_048_576
            return try await LLMModelFactory.shared.loadContainer(
                from: HubDownloader(cacheDirectory: directory, allowNetwork: false),
                using: TransformersTokenizerLoader(),
                configuration: ModelConfiguration(
                    id: descriptor.repository, revision: revision, extraEOSTokens: ["<|im_end|>"]),
                progressHandler: { _ in })
        }
        loading = task
        let generation = self.generation
        let started = Date()
        let loaded: ModelContainer
        do {
            loaded = try await task.value
        } catch {
            if self.generation == generation { loading = nil }
            throw error
        }
        // Unloaded while loading (e.g. memory pressure): don't bring the model back.
        guard self.generation == generation else { throw CancellationError() }
        loading = nil
        container = loaded
        logger.info("Oria Writer loaded in \(Int(Date().timeIntervalSince(started) * 1000))ms")
        return loaded
    }

    private func scheduleIdleUnload() {
        idleTask?.cancel()
        let timeout = idleTimeout
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            await self?.unload()
        }
    }

    // MARK: - Prompt prefix cache

    private func prefix(for key: PrefixKey, container: ModelContainer) async throws -> PrefixCache {
        if let cached = prefixes[key] {
            prefixOrder.removeAll { $0 == key }
            prefixOrder.append(key)
            return cached
        }
        if let inFlight = building[key] { return try await inFlight.value }
        let disablesThinking = descriptor.disablesThinking
        let task = Task { try await Self.buildPrefix(key: key, container: container, disablesThinking: disablesThinking) }
        building[key] = task
        let generation = self.generation
        let built: PrefixCache
        do {
            built = try await task.value
        } catch {
            if self.generation == generation { building[key] = nil }
            throw error
        }
        guard self.generation == generation else { throw CancellationError() }
        building[key] = nil
        prefixes[key] = built
        prefixOrder.removeAll { $0 == key }
        prefixOrder.append(key)
        while prefixOrder.count > Self.maximumPrefixes {
            prefixes[prefixOrder.removeFirst()] = nil
        }
        return built
    }

    static func messages(for key: PrefixKey, dictation: String) -> [Chat.Message] {
        var messages: [Chat.Message] = [.system(CleanupPrompts.instructions(for: key.mode))]
        for example in CleanupPrompts.examples(for: key.mode) {
            messages.append(.user(CleanupPrompts.exampleUserMessage(for: example)))
            messages.append(.assistant(example.output))
        }
        messages.append(.user(CleanupPrompts.userMessage(for: dictation)))
        return messages
    }

    /// Prefills everything before the dictation text. The prefix is found as the common token
    /// prefix of two renders with different dictations, and the text around the dictation is
    /// recovered so later requests only tokenize their own words.
    static func buildPrefix(key: PrefixKey, container: ModelContainer, disablesThinking: Bool) async throws -> PrefixCache {
        let additionalContext: [String: any Sendable]? = disablesThinking ? ["enable_thinking": false] : nil
        let parameters = GenerateParameters(maxTokens: 1, temperature: 0)
        return try await container.perform { context in
            func tokens(_ dictation: String) async throws -> [Int] {
                let input = UserInput(chat: messages(for: key, dictation: dictation), additionalContext: additionalContext)
                return try await context.processor.prepare(input: input).text.tokens.asArray(Int.self)
            }
            let first = try await tokens("alpha")
            let second = try await tokens("bravo")
            // Back off two tokens so the "<dictation>" boundary is re-tokenized with the text.
            let count = max(0, zip(first, second).prefix { $0 == $1 }.count - 2)
            let prefixTokens = Array(first[..<count])

            let sentinel = "QZXJ"
            let rendered = context.tokenizer.decode(tokenIds: try await tokens(sentinel))
            let prefixText = context.tokenizer.decode(tokenIds: prefixTokens)
            guard let range = rendered.range(of: sentinel), rendered.hasPrefix(prefixText) else {
                throw TextProcessingError.generationFailed("Unexpected chat template")
            }
            let headStart = rendered.index(rendered.startIndex, offsetBy: prefixText.count)
            let cache = context.model.newCache(parameters: parameters)
            _ = try TokenIterator(input: LMInput(tokens: MLXArray(prefixTokens)), model: context.model, cache: cache, parameters: parameters)
            eval(cache)
            return PrefixCache(
                cache: cache,
                userHead: String(rendered[headStart..<range.lowerBound]),
                userTail: String(rendered[range.upperBound...]))
        }
    }

    static func stripArtifacts(_ text: String) -> String {
        var result = text
        if let end = result.range(of: "</think>") { result = String(result[end.upperBound...]) }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A prefilled prompt prefix. KVCache isn't Sendable; it's only read (copied) inside
/// `ModelContainer.perform`, which serializes access.
final class PrefixCache: @unchecked Sendable {
    let cache: [KVCache]
    let userHead: String
    let userTail: String

    /// The user-message head with the dictation's preferred spellings on their own line, in
    /// the same form as `CleanupPrompts.userMessage(for:vocabulary:)`.
    func userHead(spellings: [String]) -> String {
        guard !spellings.isEmpty, let marker = userHead.range(of: "<dictation>", options: .backwards) else { return userHead }
        return String(userHead[..<marker.lowerBound]) + CleanupPrompts.spellingsLine(spellings) + String(userHead[marker.lowerBound...])
    }

    init(cache: [KVCache], userHead: String, userTail: String) {
        self.cache = cache
        self.userHead = userHead
        self.userTail = userTail
    }
}
