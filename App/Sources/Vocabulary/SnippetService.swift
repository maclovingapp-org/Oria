import Foundation
import Observation
import OriaCore

/// The user's voice snippets, persisted to Snippets.json.
@MainActor
@Observable
final class SnippetService {
    private(set) var snippets: [Snippet] = []
    private(set) var lastError: String?

    /// Rebuilt whenever snippets change; reused by every dictation.
    @ObservationIgnored private(set) var expander = SnippetExpander(snippets: [])
    @ObservationIgnored private let store: SnippetStore

    init(store: SnippetStore) {
        self.store = store
        do {
            snippets = try store.load()
        } catch {
            // Keep the unreadable file instead of overwriting it on the next save.
            let kept = OriaPaths.setAsideUnreadable(store.url)
            lastError = "Couldn't read your snippets: \(error.localizedDescription)"
                + (kept.map { " The file was kept as \($0.lastPathComponent)." } ?? "")
        }
        expander = SnippetExpander(snippets: snippets)
    }

    func add(_ snippet: Snippet) {
        snippets.append(snippet)
        persist()
    }

    func update(_ snippet: Snippet) {
        guard let index = snippets.firstIndex(where: { $0.id == snippet.id }) else { return }
        snippets[index] = snippet
        persist()
    }

    func remove(ids: Set<Snippet.ID>) {
        snippets.removeAll { ids.contains($0.id) }
        persist()
    }

    func removeAll() {
        snippets = []
        persist()
    }

    @discardableResult
    func importSnippets(from url: URL) throws -> Int {
        let imported = try SnippetStore.decode(Data(contentsOf: url))
        let merged = SnippetStore.merge(snippets, with: imported)
        let added = merged.count - snippets.count
        snippets = merged
        persist()
        return added
    }

    func exportSnippets(to url: URL) throws {
        try SnippetStore.encode(snippets).write(to: url, options: [.atomic])
    }

    private func persist() {
        expander = SnippetExpander(snippets: snippets)
        do {
            try store.save(snippets)
            lastError = nil
        } catch {
            lastError = "Couldn't save your snippets: \(error.localizedDescription)"
        }
    }
}
