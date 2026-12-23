import SwiftUI
import OriaCore

struct AdvancedSettingsView: View {
    @Bindable var settings: SettingsStore
    let model: AppModel
    @State private var diagnostics = ""
    @State private var copied = false
    @State private var confirmReset = false

    init(model: AppModel) {
        self.model = model
        self.settings = model.settings
    }

    var body: some View {
        SettingsTab.advanced.page {
            OriaSection(footer: "Automatic types directly into native text fields and pastes elsewhere, restoring your clipboard afterwards. “Always paste” can help with apps that don’t accept typed text.") {
                OriaToggleRow("Show technical model names", isOn: $settings.settings.showTechnicalModelNames)
                OriaRow("Text insertion") {
                    OriaMenuPicker(selection: $settings.settings.insertionMethod, options: InsertionMethod.allCases.map { ($0, $0.displayName) })
                }
            }

            OriaSection("Diagnostics", footer: "Contains no dictated text.") {
                ScrollView {
                    Text(diagnostics.isEmpty ? "Collecting…" : DiagnosticsReport.onScreen(diagnostics))
                        .font(.oria(11))
                        .foregroundStyle(OriaTheme.secondaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(height: 200)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(OriaTheme.field))
                .padding(12)
                HStack(spacing: 8) {
                    Spacer()
                    Button("Refresh") { Task { await refresh() } }
                        .buttonStyle(OriaButtonStyle(compact: true))
                    Button(copied ? "Copied" : "Copy Diagnostics") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(diagnostics, forType: .string)
                        copied = true
                    }
                    .buttonStyle(OriaButtonStyle(kind: .primary, compact: true))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }

            OriaSection {
                OriaRow("Reset settings", detail: "Your history, dictionary and downloaded models are kept.") {
                    HStack(spacing: 8) {
                        #if DEBUG
                            Button("Debug Panel") { model.windows.showDebug() }
                                .buttonStyle(OriaButtonStyle(compact: true))
                        #endif
                        Button("Reset All Settings…") { confirmReset = true }
                            .buttonStyle(OriaButtonStyle(kind: .destructive, compact: true))
                    }
                }
            }
        }
        .task { await refresh() }
        .confirmationDialog("Reset all settings to their defaults?", isPresented: $confirmReset) {
            Button("Reset Settings", role: .destructive) { settings.resetToDefaults() }
        } message: {
            Text("Your history, dictionary and downloaded models are kept.")
        }
    }

    private func refresh() async {
        copied = false
        diagnostics = await DiagnosticsReport.make(model: model)
    }
}
