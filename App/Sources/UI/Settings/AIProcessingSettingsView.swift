import SwiftUI
import OriaCore
import OriaEngines

struct AIProcessingSettingsView: View {
    @Bindable var settings: SettingsStore
    let model: AppModel

    init(model: AppModel) {
        self.model = model
        self.settings = model.settings
    }

    var body: some View {
        SettingsTab.ai.page {
            OriaSection("Writing Mode", footer: "Apps can use their own mode — Mail writes professionally, Slack like a message. Set this in Applications.") {
                ModePicker(selection: $settings.settings.defaultMode)
                    .padding(14)
            }

            OriaSection("AI Cleanup", footer: "Removes false starts and resolves self-corrections (“Thursday… actually Friday”), entirely on your Mac. Without AI, Oria still removes “um” and “uh”, fixes spacing and applies simple corrections.") {
                OriaToggleRow("Clean up dictation with on-device AI", symbol: "sparkles", isOn: $settings.settings.aiCleanupEnabled)
                if settings.settings.aiCleanupEnabled {
                    OriaRow("Engine") {
                        OriaMenuPicker(selection: $settings.settings.cleanupEngine, options: CleanupEngine.allCases.map { ($0, $0.displayName) })
                    }
                    engineStatus
                }
            }

            OriaSection("Voice Editing", footer: "Select text, hold ⇧ with \(settings.settings.shortcut.displayName) and say what to change — “make this shorter”, “fix the grammar”, “turn this into bullet points”.") {
                OriaToggleRow("Edit selected text by voice", symbol: "pencil.line", isOn: $settings.settings.selectionEditingEnabled)
            }
        }
    }

    @ViewBuilder
    private var engineStatus: some View {
        // A system query: read once per render.
        let appleAvailability = AppleFoundationModelProvider.availability
        let requested = settings.settings.cleanupEngine
        let engine = requested.resolved(
            writerDownloaded: model.models.isWriterDownloaded, appleIntelligenceAvailable: appleAvailability == .available)
        let degraded = engine == .rulesOnly && requested != .rulesOnly
        OriaRow("Using") {
            HStack(spacing: 6) {
                Image(systemName: degraded ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(OriaTheme.text)
                Text(engine.displayName).foregroundStyle(OriaTheme.secondaryText)
            }
            .font(.oria(12.5))
        }
        if !model.models.isWriterDownloaded, requested == .automatic || requested == .oriaWriter {
            OriaRow("Oria Writer", detail: "About twice as fast as Apple Intelligence, and works on any Apple silicon Mac.") {
                Button("Get Oria Writer…") { model.windows.showSettings(tab: .models) }
                    .buttonStyle(OriaButtonStyle(kind: .primary, compact: true))
            }
        }
        if requested == .appleIntelligence, appleAvailability != .available {
            FootnoteText("Apple Intelligence: \(appleAvailability.explanation)")
                .oriaRowPadding()
        }
    }
}

/// Five selectable tiles, one per writing mode, with the selected mode explained below.
struct ModePicker: View {
    @Binding var selection: DictationMode

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(DictationMode.allCases) { mode in
                    ModeTile(mode: mode, isSelected: selection == mode) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selection = mode }
                    }
                }
            }
            Text(selection.summary)
                .font(.oria(12))
                .foregroundStyle(OriaTheme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .center)
                .animation(.easeOut(duration: 0.15), value: selection)
        }
    }
}

private struct ModeTile: View {
    let mode: DictationMode
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: mode.symbolName)
                    .font(.system(size: 17, weight: .medium))
                    .frame(height: 22)
                Text(mode.displayName)
                    .font(.oria(11.5, isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.black : Color.white.opacity(0.85))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(shape.fill(isSelected ? Color.white : Color.white.opacity(isHovered ? 0.06 : 0)))
            .overlay(shape.strokeBorder(Color.white.opacity(isSelected ? 1 : 0.2), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(mode.displayName)
        .accessibilityHint(mode.summary)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}
