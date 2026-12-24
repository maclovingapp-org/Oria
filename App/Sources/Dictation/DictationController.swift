import AppKit
import Observation
import OriaCore
import OriaEngines
import OriaLLM

/// Orchestrates one dictation at a time:
/// shortcut → record → transcribe → clean up → insert → history.
///
/// All state lives on the main actor; heavy work (audio, inference) runs in actors and is
/// awaited. Every session carries an id so results from a cancelled or superseded session
/// can never be inserted.
@MainActor
@Observable
final class DictationController {
    struct Notice: Equatable {
        let message: String
        let isError: Bool
    }

    struct CompletedDictation: Equatable {
        let text: String
        let rawText: String
        let applicationName: String?
        let mode: DictationMode
        let latency: LatencyReport
    }

    private(set) var phase: DictationPhase = .idle
    /// Microphone level, updated ~50×/s. Not observed: the HUD and menu bar animations sample
    /// it every frame, so observing it would only add redundant view invalidations.
    @ObservationIgnored private(set) var level: Float = 0
    private(set) var partialText = ""
    private(set) var activeMode: DictationMode = .natural
    private(set) var notice: Notice?
    private(set) var lastDictation: CompletedDictation?
    private(set) var recentLatencies: [LatencyReport] = []
    /// Recent failure messages (never dictated text), for diagnostics.
    private(set) var recentErrors: [(date: Date, message: String)] = []
    private(set) var isModelWarm = false
    /// The current session edits selected text instead of dictating new text.
    private(set) var isEditingSelection = false

    /// Called whenever `phase` changes (menu bar icon, indicator, Escape capture).
    @ObservationIgnored var onPhaseChange: ((DictationPhase) -> Void)?

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let permissions: PermissionsMonitor
    @ObservationIgnored private let models: ModelLibrary
    @ObservationIgnored private let speech: SpeechEngineHost
    @ObservationIgnored private let vocabulary: VocabularyService
    @ObservationIgnored private let snippets: SnippetService
    @ObservationIgnored private let history: HistoryService
    @ObservationIgnored private let inserter = TextInserter()
    @ObservationIgnored private let recorder = AudioRecorder()
    @ObservationIgnored private let sounds = SoundPlayer()
    @ObservationIgnored private let appleCleanup = AppleFoundationModelProvider()
    @ObservationIgnored private let writer: MLXCleanupProvider
    @ObservationIgnored private let logger = OriaLog.logger(.app)

    @ObservationIgnored private var machine = DictationStateMachine()
    @ObservationIgnored private var interpreter: ShortcutGestureInterpreter
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var workTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var activityTask: Task<Void, Never>?
    @ObservationIgnored private var limitTask: Task<Void, Never>?
    @ObservationIgnored private var systemActivity: NSObjectProtocol?
    @ObservationIgnored private let vad: VoiceActivityDetector
    @ObservationIgnored private let learning: VocabularyLearning
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    /// Memory pressure arrived mid-dictation (true when critical); handled once idle.
    @ObservationIgnored private var pendingMemoryRelief: Bool?

    private struct Session {
        let id = UUID()
        let context: ApplicationContext
        let mode: DictationMode
        let pressedAt: Date
        /// The app in front when dictation started, whatever the context setting says.
        var startedIn: String?
        var recordingStartedAt: Date?
        var stopRequested = false
        /// Speech/silence as seen by voice activity detection (nil when VAD isn't available).
        var activity: SpeechActivityTracker?
        /// Samples the voice-activity monitor has analyzed (it works in whole chunks).
        var analyzedSamples = 0
        /// Edit mode: `pendingSelection` resolves to the text being edited.
        var isEditing = false
        var pendingSelection: Task<String?, Never>?
        /// The text around the cursor, read when the key is released so it overlaps with
        /// transcription instead of following it.
        var surroundingText: Task<(before: String?, after: String?)?, Never>?
        var latency = LatencyReport()
    }

    init(
        settings: SettingsStore,
        permissions: PermissionsMonitor,
        models: ModelLibrary,
        speech: SpeechEngineHost,
        vocabulary: VocabularyService,
        snippets: SnippetService,
        history: HistoryService,
        writer: MLXCleanupProvider,
        vad: VoiceActivityDetector,
        learning: VocabularyLearning
    ) {
        self.learning = learning
        self.writer = writer
        self.vad = vad
        self.settings = settings
        self.permissions = permissions
        self.models = models
        self.speech = speech
        self.vocabulary = vocabulary
        self.snippets = snippets
        self.history = history
        self.interpreter = ShortcutGestureInterpreter(
            mode: settings.settings.activationMode, isModifierOnly: settings.settings.shortcut.isModifierOnly)
        self.activeMode = settings.settings.defaultMode

        let onLevel: @Sendable (Float) -> Void = { [weak self] level in
            Task { @MainActor in self?.updateLevel(level) }
        }
        let onInterruption: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.microphoneInterrupted() }
        }
        Task { [recorder] in
            await recorder.configure(onLevel: onLevel, onInterruption: onInterruption)
        }
    }

    // MARK: - Configuration

    func applySettings(old: OriaSettings, new: OriaSettings) {
        if old.activationMode != new.activationMode || old.shortcut != new.shortcut {
            interpreter.configure(mode: new.activationMode, isModifierOnly: new.shortcut.isModifierOnly)
        }
        if old.defaultMode != new.defaultMode, !phase.isBusy {
            activeMode = new.defaultMode
        }
        if old.speechModel != new.speechModel {
            warmUp()
        }
    }

    /// Loads the selected speech model in the background so the first dictation is instant.
    func warmUp() {
        let model = settings.settings.speechModel
        guard models.state(of: model).isDownloaded else {
            isModelWarm = false
            return
        }
        Task {
            do {
                let started = Date()
                try await speech.provider(for: model)
                isModelWarm = true
                logger.info("Speech model warm in \(Int(Date().timeIntervalSince(started) * 1000))ms")
            } catch {
                isModelWarm = false
                logger.error("Warm-up failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        // Apple's model prewarms cheaply. Oria Writer (~2.3 GB) is not loaded here: it loads
        // when a dictation starts, while the user is speaking, so an idle Oria stays small.
        if cleanupProvider(for: settings.settings) is AppleFoundationModelProvider {
            prepareCleanup(mode: settings.settings.defaultMode)
        }
        prepareVoiceActivityDetection()
    }

    /// Puts back a clipboard that a recent paste is still waiting to restore.
    func prepareForTermination() {
        inserter.flushPendingRestore()
    }

    /// Frees model memory. Models reload on the next dictation.
    func releaseModels() async {
        await releaseModels(includingSpeech: true)
    }

    /// Memory pressure: a warning frees the cleanup models (the largest, ~2.3 GB for Oria
    /// Writer); a critical event frees the speech model too. Deferred until a dictation that is
    /// in progress has finished.
    func relieveMemoryPressure(critical: Bool) {
        if phase.isBusy {
            pendingMemoryRelief = pendingMemoryRelief == true || critical
            return
        }
        logger.info("Memory pressure (\(critical ? "critical" : "warning", privacy: .public)): unloading models")
        Task { await releaseModels(includingSpeech: critical) }
    }

    private func releaseModels(includingSpeech: Bool) async {
        if includingSpeech {
            await speech.unloadAll()
            isModelWarm = false
        }
        await appleCleanup.unload()
        await writer.unload()
    }

    /// Loads voice activity detection. The model is a ~2 MB companion of the speech model; if a
    /// speech model is installed but VAD isn't yet (older installs), it's fetched once.
    func prepareVoiceActivityDetection() {
        let allowDownload = models.state(of: settings.settings.speechModel).isDownloaded
        Task { [vad, logger] in
            do {
                try await vad.prepare(allowDownload: allowDownload)
            } catch {
                logger.info("Voice activity detection unavailable: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The cleanup model was downloaded or deleted.
    func writerAvailabilityChanged() async {
        if !models.isWriterDownloaded { await writer.unload() }
    }

    /// Loads/prewarms the cleanup engine in the background (called while the user speaks).
    private func prepareCleanup(mode: DictationMode) {
        guard let provider = cleanupProvider(for: settings.settings) else { return }
        if let writer = provider as? MLXCleanupProvider {
            Task { try? await writer.prepare(mode: mode) }
        } else if let apple = provider as? AppleFoundationModelProvider {
            Task { try? await apple.prepare(mode: mode) }
        }
    }

    // MARK: - Hotkey input

    func handle(_ event: HotkeyMonitor.Event) {
        let now = ProcessInfo.processInfo.systemUptime
        let intent: ShortcutGestureInterpreter.Intent
        switch event {
        case .shortcutDown(let editing):
            intent = interpreter.handle(.shortcutPressed(at: now))
            if intent == .start {
                start(editing: editing && settings.settings.selectionEditingEnabled)
                return
            }
        case .shortcutUp:
            intent = interpreter.handle(.shortcutReleased(at: now))
        case .otherKeyDown:
            intent = interpreter.handle(.otherKeyPressed(at: now))
        case .switchMode(let index):
            let modes = DictationMode.allCases
            guard modes.indices.contains(index) else { return }
            setMode(modes[index])
            showNotice("Mode: \(modes[index].displayName)", isError: false)
            return
        case .escape:
            if phase.isWorking {
                cancel(reason: .userCancelled)
                return
            }
            intent = interpreter.handle(.escapePressed)
        }

        switch intent {
        case .none: break
        case .start: start()
        case .stop: stop()
        case .cancel(let reason): cancel(reason: reason)
        }
    }

    /// Switches the mode for the current app/session (menu bar or future shortcuts).
    func setMode(_ mode: DictationMode) {
        settings.settings.defaultMode = mode
        activeMode = mode
    }

    // MARK: - Session lifecycle

    func start(editing: Bool = false) {
        guard !phase.isBusy else {
            // Keep the gesture interpreter in step: it already counted this press as a start.
            interpreter.reset()
            logger.debug("Start ignored; busy in \(String(describing: self.phase), privacy: .public)")
            return
        }
        settleTask?.cancel()
        clearNotice()

        permissions.refresh()
        guard permissions.microphone != .denied else {
            fail(.microphonePermissionDenied)
            return
        }
        guard permissions.accessibility == .granted else {
            fail(.accessibilityPermissionMissing)
            return
        }

        let current = settings.settings
        let context = current.applicationContextEnabled ? ApplicationContext.frontmost() : ApplicationContext()
        let resolution = ApplicationRules.resolve(
            bundleIdentifier: ApplicationContext.frontmost().bundleIdentifier,
            rules: current.applicationRules,
            defaultMode: current.defaultMode,
            adaptToApplication: current.adaptToApplication && current.applicationContextEnabled)
        let mode: DictationMode
        switch resolution {
        case .excluded:
            let name = ApplicationContext.frontmost().displayName
            reject(.appExcluded(name))
            return
        case .mode(let resolved, _):
            mode = resolved
        }

        if FocusedElement.isFocusSecure() {
            reject(.secureTextField)
            return
        }
        guard models.state(of: current.speechModel).isDownloaded else {
            fail(.modelMissing)
            return
        }

        if editing, rewritingProvider(for: current) == nil {
            reject(.editingUnavailable)
            return
        }

        interpreterSafeTransition(to: .preparing)
        session = Session(
            context: context, mode: mode, pressedAt: Date(), startedIn: ApplicationContext.frontmost().bundleIdentifier)
        isEditingSelection = editing
        if editing {
            // Read the selection while the microphone starts.
            let bundle = context.bundleIdentifier ?? ApplicationContext.frontmost().bundleIdentifier
            session?.isEditing = true
            session?.pendingSelection = Task { [inserter] in await inserter.selectedText(bundleIdentifier: bundle) }
        }
        activeMode = mode
        partialText = ""
        level = 0

        let sessionID = session!.id
        let deviceUID = current.microphoneUID
        // Warm the cleanup model while the user is still speaking.
        prepareCleanup(mode: mode)
        Task {
            do {
                try await recorder.start(deviceUID: deviceUID)
            } catch {
                guard session?.id == sessionID else { return }
                logger.error("Recording failed to start: \(error.localizedDescription, privacy: .public)")
                session = nil
                interpreter.reset()
                if let captureError = error as? AudioCaptureError, captureError == .noInputDevice {
                    fail(.noMicrophone)
                } else {
                    fail(.audioFailed(error.localizedDescription))
                }
                return
            }
            guard session?.id == sessionID else {
                // Cancelled while the microphone was starting.
                await recorder.cancel()
                return
            }
            let now = Date()
            if let pressedAt = session?.pressedAt {
                session?.recordingStartedAt = now
                session?.latency.startLatency = now.timeIntervalSince(pressedAt)
            }
            interpreterSafeTransition(to: .listening)
            limitRecordingLength(sessionID: sessionID)
            if current.playStartSound { sounds.playStart() }
            // The microphone is running; back up the clipboard now if this text will be pasted.
            if !editing {
                inserter.prepareForPaste(bundleIdentifier: context.bundleIdentifier ?? ApplicationContext.frontmost().bundleIdentifier, method: current.insertionMethod)
            }
            // A correction to the previous dictation is most likely finished by now. Checked
            // after the microphone is running so it never delays recording.
            learning.checkNow()
            startLivePreview(sessionID: sessionID)
            await startActivityMonitor(sessionID: sessionID)
            if session?.stopRequested == true { stop() }
        }
    }

    func stop() {
        guard var current = session else { return }
        if phase == .preparing {
            // Released before the microphone finished starting; stop as soon as it has.
            current.stopRequested = true
            session = current
            return
        }
        guard phase == .listening else { return }
        let releasedAt = Date()
        previewTask?.cancel()
        previewTask = nil
        activityTask?.cancel()
        activityTask = nil
        limitTask?.cancel()
        limitTask = nil
        interpreterSafeTransition(to: .finalizingAudio)
        if settings.settings.playStopSound { sounds.playStop() }

        let sessionID = current.id
        if settings.settings.applicationContextEnabled, !current.isEditing {
            session?.surroundingText = Task { FocusedElement.current()?.surroundingText() }
        }
        workTask = Task {
            let audio = await recorder.stop()
            guard session?.id == sessionID else { return }
            await finish(sessionID: sessionID, audio: audio, releasedAt: releasedAt)
        }
    }

    func cancel(reason: ShortcutGestureInterpreter.CancelReason) {
        guard phase.isBusy else { return }
        previewTask?.cancel()
        activityTask?.cancel()
        activityTask = nil
        limitTask?.cancel()
        limitTask = nil
        workTask?.cancel()
        previewTask = nil
        workTask = nil
        session = nil
        interpreter.reset()
        Task { await recorder.cancel() }
        interpreterSafeTransition(to: .cancelled)
        switch reason {
        case .tooShort:
            showNotice(DictationFailure.recordingTooShort.message, isError: false)
        case .userCancelled:
            showNotice("Cancelled", isError: false)
        case .usedAsModifier:
            break  // The user was typing; stay silent.
        }
        settle(after: .milliseconds(900))
    }

    // MARK: - Pipeline

    private func finish(sessionID: UUID, audio: AudioSamples, releasedAt: Date) async {
        guard var current = session, current.id == sessionID else { return }
        current.latency.audioDuration = audio.duration
        session = current

        if audio.duration < 0.3 {
            finishWithoutText(.recordingTooShort)
            return
        }
        if audio.peak < 0.002 {
            finishWithoutText(.noSpeechDetected)
            return
        }
        let settingsSnapshot = settings.settings
        // The monitor analyzes whole chunks every 256 ms, so the last moments before release
        // were never checked. If it heard no speech yet, check them now (a word said just
        // before letting go must not be discarded).
        if var activity = current.activity, !activity.hasDetectedSpeech {
            let chunk = VoiceActivityDetector.chunkSize
            var index = min(current.analyzedSamples, audio.samples.count)
            while index < audio.samples.count, !activity.hasDetectedSpeech {
                let end = min(index + chunk, audio.samples.count)
                guard let probability = try? await vad.probability(of: Array(audio.samples[index..<end])) else { break }
                _ = activity.add(probability: probability, duration: Double(end - index) / Double(AudioSamples.sampleRate))
                index = end
            }
            guard session?.id == sessionID else { return }
            current.activity = activity
            session?.activity = activity
        }
        // VAD heard no speech: skip recognition when the audio is also quiet, or when the engine
        // (Whisper, Cohere, cloud models) tends to invent text from silence ("Thank you.").
        if let activity = current.activity, !activity.hasDetectedSpeech,
            audio.rms < 0.01 || SpeechModelCatalog.descriptor(for: settingsSnapshot.speechModel).engine.hallucinatesOnSilence
        {
            finishWithoutText(.noSpeechDetected)
            return
        }

        interpreterSafeTransition(to: .transcribing)
        let transcript: Transcript
        do {
            transcript = try await transcribe(audio, settings: settingsSnapshot)
        } catch is CancellationError {
            return
        } catch {
            guard session?.id == sessionID else { return }
            let failure: DictationFailure =
                (error as? SpeechRecognitionError).map {
                    switch $0 {
                    case .modelNotDownloaded: .modelMissing
                    case .modelLoadFailed(let detail): .modelLoadFailed(detail)
                    case .audioTooShort: .recordingTooShort
                    case .noSpeechDetected: .noSpeechDetected
                    default: .transcriptionFailed(error.localizedDescription)
                    }
                } ?? .transcriptionFailed(error.localizedDescription)
            finishWithoutText(failure)
            return
        }
        guard !Task.isCancelled, session?.id == sessionID else { return }
        session?.latency.speechLatency = transcript.processingTime
        session?.latency.speechModel = transcript.modelID.rawValue
        logger.info("Transcribed \(OriaLog.redacted(transcript.text), privacy: .public) in \(Int(transcript.processingTime * 1000))ms")

        guard !transcript.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            finishWithoutText(.noSpeechDetected)
            return
        }

        if current.isEditing {
            await finishEdit(sessionID: sessionID, instruction: transcript, audio: audio, releasedAt: releasedAt, settings: settingsSnapshot)
            return
        }

        // Cleanup
        let mode = current.mode
        let provider = cleanupProvider(for: settingsSnapshot)
        interpreterSafeTransition(to: provider != nil ? .processing : .inserting)
        let surrounding = await current.surroundingText?.value ?? nil
        let insertionContext = InsertionContext(
            textBefore: surrounding?.before,
            textAfter: surrounding?.after,
            applicationName: current.context.applicationName,
            bundleIdentifier: current.context.bundleIdentifier)
        let processor = TranscriptPostProcessor(
            options: .init(
                mode: mode,
                aiCleanupEnabled: provider != nil,
                spokenCommandsEnabled: settingsSnapshot.spokenCommands,
                formatting: .init(
                    smartCapitalization: settingsSnapshot.smartCapitalization,
                    insertTrailingSpace: settingsSnapshot.insertTrailingSpace)),
            replacer: vocabulary.replacer,
            snippets: snippets.expander)

        let processingStarted = Date()
        let result: TranscriptPostProcessor.Result
        do {
            result = try await processor.process(rawTranscript: transcript.text, provider: provider, context: insertionContext)
        } catch {
            return  // cancelled
        }
        guard !Task.isCancelled, session?.id == sessionID else { return }
        session?.latency.processingLatency = Date().timeIntervalSince(processingStarted)
        session?.latency.processor = result.processorIdentifier
        if let reason = result.aiFallbackReason {
            logger.info("AI cleanup fell back to rules: \(reason, privacy: .public)")
        }

        // Insert. The person may have switched apps while speaking: an excluded app is still off limits, and
        // Return is only pressed where the dictation started.
        if phase != .inserting { interpreterSafeTransition(to: .inserting) }
        let target = ApplicationContext.frontmost()
        do {
            if case .excluded = ApplicationRules.resolve(
                bundleIdentifier: target.bundleIdentifier, rules: settingsSnapshot.applicationRules,
                defaultMode: mode, adaptToApplication: false)
            {
                keepUninserted(result.cleanedText, transcript: transcript, processor: result.processorIdentifier, session: current, audio: audio, settings: settingsSnapshot)
                finishWithoutText(.appExcluded(target.displayName))
                return
            }
            let outcome = try await inserter.insert(
                result.insertionText,
                method: settingsSnapshot.insertionMethod,
                bundleIdentifier: target.bundleIdentifier,
                submit: settingsSnapshot.autoSubmit && target.bundleIdentifier == current.startedIn)
            session?.latency.insertionLatency = outcome.duration
            session?.latency.insertionMethod = outcome.method.rawValue
            if settingsSnapshot.vocabularyLearningEnabled, let element = outcome.element, let location = outcome.location {
                learning.track(element: element, location: location, text: result.insertionText)
            }
        } catch let error as InsertionError {
            // What was said into a password field may be a password; it is not kept.
            if error != .secureField {
                keepUninserted(result.cleanedText, transcript: transcript, processor: result.processorIdentifier, session: current, audio: audio, settings: settingsSnapshot)
            }
            finishWithoutText(error == .secureField ? .secureTextField : .insertionFailed(error.localizedDescription))
            return
        } catch {
            keepUninserted(result.cleanedText, transcript: transcript, processor: result.processorIdentifier, session: current, audio: audio, settings: settingsSnapshot)
            finishWithoutText(.insertionFailed(error.localizedDescription))
            return
        }

        guard var completed = session, completed.id == sessionID else { return }
        completed.latency.totalLatency = Date().timeIntervalSince(releasedAt)
        let report = completed.latency
        recentLatencies = Array(([report] + recentLatencies).prefix(20))
        logger.info("Dictation complete: \(report.summary, privacy: .public)")

        lastDictation = CompletedDictation(
            text: result.cleanedText, rawText: transcript.text, applicationName: completed.context.applicationName,
            mode: mode, latency: report)
        history.record(
            HistoryRecord(
                finalText: result.cleanedText,
                rawText: transcript.text,
                duration: audio.duration,
                applicationBundleIdentifier: completed.context.bundleIdentifier,
                applicationName: completed.context.applicationName,
                mode: mode,
                speechModel: transcript.modelID.rawValue,
                processingModel: result.processorIdentifier,
                speechLatency: transcript.processingTime,
                processingLatency: report.processingLatency,
                totalLatency: report.totalLatency),
            audio: audio,
            settings: settingsSnapshot)

        session = nil
        workTask = nil
        interpreterSafeTransition(to: .completed)
        settle(after: .milliseconds(450))
    }

    /// Text that couldn't be inserted isn't lost: it is the last dictation (menu bar) and in History, like any
    /// other, from where it can be inserted again.
    private func keepUninserted(
        _ text: String, transcript: Transcript, processor: String, session: Session, audio: AudioSamples, settings: OriaSettings
    ) {
        lastDictation = CompletedDictation(
            text: text, rawText: transcript.text, applicationName: session.context.applicationName,
            mode: session.mode, latency: session.latency)
        history.record(
            HistoryRecord(
                finalText: text, rawText: transcript.text, duration: audio.duration,
                applicationBundleIdentifier: session.context.bundleIdentifier,
                applicationName: session.context.applicationName, mode: session.mode,
                speechModel: transcript.modelID.rawValue, processingModel: processor,
                speechLatency: transcript.processingTime, processingLatency: session.latency.processingLatency,
                totalLatency: Date().timeIntervalSince(session.pressedAt)),
            audio: audio, settings: settings)
    }

    // MARK: - Editing selected text

    private func rewritingProvider(for settings: OriaSettings) -> (any TextRewritingProvider)? {
        let engine = settings.cleanupEngine.resolved(
            writerDownloaded: models.isWriterDownloaded,
            appleIntelligenceAvailable: AppleFoundationModelProvider.availability == .available)
        switch engine {
        case .oriaWriter: return writer
        case .appleIntelligence: return appleCleanup
        case .automatic, .rulesOnly:
            // Editing needs a model even when AI cleanup of dictation is set to rules only.
            if models.isWriterDownloaded { return writer }
            if AppleFoundationModelProvider.availability == .available { return appleCleanup }
            return nil
        }
    }

    private func finishEdit(sessionID: UUID, instruction transcript: Transcript, audio: AudioSamples, releasedAt: Date, settings: OriaSettings) async {
        guard let current = session, current.id == sessionID else { return }
        guard let selection = await current.pendingSelection?.value, !selection.isEmpty else {
            finishWithoutText(.noSelection)
            return
        }
        guard let provider = rewritingProvider(for: settings) else {
            finishWithoutText(.editingUnavailable)
            return
        }
        interpreterSafeTransition(to: .processing)
        let instruction = RuleBasedCleaner.clean(transcript.text, mode: .natural)
        let started = Date()
        let edited: String
        do {
            let output = try await provider.rewrite(selection, instruction: instruction)
            guard !Task.isCancelled, session?.id == sessionID else { return }
            switch OutputGuard.validateRewrite(output: output, selection: selection) {
            case .accept(let text): edited = text
            case .reject(let reason):
                logger.info("Edit rejected: \(reason, privacy: .public)")
                finishWithoutText(.editFailed)
                return
            }
        } catch {
            guard session?.id == sessionID else { return }
            logger.error("Edit failed: \(error.localizedDescription, privacy: .public)")
            finishWithoutText(.editFailed)
            return
        }
        session?.latency.processingLatency = Date().timeIntervalSince(started)
        session?.latency.processor = provider.identifier + " (edit)"

        interpreterSafeTransition(to: .inserting)
        do {
            // Replaces the (still selected) text. No smart spacing: the edit is exact.
            let outcome = try await inserter.insert(
                edited, method: settings.insertionMethod,
                bundleIdentifier: ApplicationContext.frontmost().bundleIdentifier, submit: false)
            session?.latency.insertionLatency = outcome.duration
            session?.latency.insertionMethod = outcome.method.rawValue
        } catch {
            finishWithoutText(.insertionFailed(error.localizedDescription))
            return
        }
        guard var completed = session, completed.id == sessionID else { return }
        completed.latency.totalLatency = Date().timeIntervalSince(releasedAt)
        let report = completed.latency
        recentLatencies = Array(([report] + recentLatencies).prefix(20))
        logger.info("Edit complete: \(report.summary, privacy: .public)")
        lastDictation = CompletedDictation(
            text: edited, rawText: instruction, applicationName: completed.context.applicationName,
            mode: completed.mode, latency: report)
        history.record(
            HistoryRecord(
                finalText: edited, rawText: "Edit: " + instruction, duration: audio.duration,
                applicationBundleIdentifier: completed.context.bundleIdentifier,
                applicationName: completed.context.applicationName, mode: completed.mode,
                speechModel: transcript.modelID.rawValue, processingModel: report.processor,
                speechLatency: transcript.processingTime, processingLatency: report.processingLatency,
                totalLatency: report.totalLatency),
            audio: audio, settings: settings)
        session = nil
        workTask = nil
        interpreterSafeTransition(to: .completed)
        settle(after: .milliseconds(450))
    }

    /// Re-inserts a previous dictation (from history or the menu) at the cursor.
    func reinsert(_ text: String) {
        guard !phase.isBusy else { return }
        Task {
            do {
                _ = try await inserter.insert(
                    text, method: settings.settings.insertionMethod,
                    bundleIdentifier: ApplicationContext.frontmost().bundleIdentifier, submit: false)
            } catch {
                showNotice(error.localizedDescription, isError: true)
            }
        }
    }

    private func cleanupProvider(for settings: OriaSettings) -> (any TextProcessingProvider)? {
        guard settings.aiCleanupEnabled else { return nil }
        let engine = settings.cleanupEngine.resolved(
            writerDownloaded: models.isWriterDownloaded,
            appleIntelligenceAvailable: AppleFoundationModelProvider.availability == .available)
        switch engine {
        case .oriaWriter: return writer
        case .appleIntelligence: return appleCleanup
        case .rulesOnly, .automatic: return nil
        }
    }

    #if DEBUG
        @ObservationIgnored private var previewLevelTask: Task<Void, Never>?

        /// Development only: puts the HUD into a visual state without recording anything.
        func debugPreviewHUD(_ state: String, text: String?) {
            previewLevelTask?.cancel()
            notice = nil
            partialText = ""
            switch state {
            case "listening":
                phase = .listening
                partialText = text ?? ""
                // Speech-like level: syllable bursts over a slower phrase envelope.
                previewLevelTask = Task { [weak self] in
                    var t = 0.0
                    while !Task.isCancelled {
                        let envelope = 0.5 + 0.5 * sin(t * 1.3)
                        let syllables = abs(sin(t * 9.0)) * 0.7 + 0.3 * abs(sin(t * 23.0))
                        self?.level = Float(min(1, envelope * syllables * 1.1))
                        t += 1.0 / 60.0
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                }
            case "working": phase = .processing
            case "success": phase = .completed
            case "error":
                phase = .idle
                notice = Notice(message: text ?? "The microphone was disconnected.", isError: true)
            default:
                phase = .idle
                level = 0
                machine = DictationStateMachine()
            }
            onPhaseChange?(phase)
        }

        /// Development only: exercises the microphone exactly as a dictation does, without the
        /// pipeline: "cycle" (start, 1 s, stop), "cancel" (start, cancel at once), "quick" (start,
        /// stop at once).
        func debugMicrophone(_ scenario: String) async {
            let device = settings.settings.microphoneUID
            do {
                switch scenario {
                case "cancel":
                    try await recorder.start(deviceUID: device)
                    await recorder.cancel()
                case "race":
                    // Yesterday's sequence: a configuration change while a quick dictation
                    // stops, then a device change much later while idle.
                    try await recorder.start(deviceUID: device)
                    await recorder.debugSimulateConfigurationChange()
                    _ = await recorder.stop()
                    try? await Task.sleep(for: .seconds(2))
                    await recorder.debugSimulateConfigurationChange()
                case "quick":
                    try await recorder.start(deviceUID: device)
                    _ = await recorder.stop()
                default:
                    try await recorder.start(deviceUID: device)
                    try? await Task.sleep(for: .seconds(1))
                    _ = await recorder.stop()
                }
                logger.info("Debug microphone \(scenario, privacy: .public) done")
            } catch {
                logger.error("Debug microphone failed: \(error.localizedDescription, privacy: .public)")
            }
        }

        /// Development only: runs the full pipeline (transcribe → clean → insert) on recorded
        /// audio as if it had just been dictated into the frontmost app.
        func simulateDictation(audio: AudioSamples, editing: Bool = false) {
            guard !phase.isBusy else { return }
            let context = ApplicationContext.frontmost()
            let resolution = ApplicationRules.resolve(
                bundleIdentifier: context.bundleIdentifier, rules: settings.settings.applicationRules,
                defaultMode: settings.settings.defaultMode, adaptToApplication: settings.settings.adaptToApplication)
            guard case .mode(let mode, _) = resolution else {
                reject(.appExcluded(context.displayName))
                return
            }
            var newSession = Session(context: context, mode: mode, pressedAt: Date())
            newSession.recordingStartedAt = Date()
            if editing {
                let bundle = context.bundleIdentifier
                newSession.isEditing = true
                newSession.pendingSelection = Task { [inserter] in await inserter.selectedText(bundleIdentifier: bundle) }
            }
            isEditingSelection = editing
            session = newSession
            activeMode = mode
            interpreterSafeTransition(to: .preparing)
            interpreterSafeTransition(to: .listening)
            interpreterSafeTransition(to: .finalizingAudio)
            let sessionID = newSession.id
            workTask = Task { await finish(sessionID: sessionID, audio: audio, releasedAt: Date()) }
        }
    #endif

    // MARK: - Voice activity

    /// Analyzes new audio every 256 ms. In toggle mode, stops after the configured silence.
    private func startActivityMonitor(sessionID: UUID) async {
        guard await vad.isLoaded else { return }
        await vad.reset()
        // The dictation may have ended (or been cancelled) during those awaits; a monitor
        // started now would never be cancelled.
        guard session?.id == sessionID, phase == .listening else { return }
        activityTask?.cancel()
        let current = settings.settings
        let stopAfter = current.activationMode == .toggle ? current.autoStopDelay.seconds : nil
        session?.activity = SpeechActivityTracker(sensitivity: current.vadSensitivity, stopAfterSilence: stopAfter)
        let chunk = VoiceActivityDetector.chunkSize
        activityTask = Task { [weak self, vad, recorder] in
            var offset = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(256))
                guard let owner = self, owner.session?.id == sessionID, owner.phase == .listening else { return }
                let fresh = await recorder.samples(from: offset)
                var index = 0
                while fresh.count - index >= chunk, !Task.isCancelled {
                    let slice = Array(fresh[index..<(index + chunk)])
                    index += chunk
                    guard let probability = try? await vad.probability(of: slice) else { return }
                    guard let self, self.session?.id == sessionID, self.phase == .listening else { return }
                    self.session?.analyzedSamples = offset + index
                    if self.session?.activity?.add(probability: probability, duration: VoiceActivityDetector.chunkDuration) == true {
                        self.logger.info("Auto-stopping after silence")
                        self.interpreter.reset()
                        self.stop()
                        return
                    }
                }
                offset += index
            }
        }
    }

    // MARK: - Recording limit

    /// Long enough for any real dictation; stops a stuck shortcut from recording (and holding
    /// ~230 MB of audio per hour) indefinitely.
    private static let maximumRecordingLength: Duration = .seconds(15 * 60)

    private func limitRecordingLength(sessionID: UUID) {
        limitTask?.cancel()
        limitTask = Task { [weak self] in
            try? await Task.sleep(for: Self.maximumRecordingLength)
            guard let self, !Task.isCancelled, self.session?.id == sessionID, self.phase == .listening else { return }
            self.logger.info("Stopping at the maximum recording length")
            self.interpreter.reset()
            self.stop()
        }
    }

    /// Transcribes with the selected model. If a cloud model can't be reached or refuses the
    /// request, the dictation isn't lost: Oria falls back to a downloaded local model.
    private func transcribe(_ audio: AudioSamples, settings: OriaSettings) async throws -> Transcript {
        let selected = settings.speechModel
        let engine = SpeechModelCatalog.descriptor(for: selected).engine
        let options = TranscriptionOptions(
            languageCode: settings.dictationLanguage,
            vocabulary: engine.isCloud ? vocabulary.entries.map(\.term) : [])
        do {
            let transcript = try await speech.transcribe(audio, with: selected, options: options)
            if let provider = engine.cloudProvider { models.recordCloudResult(nil, for: provider) }
            return transcript
        } catch SpeechRecognitionError.cloudUnavailable(let reason) {
            guard let provider = engine.cloudProvider else { throw SpeechRecognitionError.cloudUnavailable(reason) }
            models.recordCloudResult(reason, for: provider)
            guard let fallback = SpeechModelCatalog.local.first(where: { models.state(of: $0.id).isDownloaded }) else {
                throw SpeechRecognitionError.cloudUnavailable(reason)
            }
            logger.info("\(provider.rawValue, privacy: .public) unavailable; transcribing with \(fallback.id.rawValue, privacy: .public)")
            return try await speech.transcribe(audio, with: fallback.id, options: TranscriptionOptions(languageCode: settings.dictationLanguage))
        }
    }

    // MARK: - Live preview

    /// The preview transcribes only the most recent audio: one fixed-size pass, however long
    /// the dictation. The pill shows the end of the text anyway.
    private static let previewWindow: Double = 12

    private func startLivePreview(sessionID: UUID) {
        guard settings.settings.livePreview else { return }
        let model = settings.settings.speechModel
        // Only Parakeet is fast enough for a rolling preview (~50 ms a window). Whisper and Cohere
        // are too slow, and cloud models would send the audio again every second.
        guard SpeechModelCatalog.descriptor(for: model).engine == .parakeet else { return }
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            var lastCount = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(900))
                guard let self, !Task.isCancelled, self.phase == .listening, self.session?.id == sessionID else { return }
                // Only re-run when there's meaningfully more audio.
                let count = await self.recorder.sampleCount()
                guard count >= AudioSamples.sampleRate, count - lastCount >= AudioSamples.sampleRate / 2 else { continue }
                lastCount = count
                let audio = await self.recorder.recentSamples(seconds: Self.previewWindow)
                guard let transcript = try? await self.speech.transcribe(audio, with: model) else { continue }
                guard !Task.isCancelled, self.phase == .listening, self.session?.id == sessionID else { return }
                self.partialText = transcript.text
            }
        }
    }

    // MARK: - State helpers

    private func updateLevel(_ newLevel: Float) {
        guard phase == .listening else { return }
        // Fast attack, slower release reads as natural motion.
        level = newLevel > level ? newLevel : level * 0.7 + newLevel * 0.3
    }

    private func microphoneInterrupted() {
        guard phase.isRecording else { return }
        // What was said before the microphone went away is still there: write it out like a normal stop.
        if phase == .listening, let started = session?.recordingStartedAt, Date().timeIntervalSince(started) > 1 {
            logger.info("Microphone disconnected; finishing with what was recorded")
            interpreter.reset()
            stop()
            return
        }
        previewTask?.cancel()
        activityTask?.cancel()
        limitTask?.cancel()
        session = nil
        interpreter.reset()
        Task { await recorder.cancel() }
        fail(.microphoneDisconnected)
    }

    private func finishWithoutText(_ failure: DictationFailure) {
        session = nil
        workTask = nil
        interpreter.reset()
        fail(failure)
    }

    /// Informational refusals that never started a session.
    private func reject(_ failure: DictationFailure) {
        logger.info("Dictation not started: \(failure.message, privacy: .public)")
        interpreter.reset()
        showNotice(failure.message, isError: false)
    }

    private func fail(_ failure: DictationFailure) {
        if !failure.isInformational {
            recentErrors = Array(([(Date(), failure.message)] + recentErrors).prefix(20))
        }
        interpreterSafeTransition(to: .failed(failure))
        showNotice(failure.message, isError: !failure.isInformational)
        logger.info("Dictation ended: \(failure.message, privacy: .public)")
        settle(after: failure.isInformational ? .milliseconds(1400) : .milliseconds(3000))
    }

    private func settle(after delay: Duration) {
        settleTask?.cancel()
        if !phase.isBusy { isEditingSelection = false }
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, !self.phase.isBusy else { return }
            self.interpreterSafeTransition(to: .idle)
            self.partialText = ""
            self.level = 0
            // Whatever happened during the session, idle means the microphone is closed.
            Task { [recorder = self.recorder] in await recorder.ensureIdle() }
            self.inserter.discardPreparedPaste()
            if let critical = self.pendingMemoryRelief {
                self.pendingMemoryRelief = nil
                self.relieveMemoryPressure(critical: critical)
            }
        }
    }

    private func interpreterSafeTransition(to next: DictationPhase) {
        if machine.transition(to: next) {
            phase = next
            updateSystemActivity()
            onPhaseChange?(next)
        } else {
            logger.debug("Ignored transition \(String(describing: self.machine.phase), privacy: .public) → \(String(describing: next), privacy: .public)")
        }
    }

    /// While dictating, keep macOS from App-Napping Oria (it runs as a background accessory
    /// app with its Dock icon hidden) so timers, audio callbacks and insertion stay on time.
    private func updateSystemActivity() {
        if phase.isBusy, systemActivity == nil {
            systemActivity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .latencyCritical], reason: "Dictation in progress")
        } else if !phase.isBusy, let activity = systemActivity {
            ProcessInfo.processInfo.endActivity(activity)
            systemActivity = nil
        }
    }

    private func showNotice(_ message: String, isError: Bool) {
        noticeTask?.cancel()
        notice = Notice(message: message, isError: isError)
        onPhaseChange?(phase)
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: isError ? .seconds(3) : .milliseconds(1600))
            guard !Task.isCancelled else { return }
            self?.notice = nil
            if let self { self.onPhaseChange?(self.phase) }
        }
    }

    private func clearNotice() {
        noticeTask?.cancel()
        notice = nil
    }
}
