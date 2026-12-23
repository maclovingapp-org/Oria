import SwiftUI
import OriaCore
import OriaEngines

struct DictationSettingsView: View {
    @Bindable var settings: SettingsStore
    let model: AppModel
    @State private var devices: [AudioInputDevice] = []
    @State private var defaultDevice: AudioInputDevice?

    init(model: AppModel) {
        self.model = model
        self.settings = model.settings
    }

    var body: some View {
        SettingsTab.dictation.page {
            OriaSection("Input") {
                OriaRow("Microphone", symbol: "mic.fill") {
                    OriaMenuPicker(selection: $settings.settings.microphoneUID, options: microphoneOptions)
                }
                OriaRow("Speech model", detail: modelName, symbol: "waveform") {
                    Button("Change…") { model.windows.showSettings(tab: .models) }
                        .buttonStyle(OriaButtonStyle(compact: true))
                }
                switch SpeechModelCatalog.descriptor(for: settings.settings.speechModel).languages {
                case .multilingual, .cloud:
                    OriaRow("Language", symbol: "globe") {
                        OriaMenuPicker(
                            selection: $settings.settings.dictationLanguage,
                            options: [(String?.none, "Detect automatically")] + DictationLanguages.common.map { (Optional($0.code), $0.name) })
                    }
                case .cohere14:
                    // Cohere can't detect the language, so "automatic" means the Mac's language.
                    OriaRow("Language", detail: "Oria Global needs to know which language you speak.", symbol: "globe") {
                        OriaMenuPicker(
                            selection: $settings.settings.dictationLanguage,
                            options: [(String?.none, "Mac’s language (\(macLanguageName))")] + DictationLanguages.cohere.map { (Optional($0.code), $0.name) })
                    }
                case .englishOnly, .european25:
                    OriaRow("Language", detail: languageDescription, symbol: "globe")
                }
            }

            OriaSection("Text", footer: "Commands: “new line”, “new paragraph”, “bullet point”, “comma”, “question mark”, “scratch that”. Press Return is handy in chat apps.") {
                OriaToggleRow("Add a space after dictated text", isOn: $settings.settings.insertTrailingSpace)
                OriaToggleRow("Match capitalization to surrounding text", isOn: $settings.settings.smartCapitalization)
                OriaToggleRow("Spoken formatting commands", isOn: $settings.settings.spokenCommands)
                OriaToggleRow("Press Return after inserting", isOn: $settings.settings.autoSubmit)
            }

            OriaSection("While dictating", footer: settings.settings.activationMode == .toggle
                ? "Auto-stop waits until you’ve started speaking, so a pause before you begin never ends a dictation. The preview appears in the floating indicator only."
                : "Auto-stop is available in Toggle Recording mode. The preview appears in the floating indicator only.")
            {
                OriaRow("Voice detection sensitivity") {
                    OriaSegmented(selection: $settings.settings.vadSensitivity, options: VADSensitivity.allCases.map { ($0, $0.displayName) })
                }
                OriaRow("Stop automatically after silence") {
                    OriaMenuPicker(selection: $settings.settings.autoStopDelay, options: AutoStopDelay.allCases.map { ($0, $0.displayName) })
                }
                .disabled(settings.settings.activationMode != .toggle)
                .opacity(settings.settings.activationMode != .toggle ? 0.55 : 1)
                OriaToggleRow("Show live transcription preview", isOn: $settings.settings.livePreview)
            }
        }
        .onAppear {
            devices = AudioDevices.inputDevices()
            defaultDevice = AudioDevices.defaultInputDevice()
        }
    }

    private var microphoneOptions: [(value: String?, title: String)] {
        var options: [(value: String?, title: String)] = [(nil, "System Default" + (defaultDeviceName.map { " — \($0)" } ?? ""))]
        options += devices.map { (Optional($0.uid), $0.name) }
        if let selected = settings.settings.microphoneUID, !devices.contains(where: { $0.uid == selected }) {
            options.append((Optional(selected), "Unavailable microphone"))
        }
        return options
    }

    private var defaultDeviceName: String? { defaultDevice?.name }

    private var modelName: String {
        let descriptor = SpeechModelCatalog.descriptor(for: settings.settings.speechModel)
        return settings.settings.showTechnicalModelNames ? descriptor.technicalName : descriptor.friendlyName
    }

    private var languageDescription: String {
        switch SpeechModelCatalog.descriptor(for: settings.settings.speechModel).languages {
        case .englishOnly: "English"
        case .european25: "Detected automatically · English + 24 European languages"
        case .multilingual, .cloud: "Detected automatically"
        case .cohere14: "Chosen in Settings"
        }
    }

    private var macLanguageName: String {
        let code = DictationLanguages.cohereLanguage(chosen: nil)
        return Locale.current.localizedString(forLanguageCode: code) ?? code
    }
}
