import Foundation

/// The keys whose press Oria kept from the focused app. Their repeats and release are kept back too, and no
/// others: an app that sees a key go down but never up treats it as held.
public struct ConsumedKeys: Sendable {
    private var keys = Set<UInt16>()

    public init() {}

    /// Call for every key press with whether it was consumed as a shortcut. Returns whether to keep it back.
    public mutating func press(_ key: UInt16, isRepeat: Bool, consumed: Bool) -> Bool {
        if consumed { keys.insert(key); return true }
        // Still held after its modifiers were released: these repeats would type into the app.
        if isRepeat, keys.contains(key) { return true }
        keys.remove(key)
        return false
    }

    /// Returns whether to keep the release back.
    public mutating func release(_ key: UInt16) -> Bool { keys.remove(key) != nil }

    public mutating func reset() { keys = [] }
}

/// Turns raw shortcut key events into dictation intents for push-to-talk and toggle modes.
///
/// Pure and clock-injected so the timing rules are unit-testable.
public struct ShortcutGestureInterpreter: Sendable {
    public enum Event: Equatable, Sendable {
        case shortcutPressed(at: TimeInterval)
        case shortcutReleased(at: TimeInterval)
        /// Another key was pressed while the shortcut was held.
        case otherKeyPressed(at: TimeInterval)
        case escapePressed
    }

    public enum Intent: Equatable, Sendable {
        case none
        case start
        case stop
        case cancel(CancelReason)
    }

    public enum CancelReason: Equatable, Sendable {
        /// Push-to-talk released almost immediately — almost always accidental.
        case tooShort
        /// The modifier was used to type something (e.g. ⌥E), not to dictate.
        case usedAsModifier
        case userCancelled
    }

    /// Push-to-talk presses shorter than this are treated as accidental.
    public var minimumHoldDuration: TimeInterval = 0.25
    /// Another key within this window after pressing a modifier-only shortcut means "typing".
    public var modifierTypingWindow: TimeInterval = 0.8

    public private(set) var mode: ActivationMode
    public private(set) var isModifierOnly: Bool
    public private(set) var isHeld = false
    public private(set) var isRecording = false
    private var pressedAt: TimeInterval = 0

    public init(mode: ActivationMode, isModifierOnly: Bool) {
        self.mode = mode
        self.isModifierOnly = isModifierOnly
    }

    public mutating func configure(mode: ActivationMode, isModifierOnly: Bool) {
        self.mode = mode
        self.isModifierOnly = isModifierOnly
        reset()
    }

    /// Call when a session ends for any reason other than an intent from this interpreter.
    public mutating func reset() {
        isRecording = false
        isHeld = false
    }

    public mutating func handle(_ event: Event) -> Intent {
        switch event {
        case .shortcutPressed(let time):
            guard !isHeld else { return .none }  // key repeat
            isHeld = true
            pressedAt = time
            switch mode {
            case .pushToTalk:
                guard !isRecording else { return .none }
                isRecording = true
                return .start
            case .toggle:
                isRecording.toggle()
                return isRecording ? .start : .stop
            }

        case .shortcutReleased(let time):
            guard isHeld else { return .none }
            isHeld = false
            guard mode == .pushToTalk, isRecording else { return .none }
            isRecording = false
            return time - pressedAt < minimumHoldDuration ? .cancel(.tooShort) : .stop

        case .otherKeyPressed(let time):
            guard isHeld, isModifierOnly, isRecording, time - pressedAt < modifierTypingWindow else { return .none }
            isRecording = false
            return .cancel(.usedAsModifier)

        case .escapePressed:
            guard isRecording else { return .none }
            isRecording = false
            return .cancel(.userCancelled)
        }
    }
}
