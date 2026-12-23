import SwiftUI
import MaclovingKit
import OriaCore

struct GeneralSettingsView: View {
    @Bindable var settings: SettingsStore
    let model: AppModel
    @State private var launchAtLogin = LaunchAtLogin()

    init(model: AppModel) {
        self.model = model
        self.settings = model.settings
    }

    var body: some View {
        SettingsTab.general.page {
            OriaSection("Shortcut", footer: activationHint) {
                OriaRow("Dictation shortcut", detail: "Hold it anywhere to dictate.") {
                    ShortcutPicker(shortcut: $settings.settings.shortcut)
                }
                OriaRow("Activation") {
                    OriaSegmented(selection: $settings.settings.activationMode, options: ActivationMode.allCases.map { ($0, $0.displayName) })
                }
                OriaToggleRow("Switch modes with ⌃⌥1 – ⌃⌥5", isOn: $settings.settings.modeShortcutsEnabled)
            }

            OriaSection("Appearance", footer: "Oria always keeps its Dock or menu bar icon so you can reach Settings.") {
                OriaToggleRow("Show in Dock", isOn: $settings.settings.showDockIcon)
                    .disabled(!settings.settings.showMenuBarIcon)
                OriaToggleRow("Show in menu bar", isOn: $settings.settings.showMenuBarIcon)
                    .disabled(!settings.settings.showDockIcon)
                OriaToggleRow("Show floating indicator while dictating", isOn: $settings.settings.showFloatingIndicator)
            }

            OriaSection("Sounds") {
                OriaToggleRow("Play a sound when recording starts", isOn: $settings.settings.playStartSound)
                OriaToggleRow("Play a sound when recording stops", isOn: $settings.settings.playStopSound)
            }

            OriaSection("Startup") {
                OriaToggleRow("Open Oria at login", isOn: Binding(get: { launchAtLogin.isEnabled }, set: { launchAtLogin.set($0) }))
                if launchAtLogin.requiresApproval {
                    OriaRow("Approval needed", detail: "Approve Oria in Login Items to finish enabling this.") {
                        Button("Open Login Items") { launchAtLogin.openLoginItemsSettings() }
                            .buttonStyle(OriaButtonStyle(compact: true))
                    }
                }
                if let error = launchAtLogin.lastError {
                    Text(error).font(.oria(11)).foregroundStyle(OriaTheme.text).oriaRowPadding()
                }
            }

            UpdatesSection(controller: model.updates)
        }
        .onAppear { launchAtLogin.refresh() }
    }

    private var activationHint: String {
        let key = settings.settings.shortcut.displayName
        switch settings.settings.activationMode {
        case .pushToTalk:
            return "Hold \(key) while you speak, release to insert. Add ⇧ to edit selected text. Press Esc to cancel."
        case .toggle:
            return "Press \(key) to start and again to insert. Add ⇧ to edit selected text. Press Esc to cancel."
        }
    }
}

/// Updates and feedback through Macloving. `MaclovingUpdates` is an ObservableObject, so the beta toggle
/// observes it directly.
private struct UpdatesSection: View {
    let controller: UpdateController
    @ObservedObject private var updates: MaclovingUpdates

    init(controller: UpdateController) {
        self.controller = controller
        updates = controller.updates
    }

    var body: some View {
        OriaSection("Updates", footer: "Beta versions get new features first and may be less polished.") {
            OriaToggleRow("Check for updates automatically", isOn: Binding(
                get: { controller.automaticallyChecksForUpdates },
                set: { controller.automaticallyChecksForUpdates = $0 }))
            OriaToggleRow("Get beta updates", isOn: $updates.betaUpdates)
            OriaRow("Software update") {
                Button("Check Now") { controller.checkForUpdates() }
                    .buttonStyle(OriaButtonStyle(compact: true))
                    .disabled(!controller.canCheckForUpdates)
            }
            OriaRow("Feedback") {
                Button("Report a Problem…") { controller.reportProblem() }
                    .buttonStyle(OriaButtonStyle(compact: true))
            }
        }
    }
}
