import Foundation

/// Every state a dictation session moves through.
public enum DictationPhase: Equatable, Sendable {
    case idle
    case preparing
    case listening
    case finalizingAudio
    case transcribing
    case processing
    case inserting
    case completed
    case cancelled
    case failed(DictationFailure)

    /// Recording or working on a dictation: a new session must not start.
    public var isBusy: Bool {
        switch self {
        case .preparing, .listening, .finalizingAudio, .transcribing, .processing, .inserting: true
        case .idle, .completed, .cancelled, .failed: false
        }
    }

    public var isRecording: Bool {
        self == .preparing || self == .listening
    }

    public var isWorking: Bool {
        switch self {
        case .finalizingAudio, .transcribing, .processing, .inserting: true
        default: false
        }
    }
}

/// A user-presentable reason a dictation did not produce text.
public enum DictationFailure: Equatable, Sendable {
    case microphonePermissionDenied
    case accessibilityPermissionMissing
    case noMicrophone
    case microphoneDisconnected
    case modelMissing
    case modelLoadFailed(String)
    case noSpeechDetected
    case recordingTooShort
    case transcriptionFailed(String)
    case insertionFailed(String)
    case secureTextField
    case appExcluded(String)
    case audioFailed(String)
    case noSelection
    case editingUnavailable
    case editFailed

    public var message: String {
        switch self {
        case .microphonePermissionDenied: "Microphone access is off. Allow it in System Settings."
        case .accessibilityPermissionMissing: "Oria needs Accessibility permission to type."
        case .noMicrophone: "No microphone found."
        case .microphoneDisconnected: "The microphone was disconnected."
        case .modelMissing: "Download a speech model to start dictating."
        case .modelLoadFailed(let detail): "The speech model couldn't load. \(detail)"
        case .noSpeechDetected: "No speech detected."
        case .recordingTooShort: "Hold the shortcut while you speak."
        case .transcriptionFailed(let detail): "Transcription failed. \(detail)"
        case .insertionFailed(let detail): "Couldn't insert text. \(detail)"
        case .secureTextField: "Oria doesn't dictate into password fields."
        case .appExcluded(let app): "Oria is disabled in \(app)."
        case .audioFailed(let detail): "Couldn't start recording. \(detail)"
        case .noSelection: "Select some text to edit first."
        case .editingUnavailable: "Editing selected text needs Oria Writer or Apple Intelligence."
        case .editFailed: "Couldn't edit the selection. Try again."
        }
    }

    /// Informational outcomes are shown subtly rather than as errors.
    public var isInformational: Bool {
        switch self {
        case .noSpeechDetected, .recordingTooShort, .secureTextField, .appExcluded, .noSelection: true
        default: false
        }
    }
}

/// Guards the legal transitions between phases so racing events can't corrupt a session.
public struct DictationStateMachine: Sendable {
    public private(set) var phase: DictationPhase = .idle

    public init() {}

    public func canTransition(to next: DictationPhase) -> Bool {
        switch (phase, next) {
        // Starting a session is allowed from any resting state.
        case (.idle, .preparing), (.completed, .preparing), (.cancelled, .preparing), (.failed, .preparing):
            true
        case (.preparing, .listening):
            true
        case (.listening, .finalizingAudio):
            true
        case (.finalizingAudio, .transcribing):
            true
        case (.transcribing, .processing), (.transcribing, .inserting):
            true
        case (.processing, .inserting):
            true
        case (.inserting, .completed):
            true
        // Any active phase can be cancelled or fail.
        case (let current, .cancelled) where current.isBusy:
            true
        case (let current, .failed) where current.isBusy || current == .idle:
            true
        // Resting states settle back to idle.
        case (.completed, .idle), (.cancelled, .idle), (.failed, .idle):
            true
        default:
            false
        }
    }

    /// Applies the transition if legal. Returns false (and leaves the phase unchanged) otherwise.
    @discardableResult
    public mutating func transition(to next: DictationPhase) -> Bool {
        guard canTransition(to: next) else { return false }
        phase = next
        return true
    }
}
