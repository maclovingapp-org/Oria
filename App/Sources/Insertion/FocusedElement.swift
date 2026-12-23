import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Read-only helpers for the focused UI element of the frontmost app, via Accessibility.
///
/// Oria reads only what it needs: whether the field is secure, the selection, and a few
/// characters on each side of the cursor for spacing and capitalization.
struct FocusedElement {
    let element: AXUIElement

    /// Applications that don't answer quickly must not stall dictation.
    static let messagingTimeout: Float = 0.3

    static func current() -> FocusedElement? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, messagingTimeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        let element = value as! AXUIElement  // CFTypeID checked above
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        return FocusedElement(element: element)
    }

    /// True when any app has Secure Event Input enabled. This is system-wide (Terminal's
    /// Secure Keyboard Entry or a password manager can hold it), so it's only a hint.
    static var isSecureInputActive: Bool {
        IsSecureEventInputEnabled()
    }

    /// Whether dictating into the current focus could type into a password field: the focused
    /// element is a secure text field, or Secure Input is on and the focus can't be inspected.
    static func isFocusSecure() -> Bool {
        if let focused = current() {
            return focused.isSecureTextField
        }
        return isSecureInputActive
    }

    var role: String? { string(kAXRoleAttribute) }
    var subrole: String? { string(kAXSubroleAttribute) }

    var isSecureTextField: Bool {
        subrole == (kAXSecureTextFieldSubrole as String) || role == "AXSecureTextField"
    }

    var selectedRange: CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }  // type checked above
        return range
    }

    /// The selected text, when the app exposes it through Accessibility.
    var selectedText: String? {
        string(kAXSelectedTextAttribute)
    }

    var characterCount: Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &value) == .success,
            let number = value as? NSNumber
        else { return nil }
        return number.intValue
    }

    var isSelectedTextSettable: Bool {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success else {
            return false
        }
        return settable.boolValue
    }

    /// Replaces the selection (or inserts at the caret).
    func setSelectedText(_ text: String) -> AXError {
        AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFTypeRef)
    }

    /// Up to `count` UTF-16 characters before and after the current selection.
    func surroundingText(count: Int = 3) -> (before: String?, after: String?) {
        guard let range = selectedRange else { return (nil, nil) }
        let beforeStart = max(0, range.location - count)
        let before = string(in: CFRange(location: beforeStart, length: range.location - beforeStart))
        let afterStart = range.location + range.length
        var after: String?
        if let total = characterCount {
            let length = min(count, max(0, total - afterStart))
            after = length > 0 ? string(in: CFRange(location: afterStart, length: length)) : ""
        } else {
            after = string(in: CFRange(location: afterStart, length: count))
        }
        return (before, after)
    }

    /// Text in `range` of this element (UTF-16 offsets), when the app exposes it.
    func string(in range: CFRange) -> String? {
        if range.length == 0 { return "" }
        var cfRange = range
        guard let rangeValue = AXValueCreate(.cfRange, &cfRange) else { return nil }
        var value: CFTypeRef?
        guard
            AXUIElementCopyParameterizedAttributeValue(
                element, kAXStringForRangeParameterizedAttribute as CFString, rangeValue, &value) == .success
        else { return nil }
        return value as? String
    }

    private func string(_ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}
