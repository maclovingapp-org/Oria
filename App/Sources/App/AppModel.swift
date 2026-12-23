import AppKit
import Observation
import OriaCore
import OriaEngines
import OriaLLM

/// Composition root: owns every service and wires them together.
@MainActor
@Observable
final class AppModel {
    let paths: OriaPaths
    let settings: SettingsStore
    let permissions: PermissionsMonitor
    let models: ModelLibrary
    let vocabulary: VocabularyService
    let snippets: SnippetService
    let history: HistoryService
    let dictation: DictationController
    let learning: VocabularyLearning
    let updates = UpdateController()
    @ObservationIgnored let speech: SpeechEngineHost
    @ObservationIgnored let hotkeys: HotkeyMonitor
    @ObservationIgnored private(set) var windows: WindowCoordinator!
    @ObservationIgnored private var statusItem: StatusItemController?
    @ObservationIgnored private var indicator: RecordingIndicatorController?
    @ObservationIgnored private var suggestionPanel: SuggestionPanelController?
    @ObservationIgnored private var memoryPressureSource: DispatchSourceMemoryPressure?
    @ObservationIgnored private var deviceObservation: DeviceObservation?
    @ObservationIgnored private let logger = OriaLog.logger(.app)

    private(set) var microphoneName = "System Default"

    init(paths: OriaPaths = .standard) {
        self.paths = paths
        _ = try? paths.ensureDirectory(paths.root)
        settings = SettingsStore()
        permissions = PermissionsMonitor()
        let store = SpeechModelStore(paths: paths)
        models = ModelLibrary(store: store, languageStore: LanguageModelStore(paths: paths), paths: paths)
        speech = SpeechEngineHost(store: store)
        vocabulary = VocabularyService(store: VocabularyStore(url: paths.vocabulary))
        snippets = SnippetService(store: SnippetStore(url: paths.snippets))
        history = HistoryService(paths: paths)
        learning = VocabularyLearning(vocabulary: vocabulary)
        dictation = DictationController(
            settings: settings, permissions: permissions, models: models, speech: speech,
            vocabulary: vocabulary, snippets: snippets, history: history,
            writer: MLXCleanupProvider(store: models.languageStore),
            vad: VoiceActivityDetector(paths: paths),
            learning: learning)
        hotkeys = HotkeyMonitor(shortcut: settings.settings.shortcut)
    }

    func start() {
        windows = WindowCoordinator(model: self)
        statusItem = StatusItemController(model: self)
        statusItem?.setVisible(settings.settings.showMenuBarIcon)
        indicator = RecordingIndicatorController(dictation: dictation, settings: settings)
        suggestionPanel = SuggestionPanelController(learning: learning)

        hotkeys.onEvent = { [weak self] event in self?.dictation.handle(event) }
        hotkeys.modeShortcutsEnabled = settings.settings.modeShortcutsEnabled
        dictation.onPhaseChange = { [weak self] phase in
            guard let self else { return }
            self.hotkeys.capturesEscape = phase.isBusy
            self.indicator?.update()
            self.statusItem?.refresh()
        }
        permissions.onChange = { [weak self] in self?.permissionsChanged() }
        models.isIdle = { [weak self] in self.map { !$0.dictation.phase.isBusy } ?? true }
        models.willReplace = { [weak self] target in
            guard let self else { return }
            switch target {
            case .speech(let id):
                if await self.speech.loadedModel == id { await self.speech.unloadAll() }
            case .writer:
                await self.dictation.releaseModels()
            }
        }
        models.didUpdate = { [weak self] target in
            guard let self else { return }
            if target == .writer || target == .speech(self.settings.settings.speechModel) { self.dictation.warmUp() }
        }
        scheduleModelUpdates()
        models.onDownloaded = { [weak self] id in
            guard let self else { return }
            self.statusItem?.refresh()
            if id == self.settings.settings.speechModel { self.dictation.warmUp() }
            self.dictation.prepareVoiceActivityDetection()
        }
        models.onWriterChanged = { [weak self] in
            guard let self else { return }
            Task { await self.dictation.writerAvailabilityChanged() }
        }
        settings.observe { [weak self] old, new in self?.settingsChanged(old: old, new: new) }

        refreshMicrophoneName()
        deviceObservation = AudioDevices.observeChanges { [weak self] in
            Task { @MainActor in self?.refreshMicrophoneName() }
        }
        startMemoryPressureMonitoring()
        observeDownloadProgress()

        permissionsChanged()
        dictation.warmUp()
        Task { await history.enforceRetention(settings.settings.audioRetention) }
        LaunchAtLogin.reconcileLocation()

        if !settings.settings.hasCompletedOnboarding {
            windows.showOnboarding()
        }
        #if DEBUG
            installDebugHooks()
        #endif
        logger.info("Oria started")
    }

    func shutdown() {
        hotkeys.stop()
        dictation.prepareForTermination()
    }

    // MARK: - Derived state

    var isSpeechModelReady: Bool {
        models.state(of: settings.settings.speechModel).isDownloaded
    }

    /// A short description of what still needs setting up, or nil when ready.
    var setupIssue: String? {
        if permissions.microphone != .granted { return "Allow microphone access so Oria can hear you." }
        if permissions.accessibility != .granted { return "Allow Accessibility so Oria can type into other apps." }
        if models.isAnyDownloading { return nil }
        if !isSpeechModelReady { return "Download a speech model to start dictating." }
        return nil
    }

    var statusText: String {
        if let notice = dictation.notice, notice.isError { return "Error" }
        switch dictation.phase {
        case .preparing, .listening: return "Listening"
        case .finalizingAudio, .transcribing, .processing, .inserting: return "Writing"
        default: break
        }
        if case .downloading(let progress) = models.state(of: settings.settings.speechModel) {
            return "Downloading \(Int(progress * 100))%"
        }
        return setupIssue == nil ? "Ready" : "Setup needed"
    }

    var shortcutDescription: String {
        let shortcut = settings.settings.shortcut.displayName
        switch settings.settings.activationMode {
        case .pushToTalk: return "Hold \(shortcut)"
        case .toggle: return "Press \(shortcut)"
        }
    }

    // MARK: - Dock

    /// Dock icon right-click menu: quick mode switching and windows.
    func dockMenu() -> NSMenu {
        let menu = NSMenu()
        for mode in DictationMode.allCases {
            let item = NSMenuItem(title: mode.displayName, action: #selector(DockMenuTarget.selectMode(_:)), keyEquivalent: "")
            item.target = dockTarget
            item.representedObject = mode.rawValue
            item.state = settings.settings.defaultMode == mode ? .on : .off
            item.image = NSImage(systemSymbolName: mode.symbolName, accessibilityDescription: nil)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let history = NSMenuItem(title: "History", action: #selector(DockMenuTarget.showHistory(_:)), keyEquivalent: "")
        history.target = dockTarget
        menu.addItem(history)
        return menu
    }

    @ObservationIgnored private lazy var dockTarget = DockMenuTarget(model: self)

    /// Applies Dock / menu bar icon visibility.
    func applyIconVisibility() {
        let settings = settings.settings
        let windowsOpen = windows?.hasVisibleWindows ?? false
        NSApp.setActivationPolicy(settings.showDockIcon || windowsOpen ? .regular : .accessory)
        statusItem?.setVisible(settings.showMenuBarIcon)
    }

    // MARK: - Actions

    /// Re-inserts text after the popover closes and focus returns to the previous app.
    func reinsertFromMenu(_ text: String) {
        statusItem?.closePopover()
        NSApp.deactivate()
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            dictation.reinsert(text)
        }
    }

    /// Checks for newer model versions shortly after launch, then hourly (each model is checked
    /// at most once a day). Only runs while "Keep models up to date" is on.
    private func scheduleModelUpdates() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(90))
            while !Task.isCancelled {
                guard let self else { return }
                if self.settings.settings.autoUpdateModels { await self.models.checkForUpdates() }
                try? await Task.sleep(for: .seconds(60 * 60))
            }
        }
    }

    /// Deletes history, recordings, dictionary, settings and cloud API keys. Models are kept
    /// unless requested.
    func clearAllData(includingModels: Bool) async {
        await history.deleteAll()
        vocabulary.removeAll()
        snippets.removeAll()
        if includingModels {
            await speech.unloadAll()
            for descriptor in SpeechModelCatalog.local {
                try? await models.delete(descriptor.id)
            }
            await dictation.releaseModels()
            try? models.deleteWriter()
        }
        for provider in CloudSpeechProvider.allCases { try? models.removeAPIKey(for: provider) }
        settings.resetToDefaults()
    }

    #if DEBUG
        /// Development only: `com.oria.debug.simulate` (object: audio file path) runs a
        /// full dictation from that file into the frontmost app. Used for automated testing.
        private func installDebugHooks() {
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.oria.debug.simulate"), object: nil, queue: .main
            ) { [weak self] notification in
                guard let object = notification.object as? String else { return }
                // "edit:<path>" simulates ⇧ + shortcut (edit the selection).
                let editing = object.hasPrefix("edit:")
                let path = editing ? String(object.dropFirst(5)) : object
                MainActor.assumeIsolated {
                    guard let self, let audio = try? AudioFileLoader.load(URL(fileURLWithPath: path)) else { return }
                    self.dictation.simulateDictation(audio: audio, editing: editing)
                }
            }
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.oria.debug.mic"), object: nil, queue: .main
            ) { [weak self] notification in
                // object: "cycle" | "cancel" | "quick" (see DictationController.debugMicrophone)
                let scenario = notification.object as? String ?? "cycle"
                MainActor.assumeIsolated {
                    guard let self else { return }
                    Task { await self.dictation.debugMicrophone(scenario) }
                }
            }
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.oria.debug.menubar"), object: nil, queue: .main
            ) { [weak self] notification in
                // object: "listening" | "working" | "success" | "attention" | "rest" | "live"
                let states: [String: GlowState] = ["listening": .listening, "working": .working, "success": .success, "attention": .attention, "rest": .hidden]
                let state = states[notification.object as? String ?? ""]
                MainActor.assumeIsolated { self?.statusItem?.debugState = state }
            }
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.oria.debug.popover"), object: nil, queue: .main
            ) { [weak self] notification in
                let close = (notification.object as? String) == "close"
                MainActor.assumeIsolated {
                    if close { self?.statusItem?.closePopover() } else { self?.statusItem?.showPopoverForInspection() }
                }
            }
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.oria.debug.hud"), object: nil, queue: .main
            ) { [weak self] notification in
                // object: "<state>[|offscreen][|text]"
                let parts = (notification.object as? String ?? "hidden").components(separatedBy: "|")
                MainActor.assumeIsolated {
                    if parts[0] == "capture", parts.count > 1 {
                        self?.indicator?.debugCapture(to: URL(fileURLWithPath: parts[1]))
                        return
                    }
                    RecordingIndicatorController.debugOffscreen = parts.contains("offscreen")
                    let text = parts.dropFirst().first { $0 != "offscreen" }
                    self?.dictation.debugPreviewHUD(parts[0], text: text)
                }
            }
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.oria.debug.window"), object: nil, queue: .main
            ) { [weak self] notification in
                // object: "settings:<tab>" | "history" | "orb[:time[:level]]" | "hide"
                let parts = (notification.object as? String ?? "hide").components(separatedBy: ":")
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch parts[0] {
                    case "settings": self.windows.showForInspection(settingsTab: SettingsTab(rawValue: parts.last ?? "") ?? .general)
                    case "history": self.windows.showHistoryForInspection()
                    case "orb":
                        // "orb" (live) | "orb:<time>" | "orb:<time>:<level>"
                        let time = parts.count > 1 ? Double(parts[1]) : nil
                        let level = parts.count > 2 ? Double(parts[2]) ?? 0.2 : 0.2
                        self.windows.showOrbLab(time: time, level: level)
                    default: self.windows.hideInspectionWindows()
                    }
                }
            }
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.oria.debug.snapshots"), object: nil, queue: .main
            ) { [weak self] notification in
                guard let path = notification.object as? String else { return }
                MainActor.assumeIsolated {
                    guard let self else { return }
                    Task { await DebugSnapshots.renderAll(model: self, to: URL(fileURLWithPath: path)) }
                }
            }
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.oria.debug.status"), object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.logger.info("Debug status: hotkey running=\(self.hotkeys.isRunning) enabled=\(self.hotkeys.isTapEnabled) phase=\(String(describing: self.dictation.phase), privacy: .public)")
                }
            }
        }
    #endif

    // MARK: - Reactions

    private func permissionsChanged() {
        if permissions.accessibility == .granted {
            if !hotkeys.isRunning, !hotkeys.start() {
                logger.error("Hotkey monitor failed to start despite Accessibility permission")
            }
        } else if hotkeys.isRunning {
            hotkeys.stop()
        }
        statusItem?.refresh()
    }

    private func settingsChanged(old: OriaSettings, new: OriaSettings) {
        if old.shortcut != new.shortcut { hotkeys.shortcut = new.shortcut }
        if old.showDockIcon != new.showDockIcon || old.showMenuBarIcon != new.showMenuBarIcon { applyIconVisibility() }
        hotkeys.modeShortcutsEnabled = new.modeShortcutsEnabled
        if old.microphoneUID != new.microphoneUID { refreshMicrophoneName() }
        if old.audioRetention != new.audioRetention {
            Task { await history.enforceRetention(new.audioRetention) }
        }
        if !new.vocabularyLearningEnabled { learning.stopTracking() }
        if old.storeRawTranscript, !new.storeRawTranscript {
            Task { await history.clearRawTranscripts() }
        }
        dictation.applySettings(old: old, new: new)
        indicator?.update()
        statusItem?.refresh()
    }

    private func refreshMicrophoneName() {
        if let uid = settings.settings.microphoneUID, let device = AudioDevices.device(withUID: uid) {
            microphoneName = device.name
        } else {
            microphoneName = AudioDevices.defaultInputDevice()?.name ?? "No microphone"
        }
    }

    /// Keeps the menu bar icon in sync with download progress without polling.
    private func observeDownloadProgress() {
        withObservationTracking {
            _ = models.states
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.statusItem?.refresh()
                self?.observeDownloadProgress()
            }
        }
    }

    /// Under memory pressure, drop the speech model; it reloads on the next dictation.
    private func startMemoryPressureMonitoring() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let critical = source.data.contains(.critical)
            MainActor.assumeIsolated {
                self.dictation.relieveMemoryPressure(critical: critical)
            }
        }
        source.resume()
        memoryPressureSource = source
    }
}

/// Objective-C target for Dock menu items.
@MainActor
final class DockMenuTarget: NSObject {
    private unowned let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    @objc func selectMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = DictationMode(rawValue: raw) else { return }
        model.dictation.setMode(mode)
    }

    @objc func showHistory(_ sender: NSMenuItem) {
        model.windows.showHistory()
    }
}
