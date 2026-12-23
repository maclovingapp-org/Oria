import Foundation
import Testing
@testable import OriaCore

@Suite("Shortcut gestures")
struct ShortcutGestureTests {
    @Test func pushToTalkHoldAndRelease() {
        var interpreter = ShortcutGestureInterpreter(mode: .pushToTalk, isModifierOnly: true)
        #expect(interpreter.handle(.shortcutPressed(at: 0)) == .start)
        #expect(interpreter.handle(.shortcutPressed(at: 0.1)) == .none)  // key repeat
        #expect(interpreter.handle(.shortcutReleased(at: 2)) == .stop)
        #expect(interpreter.handle(.shortcutReleased(at: 2.1)) == .none)
    }

    @Test func pushToTalkTapIsAccidental() {
        var interpreter = ShortcutGestureInterpreter(mode: .pushToTalk, isModifierOnly: true)
        _ = interpreter.handle(.shortcutPressed(at: 0))
        #expect(interpreter.handle(.shortcutReleased(at: 0.1)) == .cancel(.tooShort))
    }

    @Test func modifierUsedForTypingCancels() {
        var interpreter = ShortcutGestureInterpreter(mode: .pushToTalk, isModifierOnly: true)
        _ = interpreter.handle(.shortcutPressed(at: 0))
        #expect(interpreter.handle(.otherKeyPressed(at: 0.2)) == .cancel(.usedAsModifier))
        #expect(interpreter.handle(.shortcutReleased(at: 0.5)) == .none)
    }

    @Test func otherKeysLateInDictationAreIgnored() {
        var interpreter = ShortcutGestureInterpreter(mode: .pushToTalk, isModifierOnly: true)
        _ = interpreter.handle(.shortcutPressed(at: 0))
        #expect(interpreter.handle(.otherKeyPressed(at: 3)) == .none)
        #expect(interpreter.handle(.shortcutReleased(at: 4)) == .stop)
    }

    @Test func comboShortcutIgnoresOtherKeys() {
        var interpreter = ShortcutGestureInterpreter(mode: .pushToTalk, isModifierOnly: false)
        _ = interpreter.handle(.shortcutPressed(at: 0))
        #expect(interpreter.handle(.otherKeyPressed(at: 0.1)) == .none)
    }

    @Test func toggleMode() {
        var interpreter = ShortcutGestureInterpreter(mode: .toggle, isModifierOnly: false)
        #expect(interpreter.handle(.shortcutPressed(at: 0)) == .start)
        #expect(interpreter.handle(.shortcutReleased(at: 0.1)) == .none)
        #expect(interpreter.handle(.shortcutPressed(at: 5)) == .stop)
        #expect(interpreter.handle(.shortcutReleased(at: 5.1)) == .none)
        #expect(interpreter.handle(.shortcutPressed(at: 6)) == .start)
    }

    @Test func escapeCancelsOnlyWhileRecording() {
        var interpreter = ShortcutGestureInterpreter(mode: .toggle, isModifierOnly: false)
        #expect(interpreter.handle(.escapePressed) == .none)
        _ = interpreter.handle(.shortcutPressed(at: 0))
        #expect(interpreter.handle(.escapePressed) == .cancel(.userCancelled))
        _ = interpreter.handle(.shortcutReleased(at: 0.1))
        #expect(interpreter.handle(.shortcutPressed(at: 1)) == .start)
    }

    @Test func resetAfterExternalEnd() {
        var interpreter = ShortcutGestureInterpreter(mode: .toggle, isModifierOnly: false)
        _ = interpreter.handle(.shortcutPressed(at: 0))
        _ = interpreter.handle(.shortcutReleased(at: 0.1))
        interpreter.reset()  // e.g. microphone disconnected
        #expect(interpreter.handle(.shortcutPressed(at: 1)) == .start)
    }

    @Test func shortcutValidity() {
        #expect(HotkeyShortcut.default.isValid)
        #expect(HotkeyShortcut.optionSpace.isValid)
        #expect(!HotkeyShortcut.keyCombo(keyCode: 0, modifiers: [], keyName: "A").isValid)
        #expect(HotkeyShortcut.keyCombo(keyCode: 96, modifiers: [], keyName: "F5").isValid)
        #expect(HotkeyShortcut.optionSpace.displayName == "⌥ Space")
    }
}

@Suite("Dictation state machine")
struct StateMachineTests {
    /// Applies a transition outside `#expect` (the macro can't call mutating methods).
    func move(_ machine: inout DictationStateMachine, to phase: DictationPhase) -> Bool {
        machine.transition(to: phase)
    }

    @Test func happyPath() {
        var machine = DictationStateMachine()
        for phase: DictationPhase in [.preparing, .listening, .finalizingAudio, .transcribing, .processing, .inserting, .completed, .idle] {
            let moved = move(&machine, to: phase)
            #expect(moved, "→ \(phase)")
        }
    }

    @Test func preventsDuplicateSessions() {
        var machine = DictationStateMachine()
        let started = move(&machine, to: .preparing)
        let restarted = move(&machine, to: .preparing)
        let listening = move(&machine, to: .listening)
        let restartedWhileListening = move(&machine, to: .preparing)
        #expect(started)
        #expect(!restarted)
        #expect(listening)
        #expect(!restartedWhileListening)
    }

    @Test func rejectsSkippingSteps() {
        var machine = DictationStateMachine()
        let inserting = move(&machine, to: .inserting)
        let completed = move(&machine, to: .completed)
        #expect(!inserting)
        #expect(!completed)
        #expect(machine.phase == .idle)
    }

    @Test func cancelAndFailFromActivePhases() {
        var machine = DictationStateMachine()
        _ = move(&machine, to: .preparing)
        _ = move(&machine, to: .listening)
        let cancelled = move(&machine, to: .cancelled)
        let cancelledTwice = move(&machine, to: .cancelled)
        let restarted = move(&machine, to: .preparing)
        let failed = move(&machine, to: .failed(.noMicrophone))
        let settled = move(&machine, to: .idle)
        #expect(cancelled)
        #expect(!cancelledTwice)
        #expect(restarted)
        #expect(failed)
        #expect(settled)
    }
}

@Suite("Application rules")
struct ApplicationRulesTests {
    @Test func builtInModes() {
        #expect(ApplicationRules.resolve(bundleIdentifier: "com.apple.mail", rules: [], defaultMode: .natural, adaptToApplication: true) == .mode(.professional, source: .builtIn))
        #expect(ApplicationRules.resolve(bundleIdentifier: "com.apple.mail", rules: [], defaultMode: .natural, adaptToApplication: false) == .mode(.natural, source: .defaultMode))
    }

    @Test func userRulesWin() {
        let rules = [ApplicationRule(bundleIdentifier: "com.apple.mail", applicationName: "Mail", mode: .message)]
        #expect(ApplicationRules.resolve(bundleIdentifier: "com.apple.mail", rules: rules, defaultMode: .natural, adaptToApplication: true) == .mode(.message, source: .userRule))
    }

    @Test func exclusions() {
        #expect(ApplicationRules.resolve(bundleIdentifier: "com.1password.1password", rules: [], defaultMode: .natural, adaptToApplication: true) == .excluded)
        let allow = [ApplicationRule(bundleIdentifier: "com.1password.1password", applicationName: "1Password")]
        #expect(ApplicationRules.resolve(bundleIdentifier: "com.1password.1password", rules: allow, defaultMode: .natural, adaptToApplication: true) == .mode(.natural, source: .defaultMode))
        let exclude = [ApplicationRule(bundleIdentifier: "com.apple.Terminal", applicationName: "Terminal", isExcluded: true)]
        #expect(ApplicationRules.resolve(bundleIdentifier: "com.apple.Terminal", rules: exclude, defaultMode: .natural, adaptToApplication: true) == .excluded)
    }

    @Test func unknownAppUsesDefault() {
        #expect(ApplicationRules.resolve(bundleIdentifier: nil, rules: [], defaultMode: .developer, adaptToApplication: true) == .mode(.developer, source: .defaultMode))
    }
}

@Suite("Settings persistence")
struct SettingsTests {
    @Test func roundTrip() {
        let suite = "OriaTests.\(UUID().uuidString)"
        let persistence = SettingsPersistence(suiteName: suite)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        var settings = OriaSettings()
        settings.shortcut = .optionSpace
        settings.activationMode = .toggle
        settings.defaultMode = .developer
        settings.applicationRules = [ApplicationRule(bundleIdentifier: "a.b", applicationName: "AB", mode: .message)]
        settings.microphoneUID = "mic-1"
        persistence.save(settings)
        #expect(persistence.load() == settings)
    }

    @Test func missingKeysUseDefaults() throws {
        let decoded = try JSONDecoder().decode(OriaSettings.self, from: Data(#"{"defaultMode":"message"}"#.utf8))
        #expect(decoded.defaultMode == .message)
        #expect(decoded.shortcut == .default)
        #expect(decoded.historyEnabled)
        #expect(decoded.audioRetention == .never)
    }

    @Test func invalidValuesFallBack() throws {
        let decoded = try JSONDecoder().decode(OriaSettings.self, from: Data(#"{"defaultMode":"shouting","speechModel":"removed-model"}"#.utf8))
        #expect(decoded.defaultMode == .natural)
        #expect(decoded.speechModel == SpeechModelCatalog.defaultModel)
    }

    @Test func privacyDefaults() {
        let settings = OriaSettings()
        #expect(settings.audioRetention == .never)
        #expect(settings.historyEnabled)
        #expect(settings.aiCleanupEnabled)
        #expect(settings.defaultMode == .natural)
        #expect(settings.activationMode == .pushToTalk)
    }
}

@Suite("Model catalog")
struct ModelCatalogTests {
    @Test func friendlyNamesAndDefault() {
        #expect(SpeechModelCatalog.isAvailable(SpeechModelCatalog.defaultModel))
        #expect(SpeechModelCatalog.descriptor(for: .parakeetV2).friendlyName == "Oria Balanced")
        let featured = SpeechModelCatalog.all.filter(\.isFeatured)
        #expect(!featured.isEmpty)
        #expect(Set(SpeechModelCatalog.all.map(\.friendlyName)).count == SpeechModelCatalog.all.count)
        for descriptor in SpeechModelCatalog.all {
            // Cloud models have nothing to download.
            #expect((descriptor.approximateDownloadBytes > 0) != descriptor.engine.isCloud)
            #expect(!descriptor.license.isEmpty)
        }
    }

    @Test func audioPadding() {
        let audio = AudioSamples(samples: [Float](repeating: 0.1, count: 8_000))
        let padded = audio.padded(toMinimumDuration: 1.0, trailingSilence: 0.25)
        #expect(padded.samples.count == 16_000)
        #expect(AudioSamples(samples: [Float](repeating: 0.1, count: 32_000)).padded(toMinimumDuration: 1, trailingSilence: 0.25).samples.count == 36_000)
    }
}

@Suite("Cleanup engine resolution")
struct CleanupEngineTests {
    @Test func automaticPrefersWriterThenApple() {
        #expect(CleanupEngine.automatic.resolved(writerDownloaded: true, appleIntelligenceAvailable: true) == .oriaWriter)
        #expect(CleanupEngine.automatic.resolved(writerDownloaded: false, appleIntelligenceAvailable: true) == .appleIntelligence)
        #expect(CleanupEngine.automatic.resolved(writerDownloaded: false, appleIntelligenceAvailable: false) == .rulesOnly)
    }

    @Test func explicitEnginesFallBackToRules() {
        #expect(CleanupEngine.oriaWriter.resolved(writerDownloaded: false, appleIntelligenceAvailable: true) == .rulesOnly)
        #expect(CleanupEngine.appleIntelligence.resolved(writerDownloaded: true, appleIntelligenceAvailable: false) == .rulesOnly)
        #expect(CleanupEngine.rulesOnly.resolved(writerDownloaded: true, appleIntelligenceAvailable: true) == .rulesOnly)
    }
}

@Suite("Settings migration")
struct SettingsMigrationTests {
    @Test func v1AppleDefaultBecomesAutomatic() throws {
        let decoded = try JSONDecoder().decode(OriaSettings.self, from: Data(#"{"cleanupEngine":"appleIntelligence"}"#.utf8))
        #expect(decoded.cleanupEngine == .automatic)
        #expect(decoded.schemaVersion == OriaSettings.currentSchemaVersion)
    }

    @Test func v2ExplicitChoiceIsKept() throws {
        let decoded = try JSONDecoder().decode(OriaSettings.self, from: Data(#"{"cleanupEngine":"appleIntelligence","schemaVersion":2}"#.utf8))
        #expect(decoded.cleanupEngine == .appleIntelligence)
    }
}

@Suite("Speech activity tracking")
struct SpeechActivityTests {
    let chunk = 0.256

    @Test func silenceBeforeSpeechNeverStops() {
        var tracker = SpeechActivityTracker(sensitivity: .medium, stopAfterSilence: 2)
        for _ in 0..<40 {
            let stopped = tracker.add(probability: 0.05, duration: chunk)
            #expect(!stopped) }
        #expect(!tracker.hasDetectedSpeech)
    }

    @Test func stopsAfterConfiguredSilenceFollowingSpeech() {
        var tracker = SpeechActivityTracker(sensitivity: .medium, stopAfterSilence: 2)
        for _ in 0..<4 {
            let stopped = tracker.add(probability: 0.9, duration: chunk)
            #expect(!stopped) }
        #expect(tracker.hasDetectedSpeech)
        var stoppedAfter = 0
        for index in 1...20 where tracker.add(probability: 0.1, duration: chunk) {
            stoppedAfter = index
            break
        }
        #expect(stoppedAfter == 8)  // 8 × 256 ms ≥ 2 s
    }

    @Test func shortPausesResetTheSilenceClock() {
        var tracker = SpeechActivityTracker(sensitivity: .medium, stopAfterSilence: 2)
        for _ in 0..<4 { _ = tracker.add(probability: 0.9, duration: chunk) }
        for _ in 0..<6 {
            let stopped = tracker.add(probability: 0.1, duration: chunk)
            #expect(!stopped) }
        _ = tracker.add(probability: 0.9, duration: chunk)
        for _ in 0..<6 {
            let stopped = tracker.add(probability: 0.1, duration: chunk)
            #expect(!stopped) }
    }

    @Test func clicksAreNotSpeech() {
        var tracker = SpeechActivityTracker(sensitivity: .medium, stopAfterSilence: 2)
        _ = tracker.add(probability: 0.95, duration: 0.1)
        #expect(!tracker.hasDetectedSpeech)
    }

    @Test func sensitivityAndOff() {
        var sensitive = SpeechActivityTracker(sensitivity: .high)
        _ = sensitive.add(probability: 0.4, duration: 0.5)
        #expect(sensitive.hasDetectedSpeech)
        var strict = SpeechActivityTracker(sensitivity: .low)
        _ = strict.add(probability: 0.4, duration: 0.5)
        #expect(!strict.hasDetectedSpeech)
        var never = SpeechActivityTracker(sensitivity: .medium, stopAfterSilence: nil)
        _ = never.add(probability: 0.9, duration: 1)
        for _ in 0..<100 {
            let stopped = never.add(probability: 0, duration: chunk)
            #expect(!stopped) }
    }
}
