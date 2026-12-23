import Foundation

public enum AudioRetention: String, Codable, CaseIterable, Sendable, Identifiable {
    case never
    case oneDay
    case sevenDays
    case thirtyDays
    case forever

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .never: "Never"
        case .oneDay: "24 hours"
        case .sevenDays: "7 days"
        case .thirtyDays: "30 days"
        case .forever: "Forever"
        }
    }

    /// How long recordings are kept; nil means forever, zero means never stored.
    public var interval: TimeInterval? {
        switch self {
        case .never: 0
        case .oneDay: 86_400
        case .sevenDays: 7 * 86_400
        case .thirtyDays: 30 * 86_400
        case .forever: nil
        }
    }
}

public enum InsertionMethod: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Accessibility in native text fields, paste elsewhere.
    case automatic
    /// Always paste via the clipboard (restored afterwards).
    case paste

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: "Automatic"
        case .paste: "Always paste"
        }
    }
}

public enum CleanupEngine: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Oria Writer when downloaded, otherwise Apple Intelligence when available, otherwise rules.
    case automatic
    /// Oria's downloadable local model (MLX).
    case oriaWriter
    /// Apple's on-device Foundation Models (macOS 26+ with Apple Intelligence).
    case appleIntelligence
    /// Deterministic rules only.
    case rulesOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: "Automatic"
        case .oriaWriter: "Oria Writer (local model)"
        case .appleIntelligence: "Apple Intelligence (on-device)"
        case .rulesOnly: "Basic cleanup (no AI)"
        }
    }

    /// Picks the engine to use given what's installed and available.
    public func resolved(writerDownloaded: Bool, appleIntelligenceAvailable: Bool) -> CleanupEngine {
        switch self {
        case .automatic:
            if writerDownloaded { return .oriaWriter }
            if appleIntelligenceAvailable { return .appleIntelligence }
            return .rulesOnly
        case .oriaWriter: return writerDownloaded ? .oriaWriter : .rulesOnly
        case .appleIntelligence: return appleIntelligenceAvailable ? .appleIntelligence : .rulesOnly
        case .rulesOnly: return .rulesOnly
        }
    }
}

/// All user preferences. Decoding tolerates missing keys so new settings never reset old ones.
public struct OriaSettings: Codable, Equatable, Sendable {
    // General
    public var shortcut: HotkeyShortcut = .default
    public var activationMode: ActivationMode = .pushToTalk
    public var showFloatingIndicator = true
    public var showDockIcon = true
    /// At least one of the Dock icon and the menu bar icon is always shown.
    public var showMenuBarIcon = true
    public var playStartSound = true
    public var playStopSound = false
    /// ⌃⌥1…⌃⌥5 switch between the five modes.
    public var modeShortcutsEnabled = true

    // Dictation
    /// Core Audio device UID; nil follows the system default input.
    public var microphoneUID: String?
    public var speechModel: SpeechModelID = SpeechModelCatalog.defaultModel
    /// ISO 639-1 code for multilingual models; nil detects the language automatically.
    public var dictationLanguage: String?
    public var insertTrailingSpace = true
    public var smartCapitalization = true
    public var spokenCommands = true
    public var autoSubmit = false
    public var livePreview = true
    /// Toggle mode only: stop automatically after this much silence (once speech was heard).
    public var autoStopDelay: AutoStopDelay = .off
    public var vadSensitivity: VADSensitivity = .medium
    /// Download newer versions of installed models from their publishers automatically.
    public var autoUpdateModels = true

    // AI processing
    public var aiCleanupEnabled = true
    /// ⇧ + shortcut edits the selected text with a spoken instruction.
    public var selectionEditingEnabled = true
    public var cleanupEngine: CleanupEngine = .automatic
    public var defaultMode: DictationMode = .natural

    // Applications
    public var adaptToApplication = true
    public var applicationRules: [ApplicationRule] = []

    // History & privacy
    public var historyEnabled = true
    public var storeRawTranscript = true
    public var audioRetention: AudioRetention = .never
    public var applicationContextEnabled = true
    /// Suggest dictionary entries when the user corrects a word Oria typed. Off by default.
    public var vocabularyLearningEnabled = false

    // Advanced
    public var showTechnicalModelNames = false
    public var insertionMethod: InsertionMethod = .automatic

    public var hasCompletedOnboarding = false

    /// Bumped when a stored default changes meaning, so old defaults can be migrated.
    public static let currentSchemaVersion = 2
    public var schemaVersion = OriaSettings.currentSchemaVersion

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = OriaSettings()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        shortcut = value(.shortcut, defaults.shortcut)
        activationMode = value(.activationMode, defaults.activationMode)
        showFloatingIndicator = value(.showFloatingIndicator, defaults.showFloatingIndicator)
        showDockIcon = value(.showDockIcon, defaults.showDockIcon)
        showMenuBarIcon = value(.showMenuBarIcon, defaults.showMenuBarIcon)
        if !showDockIcon, !showMenuBarIcon { showMenuBarIcon = true }  // never unreachable
        playStartSound = value(.playStartSound, defaults.playStartSound)
        playStopSound = value(.playStopSound, defaults.playStopSound)
        modeShortcutsEnabled = value(.modeShortcutsEnabled, defaults.modeShortcutsEnabled)
        microphoneUID = try? container.decodeIfPresent(String.self, forKey: .microphoneUID)
        speechModel = value(.speechModel, defaults.speechModel)
        dictationLanguage = try? container.decodeIfPresent(String.self, forKey: .dictationLanguage)
        insertTrailingSpace = value(.insertTrailingSpace, defaults.insertTrailingSpace)
        smartCapitalization = value(.smartCapitalization, defaults.smartCapitalization)
        spokenCommands = value(.spokenCommands, defaults.spokenCommands)
        autoSubmit = value(.autoSubmit, defaults.autoSubmit)
        livePreview = value(.livePreview, defaults.livePreview)
        autoStopDelay = value(.autoStopDelay, defaults.autoStopDelay)
        vadSensitivity = value(.vadSensitivity, defaults.vadSensitivity)
        autoUpdateModels = value(.autoUpdateModels, defaults.autoUpdateModels)
        aiCleanupEnabled = value(.aiCleanupEnabled, defaults.aiCleanupEnabled)
        selectionEditingEnabled = value(.selectionEditingEnabled, defaults.selectionEditingEnabled)
        cleanupEngine = value(.cleanupEngine, defaults.cleanupEngine)
        defaultMode = value(.defaultMode, defaults.defaultMode)
        adaptToApplication = value(.adaptToApplication, defaults.adaptToApplication)
        applicationRules = value(.applicationRules, defaults.applicationRules)
        historyEnabled = value(.historyEnabled, defaults.historyEnabled)
        storeRawTranscript = value(.storeRawTranscript, defaults.storeRawTranscript)
        audioRetention = value(.audioRetention, defaults.audioRetention)
        applicationContextEnabled = value(.applicationContextEnabled, defaults.applicationContextEnabled)
        vocabularyLearningEnabled = value(.vocabularyLearningEnabled, defaults.vocabularyLearningEnabled)
        showTechnicalModelNames = value(.showTechnicalModelNames, defaults.showTechnicalModelNames)
        insertionMethod = value(.insertionMethod, defaults.insertionMethod)
        hasCompletedOnboarding = value(.hasCompletedOnboarding, defaults.hasCompletedOnboarding)
        let storedVersion = (try? container.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 1
        // v1 stored Apple Intelligence as the default engine; v2 defaults to Automatic.
        if storedVersion < 2, cleanupEngine == .appleIntelligence { cleanupEngine = .automatic }
        schemaVersion = Self.currentSchemaVersion
        if !SpeechModelCatalog.isAvailable(speechModel) { speechModel = defaults.speechModel }
    }
}

/// Persists `OriaSettings` as JSON in UserDefaults.
public struct SettingsPersistence: Sendable {
    public static let key = "OriaSettings.v1"
    private let suiteName: String?

    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults { suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    public func load() -> OriaSettings {
        guard let data = defaults.data(forKey: Self.key),
            let settings = try? JSONDecoder().decode(OriaSettings.self, from: data)
        else { return OriaSettings() }
        return settings
    }

    public func save(_ settings: OriaSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.key)
    }

    public func reset() {
        defaults.removeObject(forKey: Self.key)
    }
}
