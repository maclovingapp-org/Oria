import Carbon.HIToolbox
import Foundation

/// Maps characters to virtual key codes for the current keyboard layout, so synthesized
/// ⌘V works on Dvorak, AZERTY, etc.
enum KeyboardLayout {
    static func keyCode(for character: Character) -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let layoutData = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        let target = String(character).lowercased()

        return layoutData.withUnsafeBytes { raw -> CGKeyCode? in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            for keyCode in 0..<128 {
                var deadKeyState: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState, characters.count, &length, &characters)
                if status == noErr, length > 0, String(utf16CodeUnits: characters, count: length) == target {
                    return CGKeyCode(keyCode)
                }
            }
            return nil
        }
    }

    /// ⌘V on the user's layout, falling back to the ANSI position.
    static var pasteKeyCode: CGKeyCode {
        keyCode(for: "v") ?? CGKeyCode(kVK_ANSI_V)
    }
}
