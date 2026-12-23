import Foundation
import Observation
import OriaCore

/// The user's custom dictionary, persisted to Vocabulary.json.
@MainActor
@Observable
final class VocabularyService {
    private(set) var entries: [VocabularyEntry] = []
    private(set) var lastError: String?

    /// Rebuilt whenever entries change; reused by every dictation.
    @ObservationIgnored private(set) var replacer = VocabularyReplacer(entries: [])
    @ObservationIgnored private let store: VocabularyStore
    @ObservationIgnored private let logger = OriaLog.logger(.app)

    init(store: VocabularyStore) {
        self.store = store
        do {
            entries = try store.load()
        } catch {
            // Keep the unreadable file instead of overwriting it on the next save.
            let kept = OriaPaths.setAsideUnreadable(store.url)
            lastError = "Couldn't read your dictionary: \(error.localizedDescription)"
                + (kept.map { " The file was kept as \($0.lastPathComponent)." } ?? "")
            logger.error("Vocabulary load failed: \(error.localizedDescription, privacy: .public)")
        }
        replacer = VocabularyReplacer(entries: entries)
    }

    func add(_ entry: VocabularyEntry) {
        guard !entry.term.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        entries.append(entry)
        persist()
    }

    func update(_ entry: VocabularyEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index] = entry
        persist()
    }

    func remove(ids: Set<VocabularyEntry.ID>) {
        entries.removeAll { ids.contains($0.id) }
        persist()
    }

    func removeAll() {
        entries = []
        persist()
    }

    /// Returns the number of new entries added.
    @discardableResult
    func importEntries(from url: URL) throws -> Int {
        let data = try Data(contentsOf: url)
        let imported = VocabularyStore.parseImport(data)
        let merged = VocabularyStore.merge(entries, with: imported)
        let added = merged.count - entries.count
        entries = merged
        persist()
        return added
    }

    func exportEntries(to url: URL) throws {
        try VocabularyStore.encode(entries).write(to: url, options: [.atomic])
    }

    private func persist() {
        replacer = VocabularyReplacer(entries: entries)
        do {
            try store.save(entries)
            lastError = nil
        } catch {
            lastError = "Couldn't save your dictionary: \(error.localizedDescription)"
        }
    }
}
