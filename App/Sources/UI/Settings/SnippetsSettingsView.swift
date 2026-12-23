import SwiftUI
import UniformTypeIdentifiers
import OriaCore

/// Dictionary tab: custom words and voice snippets.
struct DictionarySettingsView: View {
    let model: AppModel
    @State private var section: Section = .words

    enum Section: String, CaseIterable, Identifiable {
        case words = "Words"
        case snippets = "Snippets"
        var id: String { rawValue }
    }

    var body: some View {
        SettingsTab.vocabulary.page {
            OriaSegmented(selection: $section, options: Section.allCases.map { ($0, $0.rawValue) })
                .frame(maxWidth: .infinity)
            switch section {
            case .words: VocabularySettingsView(model: model)
            case .snippets: SnippetsSettingsView(model: model)
            }
        }
    }
}

/// One entry in a dictionary or snippet list: click to edit, hover for delete.
struct EditableListRow: View {
    let title: String
    let detail: String?
    let edit: () -> Void
    let delete: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.oria(13, .medium)).lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail).font(.oria(11.5)).foregroundStyle(OriaTheme.secondaryText).lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button(action: edit) { Image(systemName: "pencil") }
                    .help("Edit")
                Button(action: delete) { Image(systemName: "trash") }
                    .help("Delete")
            }
            .buttonStyle(OriaIconButtonStyle(size: 24))
            .opacity(isHovered ? 1 : 0)
            .accessibilityHidden(!isHovered)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.white.opacity(isHovered ? 0.04 : 0))
        .oriaRowSeparator()
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: edit)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Edit…", action: edit)
            Button("Delete", role: .destructive, action: delete)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Edit", edit)
        .accessibilityAction(named: "Delete", delete)
    }
}

/// The toolbar under a list: add, import, export and a status line.
struct ListToolbar: View {
    let addTitle: String
    let status: String?
    let canExport: Bool
    let add: () -> Void
    let importAction: () -> Void
    let exportAction: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: add) { Label(addTitle, systemImage: "plus") }
                .buttonStyle(OriaButtonStyle(kind: .primary, compact: true))
            if let status {
                Text(status).font(.oria(11.5)).foregroundStyle(OriaTheme.secondaryText).lineLimit(1)
            }
            Spacer()
            Button("Import…", action: importAction).buttonStyle(OriaButtonStyle(compact: true))
            Button("Export…", action: exportAction).buttonStyle(OriaButtonStyle(compact: true)).disabled(!canExport)
        }
        .oriaRowPadding()
    }
}

struct SnippetsSettingsView: View {
    let model: AppModel
    @State private var editing: Snippet?
    @State private var isAdding = false
    @State private var status: String?

    private var service: SnippetService { model.snippets }

    var body: some View {
        OriaSection("Snippets", footer: "Say a phrase to insert saved text — “my calendar link” for your booking URL, “my address” for your address. Inserted exactly as saved, even mid-sentence.") {
            if service.snippets.isEmpty {
                EmptyListView(
                    symbol: "text.bubble", title: "No snippets yet",
                    message: "Add one for text you type often: a link, your address, a sign-off.")
                    .frame(maxWidth: .infinity)
            }
            ForEach(service.snippets) { snippet in
                EditableListRow(
                    title: "“\(snippet.trigger)”",
                    detail: snippet.expansion.replacingOccurrences(of: "\n", with: " ⏎ "),
                    edit: { editing = snippet },
                    delete: { service.remove(ids: [snippet.id]) })
            }
            ListToolbar(
                addTitle: "Add Snippet", status: status ?? service.lastError, canExport: !service.snippets.isEmpty,
                add: { isAdding = true }, importAction: importSnippets, exportAction: exportSnippets)
        }
        .sheet(isPresented: $isAdding) {
            SnippetEditor(snippet: Snippet(trigger: "", expansion: ""), existing: service.snippets, isNew: true) { service.add($0) }
        }
        .sheet(item: $editing) { snippet in
            SnippetEditor(snippet: snippet, existing: service.snippets, isNew: false) { service.update($0) }
        }
    }

    private func importSnippets() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Choose an Oria snippets file (.json)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let added = try service.importSnippets(from: url)
            status = added == 1 ? "Imported 1 snippet" : "Imported \(added) snippets"
        } catch {
            status = "Import failed: \(error.localizedDescription)"
        }
    }

    private func exportSnippets() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Oria Snippets.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try service.exportSnippets(to: url)
            status = "Exported \(service.snippets.count) snippets"
        } catch {
            status = "Export failed: \(error.localizedDescription)"
        }
    }
}

private struct SnippetEditor: View {
    @State var snippet: Snippet
    let existing: [Snippet]
    let isNew: Bool
    let save: (Snippet) -> Void

    private var problem: String? {
        Snippet.validationMessage(
            trigger: snippet.trigger, expansion: snippet.expansion, existing: existing, editingID: isNew ? nil : snippet.id)
    }

    var body: some View {
        EditorSheet(title: isNew ? "New Snippet" : "Edit Snippet", canSave: problem == nil, save: {
            snippet.trigger = snippet.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
            save(snippet)
        }) {
            EditorField(label: "When I say") {
                TextField("my calendar link", text: $snippet.trigger)
                    .textFieldStyle(OriaFieldStyle())
                    .accessibilityLabel("Trigger phrase")
            }
            EditorField(label: "Insert") {
                TextEditor(text: $snippet.expansion)
                    .font(.oria(13))
                    .frame(height: 110)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(OriaTheme.field))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
                    .accessibilityLabel("Text to insert")
            }
            if let problem {
                NoticeText(problem)
            } else {
                FootnoteText("Tip: pick a phrase you wouldn’t say by accident. Oria matches it anywhere in a dictation.")
            }
        }
    }
}

/// A themed editor sheet: title, fields, Cancel and Save.
struct EditorSheet<Content: View>: View {
    let title: String
    let canSave: Bool
    let save: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.oria(15, .semibold))
            content
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(.oriaSecondary)
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    save()
                    dismiss()
                }
                .buttonStyle(.oriaPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 440)
        .background(OriaBackground())
        .oriaThemed()
    }
}

/// A labelled field in an editor sheet.
struct EditorField<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.oria(11.5, .medium)).foregroundStyle(OriaTheme.secondaryText)
            content
        }
    }
}

/// Centered empty state for lists.
struct EmptyListView: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            IconTile(symbol: symbol, size: 40)
            Text(title).font(.oria(13.5, .semibold))
            Text(message)
                .font(.oria(12))
                .foregroundStyle(OriaTheme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
        }
        .padding(.vertical, 22)
        .padding(.horizontal)
    }
}
