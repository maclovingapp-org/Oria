import Foundation
import Testing
@testable import OriaCore

@Suite("Migration from Voce")
struct LegacyMigrationTests {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oria-migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func defaults() -> UserDefaults {
        let name = "oria.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func movesDataFolderAndSettings() throws {
        let base = try scratch()
        let legacy = base.appendingPathComponent("Voce", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy.appendingPathComponent("Models"), withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: legacy.appendingPathComponent("Snippets.json"))
        let paths = OriaPaths(root: base.appendingPathComponent("Oria", isDirectory: true))

        let oldDefaults = defaults()
        oldDefaults.set(Data(#"{"cleanupEngine":"voceWriter","defaultMode":"message"}"#.utf8), forKey: LegacyMigration.legacySettingsKey)
        oldDefaults.set("1 2 3 4", forKey: "NSWindow Frame Voce.Settings")
        let newDefaults = defaults()

        let report = LegacyMigration.run(paths: paths, legacyRoot: legacy, defaults: newDefaults, legacyDefaults: oldDefaults)

        #expect(report == .init(movedData: true, copiedSettings: true, copiedWindowFrames: 1))
        #expect(FileManager.default.fileExists(atPath: paths.snippets.path))
        #expect(FileManager.default.fileExists(atPath: paths.models.path))
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        let settings = try #require(newDefaults.data(forKey: SettingsPersistence.key))
        #expect(String(decoding: settings, as: UTF8.self).contains(#""oriaWriter""#))
        #expect(newDefaults.string(forKey: "NSWindow Frame Oria.Settings") == "1 2 3 4")
    }

    @Test func neverOverwritesExistingOriaData() throws {
        let base = try scratch()
        let legacy = base.appendingPathComponent("Voce", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let paths = OriaPaths(root: base.appendingPathComponent("Oria", isDirectory: true))
        try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)

        let oldDefaults = defaults()
        oldDefaults.set(Data("{}".utf8), forKey: LegacyMigration.legacySettingsKey)
        let newDefaults = defaults()
        newDefaults.set(Data(#"{"defaultMode":"verbatim"}"#.utf8), forKey: SettingsPersistence.key)

        let report = LegacyMigration.run(paths: paths, legacyRoot: legacy, defaults: newDefaults, legacyDefaults: oldDefaults)

        #expect(report == .init())
        #expect(FileManager.default.fileExists(atPath: legacy.path))
        #expect(newDefaults.data(forKey: SettingsPersistence.key) == Data(#"{"defaultMode":"verbatim"}"#.utf8))
    }

    @Test func runsOnlyOnce() throws {
        let base = try scratch()
        let legacy = base.appendingPathComponent("Voce", isDirectory: true)
        let paths = OriaPaths(root: base.appendingPathComponent("Oria", isDirectory: true))
        let newDefaults = defaults()
        LegacyMigration.run(paths: paths, legacyRoot: legacy, defaults: newDefaults, legacyDefaults: nil)
        // Voce data appearing later (e.g. an old copy launched again) is left alone.
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let report = LegacyMigration.run(paths: paths, legacyRoot: legacy, defaults: newDefaults, legacyDefaults: nil)
        #expect(report == .init())
        #expect(FileManager.default.fileExists(atPath: legacy.path))
    }

    @Test func nothingToMigrate() throws {
        let base = try scratch()
        let paths = OriaPaths(root: base.appendingPathComponent("Oria", isDirectory: true))
        let report = LegacyMigration.run(paths: paths, legacyRoot: base.appendingPathComponent("Voce"), defaults: defaults(), legacyDefaults: nil)
        #expect(report == .init())
    }
}
