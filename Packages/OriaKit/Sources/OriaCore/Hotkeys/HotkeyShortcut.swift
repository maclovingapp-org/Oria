import Foundation

/// A single modifier key that can act as a push-to-talk key on its own.
public enum ModifierKey: String, Codable, CaseIterable, Sendable, Identifiable {
    case rightOption
    case rightCommand
    case rightControl
    case rightShift
    case function
    case leftOption
    case leftControl

    public var id: String { rawValue }

    /// macOS virtual key code reported in `flagsChanged` events.
    public var keyCode: UInt16 {
        switch self {
        case .rightOption: 61
        case .rightCommand: 54
        case .rightControl: 62
        case .rightShift: 60
        case .function: 63
        case .leftOption: 58
        case .leftControl: 59
        }
    }

    /// Device-dependent flag bit (NX_DEVICE*KEYMASK) identifying the physical key.
    public var deviceFlagMask: UInt64 {
        switch self {
        case .rightOption: 0x0000_0040
        case .rightCommand: 0x0000_0010
        case .rightControl: 0x0000_2000
        case .rightShift: 0x0000_0004
        case .function: 0x0080_0000  // NX_SECONDARYFNMASK (device independent)
        case .leftOption: 0x0000_0020
        case .leftControl: 0x0000_0001
        }
    }

    public var displayName: String {
        switch self {
        case .rightOption: "Right ⌥ Option"
        case .rightCommand: "Right ⌘ Command"
        case .rightControl: "Right ⌃ Control"
        case .rightShift: "Right ⇧ Shift"
        case .function: "fn (Globe)"
        case .leftOption: "Left ⌥ Option"
        case .leftControl: "Left ⌃ Control"
        }
    }

    public var shortSymbol: String {
        switch self {
        case .rightOption: "Right ⌥"
        case .rightCommand: "Right ⌘"
        case .rightControl: "Right ⌃"
        case .rightShift: "Right ⇧"
        case .function: "fn"
        case .leftOption: "Left ⌥"
        case .leftControl: "Left ⌃"
        }
    }
}

/// Modifier flags for key-combination shortcuts, stored independently of AppKit.
public struct ShortcutModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let command = ShortcutModifiers(rawValue: 1 << 0)
    public static let option = ShortcutModifiers(rawValue: 1 << 1)
    public static let control = ShortcutModifiers(rawValue: 1 << 2)
    public static let shift = ShortcutModifiers(rawValue: 1 << 3)

    public var symbols: String {
        var result = ""
        if contains(.control) { result += "⌃" }
        if contains(.option) { result += "⌥" }
        if contains(.shift) { result += "⇧" }
        if contains(.command) { result += "⌘" }
        return result
    }
}

/// The global dictation shortcut.
public enum HotkeyShortcut: Codable, Hashable, Sendable {
    /// Hold a single modifier key (e.g. Right Option). Cancelled if another key is pressed meanwhile.
    case modifierKey(ModifierKey)
    /// A regular key with modifiers, e.g. ⌥ Space.
    case keyCombo(keyCode: UInt16, modifiers: ShortcutModifiers, keyName: String)

    /// Right Option: rarely used on its own, no system conflict, and works under Secure Input.
    /// fn is supported but macOS may also trigger its own Globe-key action unless the user
    /// sets "Press 🌐 key to" to "Do Nothing".
    public static let `default` = HotkeyShortcut.modifierKey(.rightOption)

    public static let optionSpace = HotkeyShortcut.keyCombo(keyCode: 49, modifiers: .option, keyName: "Space")

    public var displayName: String {
        switch self {
        case .modifierKey(let key): key.shortSymbol
        case .keyCombo(_, let modifiers, let keyName): modifiers.symbols + " " + keyName
        }
    }

    public var isModifierOnly: Bool {
        if case .modifierKey = self { return true }
        return false
    }

    /// Combos without any modifier would swallow ordinary typing.
    public var isValid: Bool {
        switch self {
        case .modifierKey: true
        case .keyCombo(let keyCode, let modifiers, _):
            !modifiers.isEmpty || Self.functionKeyCodes.contains(keyCode)
        }
    }

    /// F1–F20 may be used without modifiers.
    static let functionKeyCodes: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
    ]
}

public enum ActivationMode: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Hold to record, release to insert.
    case pushToTalk
    /// Press to start, press again to stop.
    case toggle

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pushToTalk: "Push to Talk"
        case .toggle: "Toggle Recording"
        }
    }
}
