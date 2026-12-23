import Foundation

/// Timing of one dictation. Kept in memory (and in local history) only; never sent anywhere.
public struct LatencyReport: Sendable, Equatable, Identifiable {
    public let id = UUID()
    public var date = Date()
    /// Shortcut pressed → microphone running.
    public var startLatency: TimeInterval?
    public var audioDuration: TimeInterval = 0
    /// Recognizer time for the final pass.
    public var speechLatency: TimeInterval = 0
    /// Cleanup time (rules + AI), if any.
    public var processingLatency: TimeInterval?
    public var insertionLatency: TimeInterval?
    /// Shortcut released → text inserted.
    public var totalLatency: TimeInterval = 0
    public var speechModel: String = ""
    public var processor: String = ""
    public var insertionMethod: String?

    public init() {}

    public static func milliseconds(_ interval: TimeInterval?) -> String {
        guard let interval else { return "—" }
        return "\(Int((interval * 1000).rounded())) ms"
    }

    public var summary: String {
        "audio \(String(format: "%.1f", audioDuration))s · STT \(Self.milliseconds(speechLatency)) · cleanup \(Self.milliseconds(processingLatency)) · insert \(Self.milliseconds(insertionLatency)) · total \(Self.milliseconds(totalLatency))"
    }
}
