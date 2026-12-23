import Foundation
import Testing
@testable import OriaCore

@Suite("Vocabulary")
struct VocabularyTests {
    @Test func automaticVariants() {
        let entry = VocabularyEntry(term: "Next.js")
        #expect(entry.matchPhrases.contains("next js"))
        #expect(entry.matchPhrases.contains("nextjs"))
        #expect(entry.matchPhrases.contains("next dot js"))
        #expect(VocabularyEntry(term: "Northwind").matchPhrases.contains("up merch"))
    }

    @Test func replacesSpokenFormsAndFixesCasing() {
        let replacer = VocabularyReplacer(entries: [
            VocabularyEntry(term: "Next.js"),
            VocabularyEntry(term: "Supabase", spokenForms: ["super base"]),
            VocabularyEntry(term: "shadcn"),
            VocabularyEntry(term: "Northwind"),
        ])
        #expect(replacer.apply(to: "We use next js and Super Base.") == "We use Next.js and Supabase.")
        #expect(replacer.apply(to: "Install Shadcn for up merch.") == "Install shadcn for Northwind.")
    }

    @Test func explicitReplacement() {
        let replacer = VocabularyReplacer(entries: [VocabularyEntry(term: "my email", replacement: "alex@example.com")])
        #expect(replacer.apply(to: "Send it to my email please.") == "Send it to alex@example.com please.")
    }

    @Test func doesNotReplaceInsideWordsUrlsOrEmails() {
        let replacer = VocabularyReplacer(entries: [VocabularyEntry(term: "Vercel"), VocabularyEntry(term: "Oria")])
        #expect(replacer.apply(to: "vocal oria") == "vocal Oria")
        #expect(replacer.apply(to: "Deploy at vercel.com or mail me@vercel") == "Deploy at vercel.com or mail me@vercel")
    }

    @Test func importPlainTextAndMerge() throws {
        let text = "# comment\nFigma\nsuper base => Supabase\n\n"
        let imported = VocabularyStore.parseImport(Data(text.utf8))
        #expect(imported.map(\.term) == ["Figma", "Supabase"])
        #expect(imported[1].spokenForms == ["super base"])
        let merged = VocabularyStore.merge([VocabularyEntry(term: "figma")], with: imported)
        #expect(merged.map(\.term) == ["figma", "Supabase"])
    }

    @Test func jsonRoundTrip() throws {
        let entries = [VocabularyEntry(term: "Claude", spokenForms: ["clawed"])]
        let decoded = try VocabularyStore.decode(VocabularyStore.encode(entries))
        // ISO-8601 export keeps whole seconds; everything else round-trips exactly.
        #expect(decoded.map(\.id) == entries.map(\.id))
        #expect(decoded.map(\.spokenForms) == entries.map(\.spokenForms))
        #expect(abs(decoded[0].createdAt.timeIntervalSince(entries[0].createdAt)) < 1)
    }
}

@Suite("Insertion formatting")
struct InsertionFormatterTests {
    let formatter = InsertionFormatter()

    @Test func emptyFieldAddsTrailingSpaceOnly() {
        #expect(formatter.format("Hey Kevin.", context: InsertionContext(textBefore: "", textAfter: "")) == "Hey Kevin. ")
    }

    @Test func unknownContextKeepsText() {
        #expect(formatter.format("Hello there.", context: .empty) == "Hello there. ")
    }

    @Test func afterSentenceAddsLeadingSpaceWhenMissing() {
        #expect(formatter.format("Next one.", context: InsertionContext(textBefore: "Done.", textAfter: "")) == " Next one. ")
        #expect(formatter.format("Next one.", context: InsertionContext(textBefore: "Done. ", textAfter: "")) == "Next one. ")
    }

    @Test func midSentenceLowercasesCommonWordsOnly() {
        let context = InsertionContext(textBefore: "I think ", textAfter: "")
        #expect(formatter.format("The plan works.", context: context) == "the plan works. ")
        #expect(formatter.format("Kevin, how are you?", context: InsertionContext(textBefore: "Hello ", textAfter: "")) == "Kevin, how are you? ")
        #expect(formatter.format("I agree.", context: context) == "I agree. ")
    }

    @Test func midSentenceBeforeLowercaseTextDropsPeriod() {
        let context = InsertionContext(textBefore: "We should talk to ", textAfter: " tomorrow")
        #expect(formatter.format("The team.", context: context) == "the team")
    }

    @Test func noSpaceBeforePunctuationOrAfterBracket() {
        #expect(formatter.format("Right", context: InsertionContext(textBefore: "(", textAfter: ")")) == "Right")
        #expect(formatter.format("and more", context: InsertionContext(textBefore: "apples", textAfter: ".")) == " and more")
    }

    @Test func newlineDoesNotGetTrailingSpace() {
        #expect(formatter.format("Line\n", context: InsertionContext(textBefore: "", textAfter: "")) == "Line\n")
    }

    @Test func respectsProtectedTerms() {
        let custom = InsertionFormatter(protectedTerms: ["The"])
        #expect(custom.format("The Band.", context: InsertionContext(textBefore: "I like ", textAfter: "")) == "The Band. ")
    }

    @Test func trailingSpaceCanBeDisabled() {
        let noSpace = InsertionFormatter(options: .init(smartCapitalization: true, insertTrailingSpace: false))
        #expect(noSpace.format("Hi.", context: InsertionContext(textBefore: "", textAfter: "")) == "Hi.")
        #expect(noSpace.format("Hi", context: InsertionContext(textBefore: "", textAfter: "there")) == "Hi ")
    }
}

@Suite("Correction learning")
struct CorrectionDetectorTests {
    @Test(arguments: [
        ("We deploy on Super Base today.", "We deploy on Supabase today.", "Super Base", "Supabase"),
        ("Use next js for the site.", "Use Next.js for the site.", "next js", "Next.js"),
        ("Send it to up merch.", "Send it to Northwind.", "up merch", "Northwind"),
        ("The Versal deploy failed.", "The Vercel deploy failed.", "Versal", "Vercel"),
        ("Ping priya about it.", "Ping Priya about it.", "priya", "Priya"),
    ])
    func detectsTermFixes(inserted: String, current: String, heard: String, corrected: String) {
        #expect(CorrectionDetector.detect(inserted: inserted, current: current) == .init(heard: heard, corrected: corrected))
    }

    @Test func toleratesTextTypedAfterTheDictation() {
        let result = CorrectionDetector.detect(
            inserted: "We deploy on Super Base today.", current: "We deploy on Supabase today. And more text here")
        #expect(result == .init(heard: "Super Base", corrected: "Supabase"))
    }

    @Test(arguments: [
        ("Let's meet Thursday.", "Let's meet Friday."),  // content change
        ("I left their bag.", "I left there bag."),  // everyday word
        ("Their bag is here.", "There bag is here."),  // homophone at sentence start
        ("This is fine.", "This is fine."),  // unchanged
        ("This is fine.", "This is fine. More typing"),  // only extended
        ("Hello team, the launch is next week.", "Completely different sentence now."),  // rewrite
        ("Make it blue.", "Make it big and bold and blue."),  // too many words
    ])
    func ignoresNonTermEdits(inserted: String, current: String) {
        #expect(CorrectionDetector.detect(inserted: inserted, current: current) == nil)
    }

    @Test func skipsKnownTerms() {
        #expect(CorrectionDetector.detect(inserted: "Use super base.", current: "Use Supabase.", knownTerms: ["Supabase"]) == nil)
    }
}
