import Foundation
import Testing
@testable import OriaCore

@Suite("Snippets")
struct SnippetTests {
    let calendar = Snippet(trigger: "my calendar link", expansion: "https://cal.com/alex/30min")
    let address = Snippet(trigger: "my address", expansion: "123 Market St\nSan Francisco, CA 94103")
    let workEmail = Snippet(trigger: "my work email", expansion: "alex@example.com")
    let email = Snippet(trigger: "my email", expansion: "alex@example.com")

    @Test func wholeUtteranceIsInsertedVerbatim() async throws {
        let processor = TranscriptPostProcessor(options: .init(mode: .natural), snippets: SnippetExpander(snippets: [address]))
        let result = try await processor.process(rawTranscript: "My address.", provider: nil, context: InsertionContext(textBefore: "", textAfter: ""))
        #expect(result.cleanedText == "123 Market St\nSan Francisco, CA 94103")
        #expect(result.insertionText == "123 Market St\nSan Francisco, CA 94103 ")
        #expect(result.processorIdentifier == "snippet")
    }

    @Test func inlineTriggerExpands() async throws {
        let processor = TranscriptPostProcessor(options: .init(mode: .natural), snippets: SnippetExpander(snippets: [calendar]))
        let result = try await processor.process(rawTranscript: "Um, you can book time with my calendar link, thanks.", provider: nil)
        #expect(result.cleanedText == "You can book time with https://cal.com/alex/30min, thanks.")
        #expect(result.snippetsUsed == ["my calendar link"])
    }

    @Test func recognizerPunctuationInsideTriggerStillMatches() {
        let expander = SnippetExpander(snippets: [calendar])
        #expect(expander.wholeUtteranceMatch("My calendar, link!") == calendar)
        #expect(expander.protect("Here's my calendar. Link for you").expansions.count == 1)
    }

    @Test func longestTriggerWins() {
        let expander = SnippetExpander(snippets: [email, workEmail])
        let protected = expander.protect("Reply to my work email or my email.")
        #expect(SnippetExpander.restore(protected.text, expansions: protected.expansions) == "Reply to alex@example.com or alex@example.com.")
    }

    @Test func doesNotMatchInsideWords() {
        let expander = SnippetExpander(snippets: [Snippet(trigger: "sig block", expansion: "— F")])
        #expect(expander.protect("The big sig blocker").expansions.isEmpty)
    }

    @Test func aiOutputMustKeepPlaceholders() async throws {
        let dropping = StubProvider { _ in "Please book time with me, thanks." }
        let keeping = StubProvider { request in request.text.replacingOccurrences(of: "please", with: "Please") }
        let expander = SnippetExpander(snippets: [calendar])
        let processor = TranscriptPostProcessor(options: .init(mode: .natural), snippets: expander)
        let dropped = try await processor.process(rawTranscript: "please book time with my calendar link thanks", provider: dropping)
        #expect(dropped.cleanedText.contains("https://cal.com/alex/30min"))
        #expect(dropped.processorIdentifier == "rules")
        let kept = try await processor.process(rawTranscript: "please book time with my calendar link thanks", provider: keeping)
        #expect(kept.cleanedText.contains("https://cal.com/alex/30min"))
        #expect(kept.processorIdentifier == "stub")
    }

    @Test func expansionIsNotReformatted() async throws {
        let snippet = Snippet(trigger: "my sign off", expansion: "the Oria team")
        let processor = TranscriptPostProcessor(options: .init(mode: .natural), snippets: SnippetExpander(snippets: [snippet]))
        let result = try await processor.process(rawTranscript: "Thanks from my sign off.", provider: nil)
        #expect(result.cleanedText == "Thanks from the Oria team.")
    }

    @Test func validation() {
        #expect(Snippet.validationMessage(trigger: "email", expansion: "x", existing: []) != nil)
        #expect(Snippet.validationMessage(trigger: "", expansion: "x", existing: []) != nil)
        #expect(Snippet.validationMessage(trigger: "my email", expansion: " ", existing: []) != nil)
        #expect(Snippet.validationMessage(trigger: "My Email!", expansion: "x", existing: [email]) != nil)
        #expect(Snippet.validationMessage(trigger: "my email", expansion: "x", existing: [email], editingID: email.id) == nil)
        #expect(Snippet.validationMessage(trigger: "zoom room", expansion: "https://zoom.us/j/1", existing: []) == nil)
    }

    @Test func storeRoundTripAndMerge() throws {
        let decoded = try SnippetStore.decode(SnippetStore.encode([calendar, address]))
        #expect(decoded.map(\.expansion) == [calendar.expansion, address.expansion])
        let merged = SnippetStore.merge([calendar], with: [Snippet(trigger: "My Calendar Link", expansion: "other"), address])
        #expect(merged.map(\.trigger) == ["my calendar link", "my address"])
    }
}
