import Foundation
import Testing
@testable import OriaCore

@Suite struct ConsumedKeysTests {
    private enum Step { case press(repeats: Bool, consumed: Bool), release, reset }

    /// What is kept back at each step for one key (49 is Space).
    private func keptBack(_ steps: [Step]) -> [Bool] {
        var keys = ConsumedKeys()
        return steps.map { step in
            switch step {
            case .press(let repeats, let consumed): keys.press(49, isRepeat: repeats, consumed: consumed)
            case .release: keys.release(49)
            case .reset: { keys.reset(); return false }()
            }
        }
    }

    @Test func theShortcutKeyIsKeptBackUntilItsRelease() {
        // ⌃Space pressed, ⌃ let go first (Space still repeats), then Space let go.
        #expect(keptBack([.press(repeats: false, consumed: true), .press(repeats: true, consumed: false), .release]) == [true, true, true])
    }

    @Test func anOrdinaryPressReachesTheAppBothWays() {
        // The app must see the release, or it takes the key as held.
        #expect(keptBack([.press(repeats: false, consumed: false), .press(repeats: true, consumed: false), .release]) == [false, false, false])
        #expect(keptBack([.press(repeats: false, consumed: true), .release, .press(repeats: false, consumed: false), .release])
            == [true, true, false, false])
    }

    @Test func aMissedReleaseDoesNotSwallowTheNextPress() {
        #expect(keptBack([.press(repeats: false, consumed: true), .press(repeats: false, consumed: false), .release]) == [true, false, false])
        #expect(keptBack([.press(repeats: false, consumed: true), .reset, .release]) == [true, false, false])
    }
}

@Suite struct StorageRecoveryTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("OriaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func aDamagedHistoryIsSetAsideAndReplaced() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("History.sqlite")
        let garbage = Data(repeating: 0x5A, count: 8192)
        try garbage.write(to: url)
        let (store, moved) = try HistoryStore.open(url: url)
        #expect(try Data(contentsOf: #require(moved)) == garbage)
        #expect(try await store.count() == 0)
        // A healthy database opens as it is.
        #expect(try HistoryStore.open(url: url).setAside == nil)
    }

    @Test func oldRecordingsAreRemovedByDate() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = directory.appendingPathComponent("old.wav"), new = directory.appendingPathComponent("new.wav")
        let folder = directory.appendingPathComponent("folder")
        try Data([1]).write(to: old)
        try Data([1]).write(to: new)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for url in [old, folder] {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100_000)], ofItemAtPath: url.path)
        }
        OriaPaths.removeFiles(in: directory, writtenBefore: Date(timeIntervalSinceNow: -86_400))
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)) == ["new.wav", "folder"])
        OriaPaths.removeFiles(in: directory.appendingPathComponent("missing"), writtenBefore: Date())
    }
}
