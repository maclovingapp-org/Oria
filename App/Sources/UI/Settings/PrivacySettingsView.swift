import SwiftUI
import OriaCore

struct PrivacySettingsView: View {
    @Bindable var settings: SettingsStore
    let model: AppModel
    @State private var confirmClearAll = false
    @State private var confirmClearHistory = false
    @State private var includeModels = false
    @State private var historyCount: Int?

    init(model: AppModel) {
        self.model = model
        self.settings = model.settings
    }

    var body: some View {
        SettingsTab.privacy.page {
            OriaSection {
                if let cloud = SpeechModelCatalog.descriptor(for: settings.settings.speechModel).engine.cloudProvider {
                    PrivacyPromise(
                        symbol: "icloud.and.arrow.up", title: "Your voice is sent to \(cloud.displayName)",
                        detail: "You chose a cloud speech model, so each recording is uploaded to \(cloud.displayName) with your API key. Choose a local model in Models to keep audio on this Mac.")
                } else {
                    PrivacyPromise(symbol: "waveform", title: "Your voice stays on this Mac", detail: "Speech recognition runs locally. Audio is never uploaded.")
                }
                PrivacyPromise(symbol: "sparkles", title: "AI cleanup runs on-device", detail: "Oria Writer and Apple Intelligence process text locally.")
                PrivacyPromise(symbol: "person.crop.circle.badge.xmark", title: "No account, analytics or telemetry", detail: "Oria only goes online to download and update models, and to reach a cloud model if you set one up.")
            }

            OriaSection("History", footer: settings.settings.audioRetention != .never
                ? "Recordings are saved unencrypted in Oria’s data folder and deleted automatically after the period you choose. Anyone with access to your user account can play them."
                : "History is stored only on this Mac. Audio is never kept unless you choose to.")
            {
                OriaToggleRow("Keep a history of dictations", isOn: $settings.settings.historyEnabled)
                OriaToggleRow("Keep the unedited transcription too", isOn: $settings.settings.storeRawTranscript)
                    .disabled(!settings.settings.historyEnabled)
                OriaRow("Keep audio recordings") {
                    OriaMenuPicker(selection: $settings.settings.audioRetention, options: AudioRetention.allCases.map { ($0, $0.displayName) })
                }
                .disabled(!settings.settings.historyEnabled)
                .opacity(settings.settings.historyEnabled ? 1 : 0.45)
                OriaRow("Saved dictations", detail: historyCount.map { $0 == 1 ? "1 dictation" : "\($0) dictations" } ?? "—") {
                    HStack(spacing: 8) {
                        Button("Open History…") { model.windows.showHistory() }
                            .buttonStyle(OriaButtonStyle(compact: true))
                        Button("Clear…") { confirmClearHistory = true }
                            .buttonStyle(OriaButtonStyle(kind: .destructive, compact: true))
                            .disabled(historyCount == 0)
                    }
                }
            }

            OriaSection("Context", footer: "App context: the name of the app you’re dictating into and a few characters around the cursor, for modes, spacing and capitalization. Suggestions briefly re-read only text Oria typed. Nothing is stored or sent.") {
                OriaToggleRow("Use app context", isOn: $settings.settings.applicationContextEnabled)
                OriaToggleRow("Suggest dictionary words from my corrections", isOn: $settings.settings.vocabularyLearningEnabled)
            }

            OriaSection("Data") {
                OriaRow("Data folder", detail: "History, dictionary, snippets and settings.") {
                    Button("Show in Finder") {
                        _ = try? model.paths.ensureDirectory(model.paths.root)
                        NSWorkspace.shared.activateFileViewerSelecting([model.paths.root])
                    }
                    .buttonStyle(OriaButtonStyle(compact: true))
                }
                OriaRow("Everything Oria stored", detail: "Remove all data and reset Oria.") {
                    Button("Clear All Data…") { confirmClearAll = true }
                        .buttonStyle(OriaButtonStyle(kind: .destructive, compact: true))
                }
            }
        }
        .task(id: model.history.revision) { historyCount = try? await model.history.store?.count() }
        .confirmationDialog("Clear all dictation history?", isPresented: $confirmClearHistory) {
            Button("Clear History", role: .destructive) { Task { await model.history.deleteAll() } }
        } message: {
            Text("This permanently deletes every saved dictation and recording from this Mac.")
        }
        .sheet(isPresented: $confirmClearAll) {
            ClearAllDataSheet(includeModels: $includeModels) {
                Task { await model.clearAllData(includingModels: includeModels) }
            }
        }
    }
}

private struct PrivacyPromise: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        OriaRow(title, detail: detail, symbol: symbol)
            .accessibilityElement(children: .combine)
    }
}

private struct ClearAllDataSheet: View {
    @Binding var includeModels: Bool
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                IconTile(symbol: "trash", size: 36)
                Text("Clear all Oria data?").font(.oria(15, .semibold))
            }
            Text("This deletes your dictation history, recordings, dictionary, snippets and cloud API keys, and resets settings. It can’t be undone.")
                .font(.oria(13))
                .foregroundStyle(OriaTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Also delete downloaded models", isOn: $includeModels)
                .toggleStyle(OriaCheckboxStyle())
                .font(.oria(13))
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(.oriaSecondary)
                    .keyboardShortcut(.cancelAction)
                Button("Clear All Data", role: .destructive) {
                    confirm()
                    dismiss()
                }
                .buttonStyle(.oriaPrimary)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 420)
        .background(OriaBackground())
        .oriaThemed()
    }
}
