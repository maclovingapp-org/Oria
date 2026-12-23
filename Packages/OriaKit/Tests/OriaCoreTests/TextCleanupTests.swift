import Testing
@testable import OriaCore

@Suite("Rule-based cleanup")
struct RuleBasedCleanerTests {
    @Test func removesHesitationsAndKeepsCapitalization() {
        #expect(RuleBasedCleaner.clean("Um, I think we should, uh, ship it on Monday.", mode: .natural) == "I think we should ship it on Monday.")
    }

    @Test func removesCommaWrappedFiller() {
        #expect(RuleBasedCleaner.clean("Hey, are you, uh, free for lunch?", mode: .message) == "Hey, are you free for lunch?")
        #expect(RuleBasedCleaner.clean("Hey Kevin, um, I looked at it.", mode: .natural) == "Hey Kevin, I looked at it.")
    }

    @Test func collapsesStutters() {
        #expect(RuleBasedCleaner.clean("The the report is ready.", mode: .natural) == "The report is ready.")
        #expect(RuleBasedCleaner.clean("I, I think so.", mode: .natural) == "I think so.")
    }

    @Test func keepsLegitimateRepeats() {
        #expect(RuleBasedCleaner.clean("I know that that is very very true.", mode: .natural) == "I know that that is very very true.")
    }

    @Test func verbatimKeepsFillers() {
        #expect(RuleBasedCleaner.clean("so um I think I think we go", mode: .verbatim) == "So um I think I think we go")
    }

    @Test func capitalizesSentencesButNotTechnicalTokens() {
        #expect(RuleBasedCleaner.capitalizeSentences("hello. iOS is great. npm install works.") == "Hello. iOS is great. npm install works.")
        #expect(RuleBasedCleaner.capitalizeSentences("use next.js here") == "Use next.js here")
    }

    @Test func fixesStandaloneI() {
        #expect(RuleBasedCleaner.clean("i think i'm right", mode: .natural) == "I think I'm right.")
    }

    @Test func addsTerminalPunctuationOnlyToSentences() {
        #expect(RuleBasedCleaner.clean("this is a sentence", mode: .natural) == "This is a sentence.")
        #expect(RuleBasedCleaner.clean("Thanks", mode: .natural) == "Thanks")
        #expect(RuleBasedCleaner.clean("check out example.com/docs", mode: .natural) == "Check out example.com/docs")
        #expect(RuleBasedCleaner.clean("see you soon", mode: .message) == "See you soon")
    }

    @Test func fixesPunctuationSpacing() {
        #expect(RuleBasedCleaner.clean("Hello , world !", mode: .natural) == "Hello, world!")
        #expect(RuleBasedCleaner.clean("A ( note ) here.", mode: .natural) == "A (note) here.")
    }

    @Test func preservesNumbersAndLineBreaks() {
        #expect(RuleBasedCleaner.clean("Buy 3 apples.\nThen 2.5 kilos of rice.", mode: .natural) == "Buy 3 apples.\nThen 2.5 kilos of rice.")
    }
}

@Suite("Self-corrections")
struct SelfCorrectionTests {
    @Test(arguments: [
        ("Let's meet Thursday afternoon. Actually, Friday afternoon around three.", "Let's meet Friday afternoon around three."),
        ("Let's meet Thursday afternoon actually Friday afternoon around 3.", "Let's meet Friday afternoon around 3."),
        ("Schedule it for Thursday, actually Friday afternoon.", "Schedule it for Friday afternoon."),
        ("I'll send it tomorrow. Actually send it today.", "I'll send it today."),
        ("The meeting is on Monday, sorry, Tuesday.", "The meeting is on Tuesday."),
        ("I have two kids, actually three.", "I have three kids."),
        ("Paint it red. No, make it blue.", "Paint it red. No, make it blue."),
    ])
    func resolvesExplicitCorrections(input: String, expected: String) {
        #expect(SelfCorrectionResolver.resolve(input) == expected)
    }

    @Test func leavesNonCorrectionsAlone() {
        let sentences = [
            "I actually think this is great.",
            "Actually, I agree with you.",
            "That's actually a good idea.",
            "There is no reason to wait.",
        ]
        for sentence in sentences {
            #expect(SelfCorrectionResolver.resolve(sentence) == sentence)
        }
    }

    @Test func runsInsideNaturalCleanupButNotVerbatim() {
        let input = "Make the button blue. No, make it black."
        #expect(RuleBasedCleaner.clean(input, mode: .natural) == "Make it black.")
        #expect(RuleBasedCleaner.clean(input, mode: .verbatim) == input)
    }
}

@Suite("Spoken commands")
struct SpokenCommandTests {
    @Test func punctuationWords() {
        #expect(SpokenCommands.apply("Hello comma how are you question mark") == "Hello, how are you?")
        #expect(SpokenCommands.apply("Wait, exclamation point.") == "Wait!")
        #expect(SpokenCommands.apply("How are you? New line. Fine.") == "How are you?\nFine.")
    }

    @Test func absorbsRecognizerPunctuation() {
        #expect(SpokenCommands.apply("Dear team, new paragraph. Thanks for coming.") == "Dear team\n\nThanks for coming.")
        #expect(SpokenCommands.apply("First item. New line, second item.") == "First item\nsecond item.")
    }

    @Test func periodOnlyWhenItIsACommand() {
        #expect(SpokenCommands.apply("That's all period") == "That's all.")
        #expect(SpokenCommands.apply("The trial period ends soon.") == "The trial period ends soon.")
        #expect(SpokenCommands.apply("It was a long period of time.") == "It was a long period of time.")
    }

    @Test func parentheses() {
        #expect(SpokenCommands.apply("Call me open parenthesis after five close parenthesis today") == "Call me (after five) today")
    }

    @Test func bulletPoints() {
        #expect(SpokenCommands.apply("Groceries: bullet point milk bullet point eggs") == "Groceries:\n- milk\n- eggs")
    }

    @Test func scratchThatRemovesPreviousPhrase() {
        #expect(SpokenCommands.apply("Send it tomorrow. Scratch that. Send it today.") == "Send it today.")
        #expect(SpokenCommands.apply("This is fine. I like red, scratch that, I like blue.") == "This is fine. I like blue.")
        #expect(SpokenCommands.apply("Delete that") == "")
    }

    @Test func leavesNormalSpeechAlone() {
        let text = "The colon is part of the digestive system and a comma splice is a grammar error."
        #expect(SpokenCommands.apply("I love this.") == "I love this.")
        #expect(!SpokenCommands.apply(text).isEmpty)
    }
}

@Suite("Time formatting")
struct TimeFormatterTests {
    @Test(arguments: [
        ("Let's meet Friday afternoon around 3.", "Let's meet Friday afternoon around 3:00."),
        ("Let's meet Friday afternoon around three.", "Let's meet Friday afternoon around 3:00."),
        ("Call me at 5 tomorrow.", "Call me at 5:00 tomorrow."),
        ("Lunch at twelve o'clock?", "Lunch at 12:00?"),
    ])
    func formatsClockTimes(input: String, expected: String) {
        #expect(TimeFormatter.format(input) == expected)
    }

    @Test(arguments: [
        "I bought 3 apples.",
        "Meet at 3:30 on Friday.",
        "The meeting had about 3 people.",
        "Tomorrow we grow by 5%.",
        "Wait around 3 minutes before the call.",
        "It costs about 3 dollars.",
        "Meet at 5 PM on Friday.",
    ])
    func leavesOtherNumbersAlone(sentence: String) {
        #expect(TimeFormatter.format(sentence) == sentence)
    }

    @Test func contextIsPerSentence() {
        #expect(TimeFormatter.format("I have 3 cats. See you at 3 tomorrow.") == "I have 3 cats. See you at 3:00 tomorrow.")
    }
}
