import Foundation

/// One-time move of everything saved under Oria's previous name, Voce, so an update keeps the
/// user's downloaded models, history, dictionary, snippets, settings and window positions.
///
/// Runs at launch before anything reads settings or touches the data folder. It never
/// overwrites: data moves only when Oria has none of its own yet.
public enum LegacyMigration {
    public static let legacyFolderName = "Voce"
    public static let legacyDefaultsDomain = "com.voce.app"
    public static let legacySettingsKey = "VoceSettings.v1"
    /// Set after the first run; later launches skip the migration entirely.
    static let completedKey = "LegacyMigration.voce.completed"
    static let legacyWindowPrefix = "NSWindow Frame Voce."
    static let windowPrefix = "NSWindow Frame Oria."

    public struct Report: Equatable, Sendable {
        public var movedData = false
        public var copiedSettings = false
        public var copiedWindowFrames = 0
    }

    /// - Parameters:
    ///   - paths: Oria's data locations.
    ///   - legacyRoot: Voce's data folder (defaults to the sibling `Voce` folder).
    ///   - defaults: Oria's preferences.
    ///   - legacyDefaults: Voce's preferences (nil when there are none).
    @discardableResult
    public static func run(
        paths: OriaPaths = .standard,
        legacyRoot: URL? = nil,
        defaults: UserDefaults = .standard,
        legacyDefaults: UserDefaults? = UserDefaults(suiteName: legacyDefaultsDomain)
    ) -> Report {
        var report = Report()
        guard !defaults.bool(forKey: completedKey) else { return report }
        defer { defaults.set(true, forKey: completedKey) }
        let fileManager = FileManager.default
        let oldRoot = legacyRoot ?? paths.root.deletingLastPathComponent().appendingPathComponent(legacyFolderName, isDirectory: true)

        // Data folder: a rename on the same volume, so even gigabytes of models move instantly.
        if fileManager.fileExists(atPath: oldRoot.path), !fileManager.fileExists(atPath: paths.root.path) {
            do {
                try fileManager.createDirectory(at: paths.root.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fileManager.moveItem(at: oldRoot, to: paths.root)
                report.movedData = true
            } catch {
                OriaLog.logger(.app).error("Couldn't move Voce data to Oria: \(error.localizedDescription, privacy: .public)")
            }
        }

        guard let legacyDefaults else { return report }

        // Settings: same JSON, with the one value whose name changed.
        if defaults.data(forKey: SettingsPersistence.key) == nil,
            let data = legacyDefaults.data(forKey: legacySettingsKey),
            let json = String(data: data, encoding: .utf8)
        {
            let migrated = json.replacingOccurrences(of: "\"voceWriter\"", with: "\"oriaWriter\"")
            defaults.set(Data(migrated.utf8), forKey: SettingsPersistence.key)
            report.copiedSettings = true
        }

        // Window positions.
        for (key, value) in legacyDefaults.dictionaryRepresentation() where key.hasPrefix(legacyWindowPrefix) {
            let newKey = windowPrefix + key.dropFirst(legacyWindowPrefix.count)
            if defaults.object(forKey: newKey) == nil {
                defaults.set(value, forKey: newKey)
                report.copiedWindowFrames += 1
            }
        }
        return report
    }
}
