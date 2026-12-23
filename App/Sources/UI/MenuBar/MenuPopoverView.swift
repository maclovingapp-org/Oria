import SwiftUI
import OriaCore
import OriaEngines

/// The menu bar popover: status, mode switcher, current setup, last dictation, actions.
struct MenuPopoverView: View {
    let model: AppModel

    private static let inset: CGFloat = 14
    /// The mode under the pointer, previewed in the Mode heading.
    @State private var hoveredMode: DictationMode?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if let setupIssue = model.setupIssue {
                SetupBanner(issue: setupIssue) { model.windows.showOnboarding() }
            }

            modeSwitcher

            details

            if let last = model.dictation.lastDictation {
                LastDictationCard(dictation: last) { model.reinsertFromMenu(last.text) }
            }

            Rectangle().fill(OriaTheme.separator).frame(height: 1).padding(.horizontal, -Self.inset)

            footer
        }
        .padding(Self.inset)
        .frame(width: 312)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.black.padding(-40))
        .oriaThemed()
    }

    // MARK: - Sections

    private var header: some View {
        HStack(spacing: 9) {
            BrandOrb(size: 26, level: model.dictation.phase.isRecording ? 1 : 0)
            Text("Oria")
                .font(.oria(15, .semibold))
            Spacer()
            HStack(spacing: 5) {
                Circle()
                    .fill(statusIsActive ? Color.white : Color.clear)
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.2))
                    .frame(width: 7, height: 7)
                Text(model.statusText)
                    .font(.oria(11.5, .medium))
                    .foregroundStyle(OriaTheme.secondaryText)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 1))
            .accessibilityElement(children: .combine)
        }
    }

    /// Filled while listening or ready; hollow when something needs attention.
    private var statusIsActive: Bool {
        switch model.dictation.phase {
        case .listening, .preparing: true
        case .failed(let failure) where !failure.isInformational: false
        default: model.setupIssue == nil
        }
    }

    /// Icon tiles in one row, with the selected (or hovered) mode named in the heading, so no
    /// label is ever squeezed to fit a tile.
    private var modeSwitcher: some View {
        let selected = model.settings.settings.defaultMode
        let shown = hoveredMode ?? selected
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("MODE")
                    .font(.oria(10, .semibold))
                    .kerning(1.0)
                    .foregroundStyle(OriaTheme.tertiaryText)
                Spacer()
                Text(shown.displayName)
                    .font(.oria(12.5, .semibold))
                    .foregroundStyle(shown == selected ? OriaTheme.text : OriaTheme.secondaryText)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.12), value: shown)
            }
            HStack(spacing: 6) {
                ForEach(Array(DictationMode.allCases.enumerated()), id: \.element) { index, mode in
                    CompactModeTile(
                        mode: mode,
                        isSelected: selected == mode,
                        shortcut: model.settings.settings.modeShortcutsEnabled ? "⌃⌥\(index + 1)" : nil,
                        hover: { hovering in
                            if hovering { hoveredMode = mode } else if hoveredMode == mode { hoveredMode = nil }
                        }
                    ) {
                        model.dictation.setMode(mode)
                    }
                }
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 7) {
            DetailRow(symbol: "mic", label: "Microphone", value: model.microphoneName)
            DetailRow(symbol: "keyboard", label: "Shortcut", value: model.shortcutDescription)
            DetailRow(symbol: "waveform", label: "Speech", value: SpeechModelCatalog.descriptor(for: model.settings.settings.speechModel).friendlyName)
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            FooterButton(title: "History", symbol: "clock.arrow.circlepath", shortcut: "y") { model.windows.showHistory() }
            FooterButton(title: "Settings", symbol: "gearshape", shortcut: ",") { model.windows.showSettings() }
            #if DEBUG
                FooterButton(title: "Debug", symbol: "ladybug", shortcut: nil, iconOnly: true) { model.windows.showDebug() }
            #endif
            Spacer()
            FooterButton(title: "Quit", symbol: "power", shortcut: "q") { NSApp.terminate(nil) }
        }
    }
}

// MARK: - Components

private struct CompactModeTile: View {
    let mode: DictationMode
    let isSelected: Bool
    let shortcut: String?
    let hover: (Bool) -> Void
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            Image(systemName: mode.symbolName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isSelected ? Color.black : Color.white.opacity(isHovered ? 1 : 0.8))
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(shape.fill(isSelected ? Color.white : Color.white.opacity(isHovered ? 0.07 : 0)))
                .overlay(shape.strokeBorder(Color.white.opacity(isSelected ? 1 : (isHovered ? 0.32 : 0.18)), lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
            hover(hovering)
        }
        .help(["\(mode.displayName) — \(mode.summary)", shortcut].compactMap { $0 }.joined(separator: "  "))
        .accessibilityLabel(mode.displayName)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

private struct DetailRow: View {
    let symbol: String
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(OriaTheme.secondaryText)
                .frame(width: 16)
            Text(label)
                .font(.oria(12))
                .foregroundStyle(OriaTheme.secondaryText)
            Spacer(minLength: 8)
            Text(value)
                .font(.oria(12, .medium))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct FooterButton: View {
    let title: String
    let symbol: String
    let shortcut: Character?
    var iconOnly = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                if !iconOnly {
                    Text(title).font(.oria(12)).lineLimit(1).fixedSize()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(isHovered ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .modifier(OptionalShortcut(key: shortcut))
        .accessibilityLabel(title)
        .help(shortcut.map { "\(title) (⌘\(String($0).uppercased()))" } ?? title)
    }
}

private struct OptionalShortcut: ViewModifier {
    let key: Character?

    func body(content: Content) -> some View {
        if let key {
            content.keyboardShortcut(KeyEquivalent(key), modifiers: .command)
        } else {
            content
        }
    }
}

private struct SetupBanner: View {
    let issue: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 16))
            Text(issue)
                .font(.oria(12))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Fix", action: action)
                .buttonStyle(OriaButtonStyle(kind: .primary, compact: true))
        }
        .padding(10)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.6), lineWidth: 1))
    }
}

private struct LastDictationCard: View {
    let dictation: DictationController.CompletedDictation
    let reinsert: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("LAST DICTATION")
                    .font(.oria(10, .semibold))
                    .kerning(1.0)
                    .foregroundStyle(OriaTheme.tertiaryText)
                Spacer()
                Text(LatencyReport.milliseconds(dictation.latency.totalLatency))
                    .font(.oria(10.5).monospacedDigit())
                    .foregroundStyle(OriaTheme.tertiaryText)
                    .help(dictation.latency.summary)
            }
            Text(dictation.text)
                .font(.oria(12))
                .lineLimit(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(dictation.text, forType: .string)
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                Button(action: reinsert) {
                    Label("Insert Again", systemImage: "text.insert")
                }
            }
            .buttonStyle(OriaButtonStyle(compact: true))
            .labelStyle(.titleAndIcon)
        }
        .padding(10)
        .oriaCard(radius: 10)
    }
}
