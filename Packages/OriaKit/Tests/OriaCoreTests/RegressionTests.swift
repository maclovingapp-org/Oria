import Foundation
import Testing
@testable import OriaCore

/// Bugs found in the 2026-10 audit; each test pins the fixed behaviour.
@Suite("Audit regressions")
struct AuditRegressionTests {
    @Test func decimalsAreNeverTreatedAsTimes() {
        #expect(TimeFormatter.format("The call lasted about 1.5 hours.") == "The call lasted about 1.5 hours.")
        #expect(TimeFormatter.format("Let's meet at 3.30 tomorrow.") == "Let's meet at 3.30 tomorrow.")
    }

    @Test func spokenTimesStillFormat() {
        #expect(TimeFormatter.format("Let's meet around three tomorrow.") == "Let's meet around 3:00 tomorrow.")
        #expect(TimeFormatter.format("Version 2.5 ships. Call me at 4 today.") == "Version 2.5 ships. Call me at 4:00 today.")
    }

    @Test func capitalizingLettersWithMultiCharacterUppercaseDoesNotCrash() {
        #expect(RuleBasedCleaner.capitalizeSentences("ﬁne. ok") == "ﬁne. Ok")
        #expect(RuleBasedCleaner.capitalizeSentences("և hello") == "և hello")
    }

    @Test func dictatedOpeningPhraseIsKept() {
        let text = "Here's the plan: we ship Monday and test Tuesday."
        #expect(OutputGuard.validate(output: text, input: text, mode: .natural) == .accept(text))
        let okay = "Okay, the address is: 12 Main Street, Springfield."
        #expect(OutputGuard.validate(output: okay, input: okay, mode: .natural) == .accept(okay))
    }

    @Test func modelPreambleIsStillRemoved() {
        let verdict = OutputGuard.validate(
            output: "Here's the cleaned text: We ship Monday and test Tuesday.",
            input: "we ship monday and test tuesday", mode: .natural)
        #expect(verdict == .accept("We ship Monday and test Tuesday."))
    }

    @Test func unreadableDataFileIsSetAsideNotOverwritten() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("oria-aside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Vocabulary.json")
        try Data("{ not json".utf8).write(to: url)
        let store = VocabularyStore(url: url)
        #expect(throws: (any Error).self) { try store.load() }
        let kept = try #require(OriaPaths.setAsideUnreadable(url, now: Date(timeIntervalSince1970: 100)))
        #expect(kept.lastPathComponent == "Vocabulary.unreadable-100.json")
        #expect(try Data(contentsOf: kept) == Data("{ not json".utf8))
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func onlyDictionaryTermsInTheDictationAreSentToTheModel() {
        let terms: Set<String> = Set((1...60).map { "Alpha\($0)" } + ["Supabase", "Northwind", "Kubernetes"])
        let relevant = TranscriptPostProcessor.relevantTerms(terms, in: "Deploy Northwind to supabase, then check.")
        #expect(relevant == ["Northwind", "Supabase"])
        #expect(CleanupPrompts.userMessage(for: "hi", vocabulary: relevant)
            == "Preferred spellings: Northwind, Supabase\n<dictation>hi</dictation>")
        #expect(CleanupPrompts.userMessage(for: "hi") == "<dictation>hi</dictation>")
    }
}
