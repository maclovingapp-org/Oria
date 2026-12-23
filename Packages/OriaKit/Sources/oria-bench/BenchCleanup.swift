import Foundation
import OriaCore
import OriaEngines
import OriaLLM

enum BenchCleanupProviders {
    static let names = ["rules", "apple", "writer"]

    static func make(_ name: String) throws -> any TextProcessingProvider {
        switch name {
        case "rules": return RuleBasedTextProcessor()
        case "apple":
            let availability = AppleFoundationModelProvider.availability
            guard availability == .available else { throw TextProcessingError.unavailable(availability.explanation) }
            return AppleFoundationModelProvider()
        case "writer":
            let store = LanguageModelStore()
            guard store.isDownloaded(LanguageModelCatalog.defaultModel) else { throw LanguageModelError.notDownloaded }
            return MLXCleanupProvider(store: store)
        default:
            throw TextProcessingError.unavailable("Unknown provider '\(name)'")
        }
    }
}

enum BenchCleanup {
    static func runSingle(provider name: String, mode: DictationMode, text: String) async throws {
        let provider = try BenchCleanupProviders.make(name)
        try await provider.prepare()
        let started = Date()
        let raw = try await provider.process(TextProcessingRequest(text: text, mode: mode))
        print(String(format: "raw (%.0fms): %@", Date().timeIntervalSince(started) * 1000, raw))
        let processor = TranscriptPostProcessor(options: .init(mode: mode))
        let result = try await processor.process(rawTranscript: text, provider: provider)
        print("final [\(result.processorIdentifier)]: \(result.cleanedText)")
        if let reason = result.aiFallbackReason { print("fallback: \(reason)") }
    }

    static func runRewrite(provider name: String, instruction: String, selection: String) async throws {
        guard let provider = try BenchCleanupProviders.make(name) as? any TextRewritingProvider else {
            throw TextProcessingError.unavailable("\(name) can't edit text")
        }
        try await provider.prepare()
        let started = Date()
        let output = try await provider.rewrite(selection, instruction: instruction)
        print(String(format: "%.0fms", Date().timeIntervalSince(started) * 1000))
        switch OutputGuard.validateRewrite(output: output, selection: selection) {
        case .accept(let text): print(text)
        case .reject(let reason): print("rejected: \(reason)\n\(output)")
        }
    }

    /// Checks that AI cleanup keeps snippet placeholders so expansions survive verbatim.
    static func runSnippets(provider name: String) async throws {
        let provider = try BenchCleanupProviders.make(name)
        try await provider.prepare()
        let expander = SnippetExpander(snippets: [
            Snippet(trigger: "my calendar link", expansion: "https://cal.com/alex/30min"),
            Snippet(trigger: "my address", expansion: "123 Market St, San Francisco"),
        ])
        let inputs: [(DictationMode, String)] = [
            (.natural, "Hey Sam, um, you can grab a slot on my calendar link whenever works."),
            (.professional, "hi Dana just send the contract to my address and uh let me know when it ships"),
            (.message, "yeah here's my calendar link actually no send them my address"),
            (.developer, "put my calendar link in the readme under the contact section"),
        ]
        var kept = 0
        for (mode, input) in inputs {
            let processor = TranscriptPostProcessor(options: .init(mode: mode), snippets: expander)
            let result = try await processor.process(rawTranscript: input, provider: provider)
            if result.processorIdentifier == provider.identifier { kept += 1 }
            print("[\(mode.rawValue)] \(result.processorIdentifier)\(result.aiFallbackReason.map { " (fallback: \($0))" } ?? "")")
            print("   \(result.cleanedText)")
        }
        print("AI output kept placeholders in \(kept)/\(inputs.count)")
    }

    static func runSuite(provider name: String) async throws {
        let provider = try BenchCleanupProviders.make(name)
        let loadStart = Date()
        try await provider.prepare()
        print(String(format: "provider %@ prepared in %.0fms\n", name, Date().timeIntervalSince(loadStart) * 1000))

        var passed = 0
        var latencies: [TimeInterval] = []
        for testCase in CleanupEvaluationSuite.cases {
            let processor = TranscriptPostProcessor(
                options: .init(mode: testCase.mode), replacer: VocabularyReplacer(entries: testCase.vocabulary))
            let started = Date()
            let result = try await processor.process(rawTranscript: testCase.input, provider: provider)
            let elapsed = Date().timeIntervalSince(started)
            latencies.append(elapsed)
            let outcome = CleanupEvaluationSuite.evaluate(testCase, output: result.cleanedText)
            if outcome.passed { passed += 1 }
            print(String(format: "%@ %-28@ %5.0fms [%@]", outcome.passed ? "PASS" : "FAIL", testCase.name as NSString, elapsed * 1000, result.processorIdentifier))
            print("     in:  \(testCase.input)")
            print("     out: \(result.cleanedText)")
            if let reason = result.aiFallbackReason { print("     fallback: \(reason)") }
            if !outcome.passed { print("     why: \(outcome.failures.joined(separator: ", "))") }
        }
        let sorted = latencies.sorted()
        let median = sorted[sorted.count / 2]
        print(String(format: "\n%d/%d passed. median %.0fms, max %.0fms, peak memory %@", passed, CleanupEvaluationSuite.cases.count, median * 1000, (sorted.last ?? 0) * 1000, ByteCountFormatter.string(fromByteCount: MemoryFootprint.peak(), countStyle: .memory)))
    }
}
