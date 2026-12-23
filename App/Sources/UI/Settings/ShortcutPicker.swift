import AppKit
import SwiftUI
import OriaCore

/// Choose a modifier key or record a custom key combination.
struct ShortcutPicker: View {
    @Binding var shortcut: HotkeyShortcut
    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var message: String?

    private static let presets: [HotkeyShortcut] =
        ModifierKey.allCases.map { .modifierKey($0) } + [.optionSpace, .keyCombo(keyCode: 49, modifiers: .control, keyName: "Space")]

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 8) {
                OriaMenuPicker(selection: presetBinding, options: options)
                Button(isRecording ? "Press keys…" : "Record…") {
                    isRecording ? stopRecording() : startRecording()
                }
                .buttonStyle(OriaButtonStyle(kind: isRecording ? .primary : .secondary, compact: true))
                .help("Record a custom key combination, such as ⌃⌥D")
            }
            if let message {
                Text(message).font(.oria(11)).foregroundStyle(OriaTheme.text)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 280, alignment: .trailing)
            } else if shortcut == .modifierKey(.function) {
                Text("Set System Settings › Keyboard › “Press 🌐 key to” to “Do Nothing” so macOS doesn’t also react to fn.")
                    .font(.oria(11))
                    .foregroundStyle(OriaTheme.secondaryText)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 280, alignment: .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear(perform: stopRecording)
    }

    private var options: [(value: HotkeyShortcut?, title: String)] {
        var result: [(value: HotkeyShortcut?, title: String)] = Self.presets.map { (Optional($0), label(for: $0)) }
        if !Self.presets.contains(shortcut) { result.append((Optional(shortcut), shortcut.displayName)) }
        return result
    }

    private var presetBinding: Binding<HotkeyShortcut?> {
        Binding(get: { shortcut }, set: { if let new = $0 { shortcut = new; message = nil } })
    }

    private func label(for preset: HotkeyShortcut) -> String {
        switch preset {
        case .modifierKey(let key): key.displayName + (preset == .default ? " (recommended)" : "")
        case .keyCombo: preset.displayName
        }
    }

    private func startRecording() {
        isRecording = true
        message = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = Self.modifiers(from: event.modifierFlags)
            let keyName = Self.keyName(for: event)
            if event.keyCode == 53, modifiers.isEmpty {  // Escape cancels recording
                stopRecording()
                return nil
            }
            let candidate = HotkeyShortcut.keyCombo(keyCode: event.keyCode, modifiers: modifiers, keyName: keyName)
            if candidate.isValid {
                shortcut = candidate
                message = nil
            } else {
                message = "Include ⌘, ⌥, ⌃ or ⇧ so the shortcut doesn’t interfere with typing."
            }
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
    }

    static func modifiers(from flags: NSEvent.ModifierFlags) -> ShortcutModifiers {
        var result: ShortcutModifiers = []
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.shift) { result.insert(.shift) }
        return result
    }

    static func keyName(for event: NSEvent) -> String {
        switch event.keyCode {
        case 49: return "Space"
        case 36: return "Return"
        case 48: return "Tab"
        case 51: return "Delete"
        case 122: return "F1"
        case 120: return "F2"
        case 99: return "F3"
        case 118: return "F4"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 100: return "F8"
        case 101: return "F9"
        case 109: return "F10"
        case 103: return "F11"
        case 111: return "F12"
        default:
            return (event.charactersIgnoringModifiers ?? "?").uppercased()
        }
    }
}
