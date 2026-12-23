import SwiftUI
import UniformTypeIdentifiers
import OriaCore

struct VocabularySettingsView: View {
    let model: AppModel
    @State private var editing: VocabularyEntry?
    @State private var isAdding = false
    @State private var status: String?

    private var vocabulary: VocabularyService { model.vocabulary }

    var body: some View {
        OriaSection("Words", footer: "Names and terms Oria should always spell your way. Add how they sound when the recognizer gets them wrong, like “super base” → Supabase.") {
            if vocabulary.entries.isEmpty {
                EmptyListView(
                    symbol: "character.book.closed", title: "Your dictionary is empty",
                    message: "Add product names, people and jargon so Oria always spells them right.")
                    .frame(maxWidth: .infinity)
            }
            ForEach(vocabulary.entries) { entry in
                EditableListRow(
                    title: entry.term,
                    detail: detail(for: entry),
                    edit: { editing = entry },
                    delete: { vocabulary.remove(ids: [entry.id]) })
            }
            ListToolbar(
                addTitle: "Add Word", status: status ?? vocabulary.lastError, canExport: !vocabulary.entries.isEmpty,
                add: { isAdding = true }, importAction: importEntries, exportAction: exportEntries)
        }

        OriaSection {
            OriaToggleRow("Suggest words when I correct Oria’s spelling", isOn: Binding(
                get: { model.settings.settings.vocabularyLearningEnabled },
                set: { model.settings.settings.vocabularyLearningEnabled = $0 }))
        }
        .sheet(isPresented: $isAdding) {
            VocabularyEditor(entry: VocabularyEntry(term: "")) { vocabulary.add($0) }
        }
        .sheet(item: $editing) { entry in
            VocabularyEditor(entry: entry) { vocabulary.update($0) }
        }
    }

    private func detail(for entry: VocabularyEntry) -> String {
        var parts: [String] = []
        if !entry.spokenForms.isEmpty { parts.append("heard as " + entry.spokenForms.joined(separator: ", ")) }
        if let replacement = entry.replacement, !replacement.isEmpty { parts.append("inserts “\(replacement)”") }
        return parts.joined(separator: " · ")
    }

    private func importEntries() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText]
        panel.allowsMultipleSelection = false
        panel.message = "Choose an Oria dictionary (.json) or a text file with one word per line."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let added = try vocabulary.importEntries(from: url)
            status = added == 1 ? "Imported 1 word" : "Imported \(added) words"
        } catch {
            status = "Import failed: \(error.localizedDescription)"
        }
    }

    private func exportEntries() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Oria Dictionary.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try vocabulary.exportEntries(to: url)
            status = "Exported \(vocabulary.entries.count) words"
        } catch {
            status = "Export failed: \(error.localizedDescription)"
        }
    }
}

private struct VocabularyEditor: View {
    @State var entry: VocabularyEntry
    let save: (VocabularyEntry) -> Void
    @State private var spokenForms = ""

    init(entry: VocabularyEntry, save: @escaping (VocabularyEntry) -> Void) {
        _entry = State(initialValue: entry)
        _spokenForms = State(initialValue: entry.spokenForms.joined(separator: ", "))
        self.save = save
    }

    var body: some View {
        EditorSheet(title: entry.term.isEmpty ? "Add Word" : "Edit Word", canSave: !entry.term.trimmingCharacters(in: .whitespaces).isEmpty, save: {
            entry.term = entry.term.trimmingCharacters(in: .whitespaces)
            entry.spokenForms = spokenForms.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            save(entry)
        }) {
            EditorField(label: "Word or phrase") {
                TextField("Supabase", text: $entry.term).textFieldStyle(OriaFieldStyle())
            }
            EditorField(label: "Also heard as") {
                TextField("super base, supa base", text: $spokenForms).textFieldStyle(OriaFieldStyle())
            }
            EditorField(label: "Pronunciation hint") {
                TextField("Optional", text: Binding(get: { entry.pronunciation ?? "" }, set: { entry.pronunciation = $0.isEmpty ? nil : $0 }))
                    .textFieldStyle(OriaFieldStyle())
            }
            EditorField(label: "Insert instead") {
                TextField("Optional replacement text", text: Binding(get: { entry.replacement ?? "" }, set: { entry.replacement = $0.isEmpty ? nil : $0 }))
                    .textFieldStyle(OriaFieldStyle())
            }
            FootnoteText("Separate multiple spellings with commas. Oria also matches common variants automatically, like “next js” for Next.js.")
        }
    }
}
