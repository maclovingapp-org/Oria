import AppKit
import CoreGraphics
import OriaCore

/// Watches the global keyboard for Oria's shortcut using a Quartz event tap.
///
/// The tap is an *active* tap so Oria can consume its own key combination (and Escape while
/// dictating) instead of letting them type into the focused app. It requires Accessibility
/// permission; `start()` returns false until that is granted.
///
/// Modifier-only shortcuts are observed through `flagsChanged` and never consumed, so the
/// modifier keeps working normally for typing (except fn, whose system action is suppressed).
@MainActor
final class HotkeyMonitor {
    enum Event {
        /// `editing`: ⇧ was held too — edit the selected text with a spoken instruction.
        case shortcutDown(editing: Bool)
        case shortcutUp
        case otherKeyDown
        case escape
        /// ⌃⌥ + 1…5: switch to the mode at this index.
        case switchMode(Int)
    }

    /// Key codes for 1–5 on the number row (layout-independent positions).
    static let modeKeyCodes: [UInt16] = [18, 19, 20, 21, 23]
    var modeShortcutsEnabled = true

    var shortcut: HotkeyShortcut {
        didSet { if shortcut != oldValue { shortcutHeld = false } }
    }
    /// When true, Escape is consumed and reported (only while a dictation is active).
    var capturesEscape = false
    var onEvent: ((Event) -> Void)?

    private(set) var isRunning = false

    /// False if macOS has disabled the tap (e.g. after a timeout) and it hasn't been re-enabled.
    var isTapEnabled: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var shortcutHeld = false
    private var consumedKeys = ConsumedKeys()
    private let logger = OriaLog.logger(.hotkey)

    static let escapeKeyCode: UInt16 = 53

    init(shortcut: HotkeyShortcut) {
        self.shortcut = shortcut
    }

    /// Installs the event tap. Safe to call repeatedly.
    @discardableResult
    func start() -> Bool {
        guard !isRunning else { return true }
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: hotkeyTapCallback,
                userInfo: context)
        else {
            logger.error("Event tap unavailable (Accessibility permission missing?)")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        isRunning = true
        logger.info("Hotkey monitor started")
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        isRunning = false
        shortcutHeld = false
        consumedKeys.reset()
    }

    /// The parts of a keyboard event the monitor needs, copied out of the (non-Sendable) CGEvent.
    fileprivate struct KeyEvent: Sendable {
        let type: CGEventType
        let keyCode: UInt16
        let flags: CGEventFlags
        let isRepeat: Bool

        init(type: CGEventType, event: CGEvent) {
            self.type = type
            keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            flags = event.flags
            isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        }
    }

    /// Returns true when the event should be swallowed.
    fileprivate func handle(_ event: KeyEvent) -> Bool {
        switch event.type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // The system disables slow taps; turn it back on, then catch up on a release that
            // happened while it was off so push-to-talk can't get stuck recording.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            consumedKeys.reset()
            if shortcutHeld, !isShortcutPhysicallyDown() {
                shortcutHeld = false
                deliver(.shortcutUp)
            }
            return false
        case .flagsChanged:
            return handleFlagsChanged(event)
        case .keyDown:
            return consumedKeys.press(event.keyCode, isRepeat: event.isRepeat, consumed: handleKeyDown(event))
        case .keyUp:
            return handleKeyUp(event)
        default:
            return false
        }
    }

    private func handleFlagsChanged(_ event: KeyEvent) -> Bool {
        let keyCode = event.keyCode
        let flags = event.flags
        switch shortcut {
        case .modifierKey(let key):
            guard keyCode == key.keyCode else { return false }
            let isDown = (flags.rawValue & key.deviceFlagMask) != 0
            logger.debug("Shortcut modifier \(isDown ? "down" : "up", privacy: .public)")
            if isDown, !shortcutHeld {
                shortcutHeld = true
                let editing = key != .rightShift && flags.contains(.maskShift)
                deliver(.shortcutDown(editing: editing))
            } else if !isDown, shortcutHeld {
                shortcutHeld = false
                deliver(.shortcutUp)
            }
            // Swallow fn so macOS doesn't also open the emoji picker / start system dictation.
            return key == .function
        case .keyCombo(_, let modifiers, _):
            // Releasing a required modifier while holding the combo ends push-to-talk.
            if shortcutHeld, !Self.modifiers(from: flags).isSuperset(of: modifiers) {
                shortcutHeld = false
                deliver(.shortcutUp)
            }
            return false
        }
    }

    private func handleKeyDown(_ event: KeyEvent) -> Bool {
        let keyCode = event.keyCode
        let isRepeat = event.isRepeat

        if keyCode == Self.escapeKeyCode, capturesEscape {
            if !isRepeat { deliver(.escape) }
            return true
        }

        if modeShortcutsEnabled, Self.modifiers(from: event.flags) == [.control, .option],
            let index = Self.modeKeyCodes.firstIndex(of: keyCode)
        {
            if !isRepeat { deliver(.switchMode(index)) }
            return true
        }

        switch shortcut {
        case .keyCombo(let comboKey, let modifiers, _):
            let pressed = Self.modifiers(from: event.flags)
            let editing = !modifiers.contains(.shift) && pressed == modifiers.union(.shift)
            if keyCode == comboKey, pressed == modifiers || editing {
                if !isRepeat, !shortcutHeld {
                    shortcutHeld = true
                    deliver(.shortcutDown(editing: editing))
                }
                return true
            }
            if shortcutHeld, !isRepeat { deliver(.otherKeyDown) }
            return false
        case .modifierKey:
            if shortcutHeld, !isRepeat { deliver(.otherKeyDown) }
            return false
        }
    }

    private func handleKeyUp(_ event: KeyEvent) -> Bool {
        let keyCode = event.keyCode
        if case .keyCombo(let comboKey, _, _) = shortcut, keyCode == comboKey, shortcutHeld {
            shortcutHeld = false
            deliver(.shortcutUp)
        }
        return consumedKeys.release(keyCode)
    }

    /// Hands the event to the app after the tap callback returns, so the keystroke itself is
    /// never delayed by dictation work (starting the microphone, Accessibility queries, UI).
    /// The main queue is FIFO, so events keep their order.
    private func deliver(_ event: Event) {
        DispatchQueue.main.async { [weak self] in self?.onEvent?(event) }
    }

    private func isShortcutPhysicallyDown() -> Bool {
        switch shortcut {
        case .modifierKey(let key):
            return (CGEventSource.flagsState(.combinedSessionState).rawValue & key.deviceFlagMask) != 0
        case .keyCombo(let keyCode, _, _):
            return CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(keyCode))
        }
    }

    static func modifiers(from flags: CGEventFlags) -> ShortcutModifiers {
        var result: ShortcutModifiers = []
        if flags.contains(.maskCommand) { result.insert(.command) }
        if flags.contains(.maskAlternate) { result.insert(.option) }
        if flags.contains(.maskControl) { result.insert(.control) }
        if flags.contains(.maskShift) { result.insert(.shift) }
        return result
    }
}

/// C-compatible trampoline. The tap's run loop source lives on the main run loop, so this
/// always executes on the main thread. It only decides whether to swallow the event; the
/// resulting app work is queued (`deliver`) and runs after the event has been passed on.
private func hotkeyTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
    let keyEvent = HotkeyMonitor.KeyEvent(type: type, event: event)
    let swallow = MainActor.assumeIsolated { monitor.handle(keyEvent) }
    return swallow ? nil : Unmanaged.passUnretained(event)
}
