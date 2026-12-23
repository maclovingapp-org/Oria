import Foundation

/// How readily voice activity detection treats sound as speech.
public enum VADSensitivity: String, Codable, CaseIterable, Sendable, Identifiable {
    case low
    case medium
    case high

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .low: "Low (noisy rooms)"
        case .medium: "Medium"
        case .high: "High (quiet voices)"
        }
    }

    /// Speech probability above which a chunk counts as speech.
    public var threshold: Float {
        switch self {
        case .low: 0.7
        case .medium: 0.5
        case .high: 0.3
        }
    }
}

/// Toggle-mode auto-stop delay.
public enum AutoStopDelay: String, Codable, CaseIterable, Sendable, Identifiable {
    case off
    case twoSeconds
    case threeSeconds
    case fiveSeconds

    public var id: String { rawValue }

    public var seconds: TimeInterval? {
        switch self {
        case .off: nil
        case .twoSeconds: 2
        case .threeSeconds: 3
        case .fiveSeconds: 5
        }
    }

    public var displayName: String {
        switch self {
        case .off: "Never"
        case .twoSeconds: "After 2 seconds of silence"
        case .threeSeconds: "After 3 seconds of silence"
        case .fiveSeconds: "After 5 seconds of silence"
        }
    }
}

/// Follows speech/silence over a recording from per-chunk speech probabilities.
///
/// Silence only counts once the speaker has said something, so a slow start never ends a
/// dictation; a brief pause (shorter than the stop delay) never does either.
public struct SpeechActivityTracker: Sendable {
    public let threshold: Float
    public let stopAfterSilence: TimeInterval?

    public private(set) var hasDetectedSpeech = false
    public private(set) var speechDuration: TimeInterval = 0
    public private(set) var trailingSilence: TimeInterval = 0

    /// Speech shorter than this total is treated as a click or cough, not speech.
    public static let minimumSpeechDuration: TimeInterval = 0.25

    public init(sensitivity: VADSensitivity = .medium, stopAfterSilence: TimeInterval? = nil) {
        self.threshold = sensitivity.threshold
        self.stopAfterSilence = stopAfterSilence
    }

    /// Adds one analyzed chunk. Returns true when the recording should stop automatically.
    public mutating func add(probability: Float, duration: TimeInterval) -> Bool {
        if probability >= threshold {
            speechDuration += duration
            trailingSilence = 0
            if speechDuration >= Self.minimumSpeechDuration { hasDetectedSpeech = true }
            return false
        }
        trailingSilence += duration
        guard let stopAfterSilence, hasDetectedSpeech else { return false }
        return trailingSilence >= stopAfterSilence
    }
}
